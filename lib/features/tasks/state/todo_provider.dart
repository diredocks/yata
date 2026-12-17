import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/utils.dart';
import '../../../shared/models/default_lists.dart';
import '../../../shared/models/task_item.dart';
import '../../../shared/models/todo_list.dart';
import '../../sync/microsoft/substrate_push_engine.dart';
import '../../sync/microsoft/substrate_time_codecs.dart';
import '../../sync/state/remote_deletion_provider.dart';
import '../../sync/data/sync_store.dart';
import '../../accounts/data/account_provider.dart';
import '../../../shared/data/db/todo_database.dart';
import '../../../shared/data/db/todo_repository.dart';
import '../../settings/data/todo_settings_store.dart';
import '../../lists/data/list_ordering.dart';
import '../../../shared/data/ordering/order_date_time.dart';
import '../../../shared/data/preferences.dart';
import '../../sync/data/sync_outbox.dart';
import '../../sync/data/todo_sync_reconciler.dart';
import '../data/due_date.dart';
import '../data/my_day.dart';
import '../data/recurrence.dart';
import '../../../shared/state/outbox_mutation_version_provider.dart';
import 'selected_task_provider.dart';
import '../../settings/state/todo_settings_provider.dart';
import 'todo_state.dart';

export 'todo_state.dart';

part 'todo_notifier_batch.dart';
part 'todo_notifier_detail.dart';
part 'todo_notifier_home.dart';
part 'todo_notifier_tasks.dart';
part 'todo_provider.g.dart';

@Riverpod(keepAlive: true)
TodoDatabase todoDatabase(Ref ref) => sharedFallbackTodoDatabase;

@Riverpod(keepAlive: true)
TodoSettingsStore todoSettingsStore(Ref ref) {
  return TodoSettingsStore(
    ref.watch(sharedPreferencesProvider),
    accountId: ref.watch(accountProvider.select((s) => s.activeAccountId)),
  );
}

@Riverpod(keepAlive: true)
TodoRepository todoRepository(Ref ref) {
  return TodoRepository.forSession(
    ref.watch(todoDatabaseProvider),
    ref.watch(todoSettingsStoreProvider),
  );
}

@Riverpod(keepAlive: true)
class TodoNotifier extends _$TodoNotifier {
  String nextId(String prefix) => generateLocalId(prefix);

  TodoRepository get _repository => ref.read(todoRepositoryProvider);

  TodoSettingsStore get _settingsStore => ref.read(todoSettingsStoreProvider);

  TodoSettingsState get _settingsState => ref.read(todoSettingsProvider);

  TodoState get _state => state;

  Ref get _ref => ref;

  @override
  TodoState build() {
    final repository = ref.watch(todoRepositoryProvider);
    final settingsStore = ref.watch(todoSettingsStoreProvider);
    final settings = settingsStore.load();
    final lastMyDayResetDate = settingsStore.loadLastMyDayResetDate();
    final now = DateTime.now();
    final todayKey = localDateKey(now);
    final synced = syncTasksMyDayFlags(
      repository.readCachedTasks(),
      now: now,
      showDueTodayInMyDay: settings.showDueTodayInMyDay,
    );
    if (synced.changed || lastMyDayResetDate != todayKey) {
      Future.microtask(() {
        if (!ref.mounted) return;
        if (synced.changed) {
          unawaited(repository.saveTasks(synced.tasks));
        }
        if (lastMyDayResetDate != todayKey) {
          unawaited(settingsStore.saveLastMyDayResetDate(todayKey));
        }
      });
    }

    return TodoState(
      lists: normalizeSmartLists(repository.readCachedLists()),
      groups: repository.readCachedGroups(),
      tasks: synced.tasks,
      selectedListId: settingsStore.loadSelectedListId(),
      completedExpandedByList: settingsStore.loadCompletedExpandedByList(),
    );
  }

  void _bumpOutboxVersion() {
    ref.read(outboxMutationVersionProvider.notifier).bump();
  }

  Map<String, String> _listRemoteById() => {
    for (final l in state.lists)
      if (l.remoteId != null) l.id: l.remoteId!,
  };

  /// Recomputes `isInMyDay` flags across tasks when `showDueTodayInMyDay`
  /// changes without enqueuing task outbox ops.
  void resyncMyDayFlags({required bool showDueTodayInMyDay}) {
    final now = DateTime.now();
    var changed = false;
    final updatedTasks = [
      for (final task in state.tasks)
        () {
          final synced = syncMyDayFlag(
            task,
            now: now,
            showDueTodayInMyDay: showDueTodayInMyDay,
          );
          changed |= !identical(synced, task);
          return synced;
        }(),
    ];
    if (!changed) return;
    state = state.copyWith(tasks: updatedTasks);
    unawaited(_repository.persistSyncBatch(fullTasks: updatedTasks));
  }

  /// Clears references to a deleted custom background file from all lists.
  void clearCustomBackgroundFromLists(String filePath) {
    final updatedLists = [
      for (final list in state.lists)
        if (list.customBackgroundPath == filePath)
          list.copyWith(customBackgroundPath: null)
        else
          list,
    ];
    final listsChanged = !const ListEquality<TodoList>().equals(
      state.lists,
      updatedLists,
    );
    if (!listsChanged) return;
    state = state.copyWith(lists: updatedLists);
    unawaited(_repository.saveLists(updatedLists));
  }

  /// Updates a single task by [taskId] in O(1) and persists the touched row
  /// and outbox delta in one atomic SQLite transaction.
  void mutateTask(
    String taskId,
    TaskItem Function(TaskItem current) transform, {
    bool clearSelectedTaskId = false,
  }) {
    final index = state.tasks.indexWhere((t) => t.id == taskId);
    if (index < 0) return;
    final prev = state.tasks[index];
    final next = transform(prev);
    if (identical(prev, next) || prev == next) {
      if (clearSelectedTaskId) {
        ref.read(selectedTaskIdProvider.notifier).clear();
      }
      return;
    }

    final tracked = enqueueTaskUpsertToOutbox(
      prev: prev,
      next: next,
      nowUtc: DateTime.now().toUtc(),
      outbox: _repository.outbox,
      prevListRemoteById: _listRemoteById(),
    );
    final nextTasks = List<TaskItem>.of(state.tasks);
    nextTasks[index] = tracked.task;

    state = state.copyWith(tasks: nextTasks);
    if (clearSelectedTaskId) {
      ref.read(selectedTaskIdProvider.notifier).clear();
    }
    if (tracked.syncNeeded) {
      _bumpOutboxVersion();
    }
    unawaited(
      _repository.persistSyncBatch(
        upsertTasks: [tracked.task],
        saveOutbox: tracked.syncNeeded,
      ),
    );
  }

  /// Inserts a single new task and persists it with its outbox op in one
  /// atomic SQLite transaction.
  void insertTask(TaskItem task, {bool addToTop = false, int? insertAt}) {
    _insertTask(task, addToTop: addToTop, insertAt: insertAt);
  }

  /// Restores a previously deleted [task] (e.g. via Undo).
  ///
  /// If its pending deletion has not been pushed yet, cancels the queued delete
  /// op and keeps the existing remote identity. Otherwise the remote task is
  /// already deleted (or being deleted), so stale remote IDs are cleared to
  /// recreate the task cleanly instead of triggering Delete-Wins on a 404 PATCH.
  void restoreTask(TaskItem task, {int? insertAt}) {
    if (state.tasks.any((t) => t.id == task.id)) return;
    final cancelledPendingDelete = _repository.outbox.cancelPendingDeletes(
      SyncEntityType.task,
      task.id,
    );
    final restored = cancelledPendingDelete
        ? task
        : _stripRemoteIdentityForRestore(task);
    _insertTask(
      restored,
      insertAt: insertAt,
      forceSaveOutbox: cancelledPendingDelete,
    );
  }

  void _insertTask(
    TaskItem task, {
    bool addToTop = false,
    int? insertAt,
    bool forceSaveOutbox = false,
  }) {
    if (state.tasks.any((t) => t.id == task.id)) return;
    ref.read(remoteDeletionProvider.notifier).forgetTask(task.id);
    final tracked = enqueueTaskUpsertToOutbox(
      prev: null,
      next: task,
      nowUtc: DateTime.now().toUtc(),
      outbox: _repository.outbox,
      prevListRemoteById: _listRemoteById(),
    );
    final nextTasks = List<TaskItem>.of(state.tasks);
    if (insertAt != null && insertAt >= 0 && insertAt <= nextTasks.length) {
      nextTasks.insert(insertAt, tracked.task);
    } else if (addToTop) {
      nextTasks.insert(0, tracked.task);
    } else {
      nextTasks.add(tracked.task);
    }
    state = state.copyWith(tasks: nextTasks);
    if (tracked.syncNeeded) {
      _bumpOutboxVersion();
    }
    unawaited(
      _repository.persistSyncBatch(
        fullTasks: (addToTop || insertAt != null) ? nextTasks : null,
        upsertTasks: (addToTop || insertAt != null) ? const [] : [tracked.task],
        saveOutbox: forceSaveOutbox || tracked.syncNeeded,
      ),
    );
  }

  static TaskItem _stripRemoteIdentityForRestore(TaskItem task) {
    if (task.remoteId == null &&
        task.remoteParentFolderId == null &&
        task.changeKey == null &&
        task.steps.every((s) => s.remoteId == null) &&
        task.attachments.every((a) => a.remoteId == null)) {
      return task;
    }
    return task.copyWith(
      remoteId: null,
      remoteParentFolderId: null,
      changeKey: null,
      steps: [
        for (final step in task.steps)
          step.remoteId == null ? step : step.copyWith(remoteId: null),
      ],
      attachments: [
        for (final att in task.attachments)
          att.remoteId == null ? att : att.copyWith(remoteId: null),
      ],
    );
  }

  /// Deletes one or more tasks by [taskIds] and persists the deletions and
  /// outbox ops in one atomic SQLite transaction.
  void deleteTasks(Set<String> taskIds) {
    if (taskIds.isEmpty) return;
    final outbox = _repository.outbox;
    final removedIds = <String>[];
    final remaining = <TaskItem>[];
    for (final task in state.tasks) {
      if (taskIds.contains(task.id)) {
        removedIds.add(task.id);
        outbox.enqueueDelete(
          entityType: SyncEntityType.task,
          localId: task.id,
          remoteId: task.remoteId,
        );
      } else {
        remaining.add(task);
      }
    }
    if (removedIds.isEmpty) return;

    state = state.copyWith(tasks: remaining);
    ref.read(selectedTaskIdProvider.notifier).clearIfContained(taskIds);
    _bumpOutboxVersion();
    unawaited(
      _repository.persistSyncBatch(deleteTaskIds: removedIds, saveOutbox: true),
    );
  }

  /// Updates a single list by [listId] in O(1) and persists lists + outbox in
  /// one atomic SQLite transaction.
  void mutateList(
    String listId,
    TodoList Function(TodoList current) transform, {
    Map<String, bool>? completedExpandedByList,
  }) {
    final index = state.lists.indexWhere((l) => l.id == listId);
    if (index < 0) return;
    final prev = state.lists[index];
    final next = transform(prev);
    final tracked = enqueueListUpsertToOutbox(
      prev: prev,
      next: next,
      nowUtc: DateTime.now().toUtc(),
      outbox: _repository.outbox,
    );
    final nextLists = List<TodoList>.of(state.lists);
    nextLists[index] = tracked.list;

    state = state.copyWith(
      lists: nextLists,
      completedExpandedByList:
          completedExpandedByList ?? state.completedExpandedByList,
    );
    if (tracked.syncNeeded) {
      _bumpOutboxVersion();
    }
    unawaited(
      _repository.persistSyncBatch(
        lists: nextLists,
        saveOutbox: tracked.syncNeeded,
      ),
    );
  }

  /// Explicit multi-entity atomic mutation primitive for batch actions,
  /// reorders, group/list management, and list duplication/deletion.
  ///
  /// Only entities named in [touchedGroupIds], [deletedGroupIds],
  /// [touchedListIds], [deletedListIds], [touchedTaskIds], or [deletedTaskIds]
  /// are inspected for outbox enqueuing; untouched rows are never diffed.
  void mutateEntities({
    List<ListGroup>? groups,
    List<TodoList>? lists,
    List<TaskItem>? tasks,
    Set<String> touchedGroupIds = const {},
    Set<String> deletedGroupIds = const {},
    Set<String> touchedListIds = const {},
    Set<String> deletedListIds = const {},
    Set<String> touchedTaskIds = const {},
    Set<String> deletedTaskIds = const {},
    String? selectedListId,
    bool clearSelectedTaskId = false,
  }) {
    final nowUtc = DateTime.now().toUtc();
    final outbox = _repository.outbox;
    var syncNeeded = false;

    var nextGroups = groups ?? state.groups;
    if (groups != null &&
        (touchedGroupIds.isNotEmpty || deletedGroupIds.isNotEmpty)) {
      final prevGroupById = {for (final g in state.groups) g.id: g};
      for (final id in deletedGroupIds) {
        final prev = prevGroupById[id];
        if (prev != null) {
          syncNeeded = true;
          outbox.enqueueDelete(
            entityType: SyncEntityType.group,
            localId: prev.id,
            remoteId: prev.remoteId,
          );
        }
      }
      if (touchedGroupIds.isNotEmpty) {
        nextGroups = [
          for (final g in groups)
            if (touchedGroupIds.contains(g.id))
              () {
                final res = enqueueGroupUpsertToOutbox(
                  prev: prevGroupById[g.id],
                  next: g,
                  nowUtc: nowUtc,
                  outbox: outbox,
                );
                syncNeeded |= res.syncNeeded;
                return res.group;
              }()
            else
              g,
        ];
      }
    }

    final prevListRemoteById = _listRemoteById();
    var nextLists = lists ?? state.lists;
    if (lists != null &&
        (touchedListIds.isNotEmpty || deletedListIds.isNotEmpty)) {
      final prevListById = {for (final l in state.lists) l.id: l};
      for (final id in deletedListIds) {
        final prev = prevListById[id];
        if (prev != null && !prev.isSmartList) {
          syncNeeded = true;
          outbox.enqueueDelete(
            entityType: SyncEntityType.list,
            localId: prev.id,
            remoteId: prev.remoteId,
          );
        }
      }
      if (touchedListIds.isNotEmpty) {
        nextLists = [
          for (final l in lists)
            if (touchedListIds.contains(l.id))
              () {
                final res = enqueueListUpsertToOutbox(
                  prev: prevListById[l.id],
                  next: l,
                  nowUtc: nowUtc,
                  outbox: outbox,
                );
                syncNeeded |= res.syncNeeded;
                return res.list;
              }()
            else
              l,
        ];
      }
    }

    var nextTasks = tasks ?? state.tasks;
    if (tasks != null &&
        (touchedTaskIds.isNotEmpty ||
            deletedTaskIds.isNotEmpty ||
            deletedListIds.isNotEmpty)) {
      final prevTaskById = {for (final t in state.tasks) t.id: t};
      if (deletedListIds.isNotEmpty) {
        final nextTaskIdSet = {for (final t in tasks) t.id};
        for (final prev in state.tasks) {
          if (!nextTaskIdSet.contains(prev.id) &&
              deletedListIds.contains(prev.listId)) {
            syncNeeded |= outbox.cancelPendingUpserts(
              SyncEntityType.task,
              prev.id,
            );
          }
        }
      }
      for (final id in deletedTaskIds) {
        final prev = prevTaskById[id];
        if (prev != null && !deletedListIds.contains(prev.listId)) {
          syncNeeded = true;
          outbox.enqueueDelete(
            entityType: SyncEntityType.task,
            localId: prev.id,
            remoteId: prev.remoteId,
          );
        }
      }
      if (touchedTaskIds.isNotEmpty) {
        nextTasks = [
          for (final t in tasks)
            if (touchedTaskIds.contains(t.id))
              () {
                final res = enqueueTaskUpsertToOutbox(
                  prev: prevTaskById[t.id],
                  next: t,
                  nowUtc: nowUtc,
                  outbox: outbox,
                  prevListRemoteById: prevListRemoteById,
                );
                syncNeeded |= res.syncNeeded;
                return res.task;
              }()
            else
              t,
        ];
      }
    }

    state = state.copyWith(
      groups: nextGroups,
      lists: nextLists,
      tasks: nextTasks,
      selectedListId: selectedListId ?? state.selectedListId,
    );
    if (clearSelectedTaskId) {
      ref.read(selectedTaskIdProvider.notifier).clear();
    } else if (tasks != null) {
      ref.read(selectedTaskIdProvider.notifier).clearIfMissingFrom(nextTasks);
    }
    if (syncNeeded) {
      _bumpOutboxVersion();
    }
    unawaited(
      _repository.persistSyncBatch(
        groups: groups != null ? nextGroups : null,
        lists: lists != null ? nextLists : null,
        fullTasks: tasks != null ? nextTasks : null,
        saveOutbox: syncNeeded,
      ),
    );
  }

  SyncStore get _syncStore =>
      SyncStore(repository: _repository, settings: _settingsStore);

  /// Commits server-assigned IDs/metadata and acknowledges pushed Outbox ops
  /// immediately after a Push pass, without waiting for Pull.
  Future<void> commitPushBatch(OutboxPushOutcome outcome) async {
    final result = _syncStore.commitPushToState(
      currentState: state,
      outcome: outcome,
    );
    _publishSyncRemovals(result.nextState);
    state = result.nextState;
    ref
        .read(selectedTaskIdProvider.notifier)
        .clearIfMissingFrom(result.nextState.tasks);
    await result.persisted;
  }

  /// Tasks that disappear together with their list are only reported as a
  /// removed list, so the screen closing on it shows a single toast.
  void _publishSyncRemovals(TodoState next) {
    final nextListIds = {for (final list in next.lists) list.id};
    final removedListIds = {
      for (final list in state.lists)
        if (!nextListIds.contains(list.id)) list.id,
    };
    final nextTaskIds = {for (final task in next.tasks) task.id};
    final removedTaskIds = {
      for (final task in state.tasks)
        if (!nextTaskIds.contains(task.id) &&
            !removedListIds.contains(task.listId))
          task.id,
    };
    ref
        .read(remoteDeletionProvider.notifier)
        .publish(taskIds: removedTaskIds, listIds: removedListIds);
  }

  /// Applies pulled or realtime remote snapshots/patches without bumping
  /// outbox mutation version or enqueuing to Outbox.
  Future<void> applyRemoteState({
    List<ListGroup>? groups,
    List<TodoList>? lists,
    List<TaskItem>? tasks,
    Map<String, String>? remoteSettings,
  }) async {
    final result = _syncStore.applyRemoteState(
      currentState: state,
      currentSettings: _settingsState,
      groups: groups,
      lists: lists,
      tasks: tasks,
      remoteSettings: remoteSettings,
    );
    // Published before the state change so listeners still see the pre-removal
    // selection.
    _publishSyncRemovals(result.nextState);
    state = result.nextState;
    ref
        .read(selectedTaskIdProvider.notifier)
        .clearIfMissingFrom(result.nextState.tasks);
    ref
        .read(todoSettingsProvider.notifier)
        .applyRemoteSettings(result.nextSettings);
    await result.persisted;
  }

  void selectList(String listId) {
    state = state.copyWith(selectedListId: listId);
    ref.read(selectedTaskIdProvider.notifier).clear();
    unawaited(_settingsStore.saveSelectedListId(listId));
  }

  void setLastEnteredListId(String? listId) {
    unawaited(_settingsStore.saveLastEnteredListId(listId));
  }

  void setCompletedExpanded(String listId, bool expanded) {
    final nextExpanded = Map<String, bool>.from(state.completedExpandedByList)
      ..[listId] = expanded;
    final target = state.lists.firstWhereOrNull((l) => l.id == listId);
    final shouldSyncListShowCompleted =
        target != null &&
        target.smartType != SmartListType.all &&
        target.smartType != SmartListType.completed &&
        target.showCompleted != expanded;
    if (shouldSyncListShowCompleted) {
      mutateList(
        listId,
        (list) => list.copyWith(showCompleted: expanded),
        completedExpandedByList: nextExpanded,
      );
    } else {
      state = state.copyWith(completedExpandedByList: nextExpanded);
    }
    unawaited(_settingsStore.saveCompletedExpandedByList(nextExpanded));
  }
}
