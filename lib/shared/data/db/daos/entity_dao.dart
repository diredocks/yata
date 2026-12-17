import 'package:drift/drift.dart';

import 'package:yata/shared/data/db/todo_database.dart';

part 'entity_dao.g.dart';

/// Drift DAO owning per-account entity tables (groups, lists, tasks, steps,
/// and attachments).
@DriftAccessor(
  tables: [
    ListGroupRecords,
    TodoListRecords,
    TaskItemRecords,
    TaskStepRecords,
    TaskAttachmentRecords,
  ],
)
class EntityDao extends DatabaseAccessor<TodoDatabase> with _$EntityDaoMixin {
  EntityDao(super.attachedDatabase);

  Future<List<ListGroupRecord>> selectGroups(String accountKey) =>
      (select(listGroupRecords)
            ..where((t) => t.accountKey.equals(accountKey))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get();

  Future<void> replaceGroups(
    String accountKey,
    List<ListGroupRecordsCompanion> rows,
  ) => attachedDatabase.replaceScopedRecords(
    table: listGroupRecords,
    rows: rows,
    keepKeys: [
      for (final r in rows)
        if (r.id.present) r.id.value,
    ],
    scope: (t) => t.accountKey.equals(accountKey),
    keyColumn: (t) => t.id,
  );

  Future<List<TodoListRecord>> selectLists(String accountKey) =>
      (select(todoListRecords)
            ..where((t) => t.accountKey.equals(accountKey))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get();

  Future<void> replaceLists(
    String accountKey,
    List<TodoListRecordsCompanion> rows,
  ) => attachedDatabase.replaceScopedRecords(
    table: todoListRecords,
    rows: rows,
    keepKeys: [
      for (final r in rows)
        if (r.id.present) r.id.value,
    ],
    scope: (t) => t.accountKey.equals(accountKey),
    keyColumn: (t) => t.id,
  );

  Future<List<TaskItemRecord>> selectTasks(String accountKey) =>
      (select(taskItemRecords)
            ..where((t) => t.accountKey.equals(accountKey))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get();

  Future<List<TaskStepRecord>> selectSteps(String accountKey) =>
      (select(taskStepRecords)
            ..where((t) => t.accountKey.equals(accountKey))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get();

  Future<List<TaskAttachmentRecord>> selectAttachments(String accountKey) =>
      (select(taskAttachmentRecords)
            ..where((t) => t.accountKey.equals(accountKey))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get();

  /// Applies a minimal row-level diff for tasks and their normalized child rows
  /// (steps and attachments) inside a single transaction.
  Future<void> applyTaskDiff(
    String accountKey, {
    required List<TaskItemRecordsCompanion> upserts,
    required List<TaskStepRecordsCompanion> stepRows,
    required List<TaskAttachmentRecordsCompanion> attachmentRows,
    required List<String> touchedTaskIds,
    required List<String> deleteIds,
  }) {
    if (upserts.isEmpty && deleteIds.isEmpty) return Future<void>.value();
    return transaction(() async {
      if (deleteIds.isNotEmpty) {
        await (delete(taskItemRecords)..where(
              (t) => t.accountKey.equals(accountKey) & t.id.isIn(deleteIds),
            ))
            .go();
      }
      if (touchedTaskIds.isNotEmpty) {
        await (delete(taskStepRecords)..where(
              (t) =>
                  t.accountKey.equals(accountKey) &
                  t.taskId.isIn(touchedTaskIds),
            ))
            .go();
        await (delete(taskAttachmentRecords)..where(
              (t) =>
                  t.accountKey.equals(accountKey) &
                  t.taskId.isIn(touchedTaskIds),
            ))
            .go();
      }
      if (upserts.isNotEmpty ||
          stepRows.isNotEmpty ||
          attachmentRows.isNotEmpty) {
        await batch((b) {
          if (upserts.isNotEmpty) {
            b.insertAll(
              taskItemRecords,
              upserts,
              mode: InsertMode.insertOrReplace,
            );
          }
          if (stepRows.isNotEmpty) {
            b.insertAll(
              taskStepRecords,
              stepRows,
              mode: InsertMode.insertOrReplace,
            );
          }
          if (attachmentRows.isNotEmpty) {
            b.insertAll(
              taskAttachmentRecords,
              attachmentRows,
              mode: InsertMode.insertOrReplace,
            );
          }
        });
      }
    });
  }

  Future<void> deleteAccountEntities(String accountKey) {
    return transaction(() async {
      await (delete(
        listGroupRecords,
      )..where((t) => t.accountKey.equals(accountKey))).go();
      await (delete(
        todoListRecords,
      )..where((t) => t.accountKey.equals(accountKey))).go();
      await (delete(
        taskItemRecords,
      )..where((t) => t.accountKey.equals(accountKey))).go();
      await (delete(
        taskStepRecords,
      )..where((t) => t.accountKey.equals(accountKey))).go();
      await (delete(
        taskAttachmentRecords,
      )..where((t) => t.accountKey.equals(accountKey))).go();
    });
  }
}
