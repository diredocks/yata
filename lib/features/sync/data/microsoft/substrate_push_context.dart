import 'package:collection/collection.dart';

import 'package:yata/core/logging/app_logger.dart';
import 'package:yata/shared/models/sync_outbox.dart';
import 'package:yata/shared/models/todo_settings.dart';
import 'package:yata/shared/models/todo_state.dart';
import 'package:yata/shared/models/task_item.dart';
import 'package:yata/shared/models/todo_list.dart';
import 'package:yata/core/network/http_guard.dart';
import 'package:yata/features/sync/data/microsoft/microsoft_todo_api.dart';

final _log = appLogFor('SyncEngine');

TodoSettings _defaultReadSettings() => const TodoSettings();

class const OutboxPushOutcome({
  final List<int> ackedSeqs = const [],
  final Map<String, ListGroup> pushedGroups = const {},
  final Map<String, TodoList> pushedLists = const {},
  final Map<String, TaskItem> pushedTasks = const {},

  /// Folders needing one targeted task pull (recurring task completion or
  /// attachment upload where the server creates extra entities/links).
  final Set<String> followUpPullFolderRemoteIds = const {},
  final Set<SyncEntityKey> deletedEntities = const {},
  final Set<String> partialTaskUpdateIds = const {},
}) {
  static const empty = OutboxPushOutcome();

  bool get didWork =>
      ackedSeqs.isNotEmpty ||
      pushedGroups.isNotEmpty ||
      pushedLists.isNotEmpty ||
      pushedTasks.isNotEmpty ||
      deletedEntities.isNotEmpty;
}

/// Filters which Outbox operations a push pass drains so slow attachment
/// uploads can run on a dedicated transfer lane without blocking metadata sync.
enum PushLaneFilter() {
  all,
  metadataOnly,
  attachmentsOnly,
}

/// Shared per-pass push state, live entity resolution, and commit helpers
/// used by entity-specific push handlers and the stage runner.
class PushContext({
  required final MicrosoftTodoApi todoApi,
  required final TodoState Function() readState,
  final TodoSettings Function() readSettings = _defaultReadSettings,
  required final WeekStart startOfWeek,
  required final SyncOutboxQueue outbox,
  required final DateTime nowUtc,
  final Future<void> Function(OutboxPushOutcome itemOutcome)? onItemCommitted,
}) {
  final List<int> _ackedSeqs = [];
  final Map<String, ListGroup> _pushedGroups = {};
  final Map<String, TodoList> _pushedLists = {};
  final Map<String, TaskItem> _pushedTasks = {};
  final Map<SyncEntityKey, String> _sessionRemoteIds = {};
  final Set<String> _followUpPullFolderRemoteIds = {};
  final Set<SyncRemoteKey> _deletedRemoteKeys = {};
  final Set<SyncEntityKey> _deletedEntities = {};
  final Set<String> _partialTaskUpdateIds = {};

  OutboxPushOutcome buildOutcome() => OutboxPushOutcome(
    ackedSeqs: _ackedSeqs,
    pushedGroups: _pushedGroups,
    pushedLists: _pushedLists,
    pushedTasks: _pushedTasks,
    followUpPullFolderRemoteIds: _followUpPullFolderRemoteIds,
    deletedEntities: _deletedEntities,
    partialTaskUpdateIds: _partialTaskUpdateIds,
  );

  void recordCreatedRemoteId(
    SyncEntityType type,
    String localId,
    String remoteId,
  ) {
    _sessionRemoteIds[(type: type, localId: localId)] = remoteId;
    outbox.backfillRemoteId(type, localId, remoteId);
  }

  String? resolveSessionRemoteId(SyncEntityType type, String localId) =>
      _sessionRemoteIds[(type: type, localId: localId)];

  void markDeletedRemoteKey(SyncEntityType type, String remoteId) {
    _deletedRemoteKeys.add((type: type, remoteId: remoteId));
  }

  Future<void> commitOp({
    int? seq,
    ListGroup? group,
    TodoList? list,
    TaskItem? task,
    SyncEntityKey? deletedEntity,
    String? followUpFolderRemoteId,
    bool partialTaskUpdate = false,
  }) async {
    if (seq != null) _ackedSeqs.add(seq);
    if (group != null) _pushedGroups[group.id] = group;
    if (list != null) _pushedLists[list.id] = list;
    if (task != null) {
      final wasAlreadyConfirmed =
          _pushedTasks.containsKey(task.id) &&
          !_partialTaskUpdateIds.contains(task.id);
      _pushedTasks[task.id] = task;
      if (!partialTaskUpdate) {
        _partialTaskUpdateIds.remove(task.id);
      } else if (!wasAlreadyConfirmed) {
        _partialTaskUpdateIds.add(task.id);
      }
    }
    if (deletedEntity != null) _deletedEntities.add(deletedEntity);
    if (followUpFolderRemoteId != null) {
      _followUpPullFolderRemoteIds.add(followUpFolderRemoteId);
    }
    if (onItemCommitted == null) return;
    await onItemCommitted!(
      OutboxPushOutcome(
        ackedSeqs: [?seq],
        pushedGroups: group != null ? {group.id: group} : const {},
        pushedLists: list != null ? {list.id: list} : const {},
        pushedTasks: task != null ? {task.id: task} : const {},
        followUpPullFolderRemoteIds: followUpFolderRemoteId != null
            ? {followUpFolderRemoteId}
            : const {},
        deletedEntities: deletedEntity != null ? {deletedEntity} : const {},
        partialTaskUpdateIds: (task != null && partialTaskUpdate)
            ? {task.id}
            : const {},
      ),
    );
  }

  Future<void> commitRemoteDeletion(
    SyncOutboxOp op,
    SyncEntityKey entity, {
    String? remoteId,
  }) async {
    final effectiveRemoteId =
        remoteId ?? resolveSessionRemoteId(entity.type, entity.localId);
    if (effectiveRemoteId != null) {
      markDeletedRemoteKey(entity.type, effectiveRemoteId);
    }
    final pushedByType = <SyncEntityType, Map<String, Object?>>{
      SyncEntityType.group: _pushedGroups,
      SyncEntityType.list: _pushedLists,
      SyncEntityType.task: _pushedTasks,
    };
    pushedByType[entity.type]?.remove(entity.localId);
    if (entity.type == SyncEntityType.task) {
      _partialTaskUpdateIds.remove(entity.localId);
    }
    _log.info(
      'push DELETE-WINS ${entity.type.name} local=${entity.localId} '
      'remote=${shortSyncId(effectiveRemoteId)}',
    );
    await commitOp(seq: op.seq, deletedEntity: entity);
  }

  T? _resolveEntity<T extends Object>({
    required SyncEntityType entityType,
    required String localId,
    required Map<String, T> pushed,
    required List<T> Function(TodoState state) selector,
    required String Function(T item) idOf,
    required String? Function(T item) remoteIdOf,
    required T Function(T item, String remoteId) withRemoteId,
  }) {
    if (_deletedEntities.contains((type: entityType, localId: localId))) {
      return null;
    }
    final match = selector(readState())
        .firstWhereOrNull((e) => idOf(e) == localId);
    final raw = match == null ? null : (pushed[localId] ?? match);
    if (raw == null) return null;
    final rawRemoteId = remoteIdOf(raw);
    final resolvedRemoteId =
        resolveSessionRemoteId(entityType, localId) ?? rawRemoteId;
    final resolved = resolvedRemoteId != null && resolvedRemoteId != rawRemoteId
        ? withRemoteId(raw, resolvedRemoteId)
        : raw;
    final effectiveRemoteId = remoteIdOf(resolved);
    if (effectiveRemoteId != null &&
        _deletedRemoteKeys.contains((
          type: entityType,
          remoteId: effectiveRemoteId,
        ))) {
      return null;
    }
    return resolved;
  }

  ListGroup? resolveGroup(String localId) => _resolveEntity(
    entityType: SyncEntityType.group,
    localId: localId,
    pushed: _pushedGroups,
    selector: (s) => s.groups,
    idOf: (g) => g.id,
    remoteIdOf: (g) => g.remoteId,
    withRemoteId: (g, remoteId) => g.copyWith(remoteId: remoteId),
  );

  TodoList? resolveList(String localId) => _resolveEntity(
    entityType: SyncEntityType.list,
    localId: localId,
    pushed: _pushedLists,
    selector: (s) => s.lists,
    idOf: (l) => l.id,
    remoteIdOf: (l) => l.remoteId,
    withRemoteId: (l, remoteId) => l.copyWith(remoteId: remoteId),
  );

  TaskItem? resolveTask(String localId) {
    final resolved = _resolveEntity(
      entityType: SyncEntityType.task,
      localId: localId,
      pushed: _pushedTasks,
      selector: (s) => s.tasks,
      idOf: (t) => t.id,
      remoteIdOf: (t) => t.remoteId,
      withRemoteId: (t, remoteId) => t.copyWith(remoteId: remoteId),
    );
    if (resolved != null &&
        _deletedEntities.contains((
          type: SyncEntityType.list,
          localId: resolved.listId,
        ))) {
      return null;
    }
    return resolved;
  }

  String? resolveGroupRemoteId(String? groupId) {
    if (groupId == null) return null;
    final liveGroup = resolveGroup(groupId);
    if (liveGroup == null) return null;
    return liveGroup.remoteId ??
        resolveSessionRemoteId(SyncEntityType.group, groupId);
  }

  String? resolveLiveListRemoteId(String listId) {
    final liveList = resolveList(listId);
    if (liveList == null) return null;
    return liveList.remoteId ??
        resolveSessionRemoteId(SyncEntityType.list, listId);
  }

  String? resolveParentTaskRemoteId(SyncOutboxOp op) =>
      (op.parentLocalId != null
          ? (resolveSessionRemoteId(SyncEntityType.task, op.parentLocalId!) ??
                resolveTask(op.parentLocalId!)?.remoteId)
          : null) ??
      op.parentRemoteId;

  Set<T>? decodeEnumFields<T extends Enum>(
    Set<String> rawFields,
    List<T> values,
  ) {
    if (rawFields.isEmpty) return null;
    final byName = values.asNameMap();
    final result = rawFields.map((name) => byName[name]).nonNulls.toSet();
    return result.isEmpty ? null : result;
  }
}
