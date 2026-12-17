import 'dart:async';

import 'package:collection/collection.dart';
import 'package:drift/drift.dart' show Value;
import 'package:result_dart/result_dart.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yata/core/result/app_result.dart';
import 'package:yata/shared/data/attachments/attachment_cleanup.dart';
import 'package:yata/shared/data/db/todo_database.dart';
import 'package:yata/shared/data/db/todo_record_mappers.dart';
import 'package:yata/shared/data/session_scope.dart';
import 'package:yata/shared/models/sync_outbox.dart';
import 'package:yata/shared/models/task_item.dart';
import 'package:yata/shared/models/todo_list.dart';

part 'todo_repository.g.dart';

/// Database used when none is registered (widget tests / web bootstrapping).
final TodoDatabase sharedFallbackTodoDatabase = TodoDatabase();

@Riverpod(keepAlive: true)
TodoDatabase todoDatabase(Ref ref) => sharedFallbackTodoDatabase;

class _AccountCache {
  List<TodoList>? lists;
  List<ListGroup> groups = const [];
  List<TaskItem> tasks = const [];
  SyncOutboxQueue outbox = SyncOutboxQueue();
  String? groupsDeltaLink;
  String? foldersDeltaLink;
  Map<String, String> taskDeltaLinks = const {};
  String? cachedEndpointUrl;
  DateTime? cachedEndpointFetchedAt;
  Future<void> writeQueue = Future<void>.value();
  final Set<String> pendingOrphanedAttachments = <String>{};
  Future<void>? attachmentCleanup;
}

/// Relational Drift <-> Freezed mapping, in-memory cache, and guarded DB access.
///
/// A repository instance is bound to one account/prefs session, so callers
/// never pass account or scope keys around.
class TodoRepository {
  TodoRepository(
    this._db, {
    this.accountKey = 'default',
    this.scopeKey = 'default',
  });

  factory TodoRepository.forSession(
    TodoDatabase database,
    SessionScope session,
  ) => TodoRepository(
    database,
    accountKey: session.accountKey,
    scopeKey: session.scopeKey,
  );

  factory TodoRepository.forAccount(
    SharedPreferences prefs, {
    String? accountId,
    TodoDatabase? database,
  }) => TodoRepository.forSession(
    database ?? sharedFallbackTodoDatabase,
    SessionScope.resolve(prefs, accountId: accountId),
  );

  /// Cache buckets are shared by every repository over the same database, so a
  /// second instance for the same session sees the same data.
  static final Expando<Map<String, _AccountCache>> _caches = Expando();

  final TodoDatabase _db;
  final String accountKey;
  final String scopeKey;

  _AccountCache get _cache {
    final perDb = _caches[_db] ??= <String, _AccountCache>{};
    return perDb.putIfAbsent(scopeKey, _AccountCache.new);
  }

  bool get persistToSqlite => _db.persistToSqlite;

  List<TodoList>? readCachedLists() => _cache.lists;

  List<ListGroup> readCachedGroups() => _cache.groups;

  List<TaskItem> readCachedTasks() => _cache.tasks;

  SyncOutboxQueue get outbox => _cache.outbox;

  String? loadGroupsDeltaLink() => _cache.groupsDeltaLink;

  String? loadFoldersDeltaLink() => _cache.foldersDeltaLink;

  Map<String, String> loadTaskDeltaLinks() =>
      Map<String, String>.unmodifiable(_cache.taskDeltaLinks);

  String? loadCachedEndpointUrl({Duration maxAge = const Duration(hours: 12)}) {
    final url = _cache.cachedEndpointUrl;
    final fetchedAt = _cache.cachedEndpointFetchedAt;
    if (url == null || url.isEmpty || fetchedAt == null) return null;
    if (DateTime.now().toUtc().difference(fetchedAt.toUtc()) > maxAge) {
      return null;
    }
    return url;
  }

  AsyncAppResult<Unit> saveCachedEndpointUrl(String url) {
    final nowUtc = DateTime.now().toUtc();
    _cache.cachedEndpointUrl = url;
    _cache.cachedEndpointFetchedAt = nowUtc;
    return _persistWrite(
      'saveCachedEndpointUrl',
      () => _db.syncDao.upsertAccountSyncState(
        AccountSyncStateRecordsCompanion(
          accountKey: Value(accountKey),
          cachedEndpointUrl: Value(url),
          cachedEndpointFetchedAt: Value(nowUtc),
        ),
      ),
    );
  }

  /// Atomically persists sync cursors in SQLite.
  AsyncAppResult<Unit> saveSyncMetaBatch({
    String? groupsDeltaLink,
    bool updateGroupsDeltaLink = false,
    String? foldersDeltaLink,
    bool updateFoldersDeltaLink = false,
    Map<String, String>? taskDeltaLinks,
  }) {
    final updateSyncState = updateGroupsDeltaLink || updateFoldersDeltaLink;
    if (updateGroupsDeltaLink) {
      _cache.groupsDeltaLink =
          (groupsDeltaLink == null || groupsDeltaLink.isEmpty)
          ? null
          : groupsDeltaLink;
    }
    if (updateFoldersDeltaLink) {
      _cache.foldersDeltaLink =
          (foldersDeltaLink == null || foldersDeltaLink.isEmpty)
          ? null
          : foldersDeltaLink;
    }
    if (taskDeltaLinks != null) {
      _cache.taskDeltaLinks = Map<String, String>.unmodifiable({
        for (final entry in taskDeltaLinks.entries)
          if (entry.value.isNotEmpty) entry.key: entry.value,
      });
    }
    if (!updateSyncState && taskDeltaLinks == null) {
      return Future.value(const Success(unit));
    }
    return _persistWrite(
      'saveSyncMetaBatch',
      () => _db.transaction(() async {
        if (updateSyncState) {
          await _db.syncDao.upsertAccountSyncState(
            AccountSyncStateRecordsCompanion(
              accountKey: Value(accountKey),
              groupsDeltaLink: updateGroupsDeltaLink
                  ? Value(_cache.groupsDeltaLink)
                  : const Value.absent(),
              foldersDeltaLink: updateFoldersDeltaLink
                  ? Value(_cache.foldersDeltaLink)
                  : const Value.absent(),
            ),
          );
        }
        if (taskDeltaLinks != null) {
          await _db.syncDao.replaceTaskDeltaLinks(accountKey, [
            for (final entry in _cache.taskDeltaLinks.entries)
              TaskDeltaLinkRecordsCompanion.insert(
                accountKey: accountKey,
                folderId: entry.key,
                deltaLink: entry.value,
              ),
          ]);
        }
      }),
    );
  }

  /// Waits for all previously enqueued SQLite writes and pending attachment
  /// cleanups for this account to finish.
  Future<void> flushPendingWrites() async {
    await _cache.writeQueue;
    await _cache.attachmentCleanup;
  }

  static Future<
    ({List<TodoList> lists, List<ListGroup> groups, List<TaskItem> tasks})
  >
  _loadEntityTables(TodoDatabase db, String accountKey) async {
    final listRows = await db.entityDao.selectLists(accountKey);
    final groupRows = await db.entityDao.selectGroups(accountKey);
    final taskRows = await db.entityDao.selectTasks(accountKey);
    final stepRowsByTaskId = (await db.entityDao.selectSteps(accountKey))
        .groupListsBy((r) => r.taskId);
    final attachmentRowsByTaskId = (await db.entityDao.selectAttachments(
      accountKey,
    )).groupListsBy((r) => r.taskId);

    return (
      lists: List<TodoList>.unmodifiable(listRows.map(todoListFromRecord)),
      groups: List<ListGroup>.unmodifiable(groupRows.map(listGroupFromRecord)),
      tasks: List<TaskItem>.unmodifiable(
        taskRows.map(
          (row) => taskItemFromRecords(
            row,
            stepRowsByTaskId[row.id] ?? const [],
            attachmentRowsByTaskId[row.id] ?? const [],
          ),
        ),
      ),
    );
  }

  /// Loads this account's rows from SQLite into the in-memory cache.
  AsyncAppResult<Unit> preload() {
    if (!_db.persistToSqlite) {
      return Future.value(const Success(unit));
    }
    return guardDbCall(() async {
      await _cache.writeQueue;
      final entities = await _loadEntityTables(_db, accountKey);
      final outboxRows = await _db.syncDao.selectOutbox(accountKey);
      final syncState = await _db.syncDao.selectAccountSyncState(accountKey);
      final deltaLinkRows = await _db.syncDao.selectTaskDeltaLinks(accountKey);

      final cache = _cache;
      cache.lists = entities.lists.isEmpty ? null : entities.lists;
      cache.groups = entities.groups;
      cache.tasks = entities.tasks;
      cache.outbox = SyncOutboxQueue(outboxRows.map(syncOutboxOpFromRecord));
      cache.groupsDeltaLink = syncState?.groupsDeltaLink;
      cache.foldersDeltaLink = syncState?.foldersDeltaLink;
      cache.cachedEndpointUrl = syncState?.cachedEndpointUrl;
      cache.cachedEndpointFetchedAt = syncState?.cachedEndpointFetchedAt;
      cache.taskDeltaLinks = Map<String, String>.unmodifiable({
        for (final row in deltaLinkRows) row.folderId: row.deltaLink,
      });
      return unit;
    }, operation: 'preloadAccount');
  }

  /// Reloads entity tables (lists, groups, tasks) from SQLite into the
  /// in-memory cache without resetting [outbox] or sync metadata.
  AsyncAppResult<Unit> reloadEntities() {
    if (!_db.persistToSqlite) {
      return Future.value(const Success(unit));
    }
    return guardDbCall(() async {
      await _cache.writeQueue;
      final entities = await _loadEntityTables(_db, accountKey);

      final cache = _cache;
      cache.lists = entities.lists.isEmpty ? null : entities.lists;
      cache.groups = entities.groups;
      cache.tasks = entities.tasks;
      return unit;
    }, operation: 'reloadEntities');
  }

  Future<T> _enqueueWrite<T>(Future<T> Function() action) {
    final cache = _cache;
    final next = cache.writeQueue.then(
      (_) => action(),
      onError: (_) => action(),
    );
    cache.writeQueue = next.then((_) {}, onError: (_) {});
    return next;
  }

  AsyncAppResult<Unit> _persistWrite(
    String operation,
    Future<void> Function() write,
  ) {
    if (!_db.persistToSqlite) {
      return Future.value(const Success(unit));
    }
    return guardDbCall(() async {
      await _enqueueWrite(write);
      return unit;
    }, operation: operation);
  }

  void _scheduleAttachmentCleanup(List<String> orphanedPaths) {
    if (orphanedPaths.isEmpty) return;
    final cache = _cache;
    cache.pendingOrphanedAttachments.addAll(orphanedPaths);
    if (cache.attachmentCleanup != null) return;
    late final Future<void> job;
    job =
        Future<void>.delayed(Duration.zero, () async {
          while (cache.pendingOrphanedAttachments.isNotEmpty) {
            final batch = cache.pendingOrphanedAttachments.toList(
              growable: false,
            );
            cache.pendingOrphanedAttachments.clear();
            final stillReferenced = attachmentLocalPaths(cache.tasks).toSet();
            final toDelete = [
              for (final path in batch)
                if (!stillReferenced.contains(path)) path,
            ];
            if (toDelete.isNotEmpty) {
              await deleteAttachmentFiles(toDelete);
            }
          }
        }).whenComplete(() {
          if (identical(cache.attachmentCleanup, job)) {
            cache.attachmentCleanup = null;
          }
        });
    cache.attachmentCleanup = job;
    unawaited(job);
  }

  static List<TaskItem> _applyTaskPatch(
    List<TaskItem> previous,
    Iterable<TaskItem> upsertTasks,
    Set<String> deleteIds,
  ) {
    final pendingById = {
      for (final t in upsertTasks)
        if (!deleteIds.contains(t.id)) t.id: t,
    };
    return List<TaskItem>.unmodifiable([
      for (final existing in previous)
        if (!deleteIds.contains(existing.id))
          pendingById.remove(existing.id) ?? existing,
      ...pendingById.values,
    ]);
  }

  ({
    List<TaskItem> snapshot,
    List<TaskItemRecordsCompanion> upserts,
    List<TaskStepRecordsCompanion> stepRows,
    List<TaskAttachmentRecordsCompanion> attachmentRows,
    List<String> touchedTaskIds,
    List<String> deleteIds,
  })
  _diffTasks(
    List<TaskItem> previous,
    List<TaskItem> next, {
    Set<String> extraDeleteIds = const {},
  }) {
    final snapshot = List<TaskItem>.unmodifiable(next);
    final prevById = <String, ({TaskItem task, int position})>{
      for (final (i, item) in previous.indexed)
        item.id: (task: item, position: i),
    };
    final nextIds = <String>{};
    final upserts = <TaskItemRecordsCompanion>[];
    final stepRows = <TaskStepRecordsCompanion>[];
    final attachmentRows = <TaskAttachmentRecordsCompanion>[];
    final touchedTaskIds = <String>{};

    for (final (i, item) in snapshot.indexed) {
      nextIds.add(item.id);
      final prev = prevById[item.id];
      if (prev == null || prev.position != i || prev.task != item) {
        upserts.add(taskItemToCompanion(accountKey, item, i));
        touchedTaskIds.add(item.id);
        for (final (sIdx, step) in item.steps.indexed) {
          stepRows.add(taskStepToCompanion(accountKey, item.id, step, sIdx));
        }
        for (final (aIdx, attachment) in item.attachments.indexed) {
          attachmentRows.add(
            taskAttachmentToCompanion(accountKey, item.id, attachment, aIdx),
          );
        }
      }
    }

    final deleteIds = {
      for (final item in previous)
        if (!nextIds.contains(item.id)) item.id,
      ...extraDeleteIds,
    };
    touchedTaskIds.addAll(deleteIds);

    return (
      snapshot: snapshot,
      upserts: upserts,
      stepRows: stepRows,
      attachmentRows: attachmentRows,
      touchedTaskIds: touchedTaskIds.toList(growable: false),
      deleteIds: deleteIds.toList(growable: false),
    );
  }

  /// Atomically persists touched entity tables (groups, lists, row-level task
  /// upserts/deletes or full task diff) together with pending outbox deltas in
  /// a single SQLite transaction, while scheduling orphaned local attachment
  /// cleanup asynchronously outside the write queue.
  AsyncAppResult<Unit> persistSyncBatch({
    List<ListGroup>? groups,
    List<TodoList>? lists,
    List<TaskItem>? fullTasks,
    Iterable<TaskItem> upsertTasks = const [],
    Iterable<String> deleteTaskIds = const [],
    bool saveOutbox = false,
  }) {
    final prevTasks = _cache.tasks;
    final groupSnapshot = groups != null
        ? List<ListGroup>.unmodifiable(groups)
        : null;
    final listSnapshot = lists != null
        ? List<TodoList>.unmodifiable(lists)
        : null;
    if (groupSnapshot != null) _cache.groups = groupSnapshot;
    if (listSnapshot != null) _cache.lists = listSnapshot;

    final taskUpserts = <TaskItemRecordsCompanion>[];
    final stepRows = <TaskStepRecordsCompanion>[];
    final attachmentRows = <TaskAttachmentRecordsCompanion>[];
    final touchedTaskIds = <String>[];
    final taskDeleteIds = <String>[];
    List<TaskItem>? nextTasks;

    if (fullTasks != null) {
      final diff = _diffTasks(prevTasks, fullTasks);
      taskUpserts.addAll(diff.upserts);
      stepRows.addAll(diff.stepRows);
      attachmentRows.addAll(diff.attachmentRows);
      touchedTaskIds.addAll(diff.touchedTaskIds);
      taskDeleteIds.addAll(diff.deleteIds);
      nextTasks = diff.snapshot;
    } else {
      final upsertList = upsertTasks.toList(growable: false);
      final deleteSet = deleteTaskIds.toSet();
      if (upsertList.isNotEmpty || deleteSet.isNotEmpty) {
        final patched = _applyTaskPatch(prevTasks, upsertList, deleteSet);
        final diff = _diffTasks(prevTasks, patched, extraDeleteIds: deleteSet);
        taskUpserts.addAll(diff.upserts);
        stepRows.addAll(diff.stepRows);
        attachmentRows.addAll(diff.attachmentRows);
        touchedTaskIds.addAll(diff.touchedTaskIds);
        taskDeleteIds.addAll(diff.deleteIds);
        nextTasks = diff.snapshot;
      }
    }

    final outboxDelta = saveOutbox
        ? _cache.outbox.takePendingPersistenceDelta()
        : const OutboxPersistenceDelta();

    if (nextTasks != null) {
      _cache.tasks = nextTasks;
      _scheduleAttachmentCleanup(
        unreferencedAttachmentPaths(prevTasks, nextTasks),
      );
    }

    final hasTaskWork = taskUpserts.isNotEmpty || taskDeleteIds.isNotEmpty;
    final hasDbWork =
        groupSnapshot != null ||
        listSnapshot != null ||
        hasTaskWork ||
        !outboxDelta.isEmpty;

    if (!_db.persistToSqlite || !hasDbWork) {
      return Future.value(const Success(unit));
    }

    return _persistWrite(
      'persistSyncBatch',
      () => _db.transaction(() async {
        if (groupSnapshot != null) {
          await _db.entityDao.replaceGroups(
            accountKey,
            groupSnapshot
                .mapIndexed(
                  (i, item) => listGroupToCompanion(accountKey, item, i),
                )
                .toList(growable: false),
          );
        }
        if (listSnapshot != null) {
          await _db.entityDao.replaceLists(
            accountKey,
            listSnapshot
                .mapIndexed(
                  (i, item) => todoListToCompanion(accountKey, item, i),
                )
                .toList(growable: false),
          );
        }
        if (hasTaskWork) {
          await _db.entityDao.applyTaskDiff(
            accountKey,
            upserts: taskUpserts,
            stepRows: stepRows,
            attachmentRows: attachmentRows,
            touchedTaskIds: touchedTaskIds,
            deleteIds: taskDeleteIds,
          );
        }
        if (!outboxDelta.isEmpty) {
          await _db.syncDao.applyOutboxDelta(
            accountKey,
            deleteSeqs: outboxDelta.deleteSeqs,
            upserts: [
              for (final op in outboxDelta.upsertOps)
                syncOutboxOpToCompanion(accountKey, op),
            ],
          );
        }
      }),
    );
  }

  AsyncAppResult<Unit> saveLists(List<TodoList> lists) =>
      persistSyncBatch(lists: lists);

  AsyncAppResult<Unit> saveTasks(List<TaskItem> tasks) =>
      persistSyncBatch(fullTasks: tasks);

  AsyncAppResult<Unit> deleteTask(String taskId) =>
      persistSyncBatch(deleteTaskIds: [taskId]);

  AsyncAppResult<Unit> saveOutbox() => persistSyncBatch(saveOutbox: true);

  AsyncAppResult<Unit> deleteAccountRecords() {
    final cache = _caches[_db]?.remove(scopeKey);
    cache?.pendingOrphanedAttachments.clear();
    if (!_db.persistToSqlite) {
      return Future.value(const Success(unit));
    }
    return guardDbCall(() async {
      final prior = cache?.writeQueue ?? Future<void>.value();
      await prior.then(
        (_) => _db.deleteAllAccountRecords(accountKey),
        onError: (_) => _db.deleteAllAccountRecords(accountKey),
      );
      return unit;
    }, operation: 'deleteAccountRecords');
  }
}
