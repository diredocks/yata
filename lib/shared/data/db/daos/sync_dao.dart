import 'package:drift/drift.dart';

import 'package:yata/shared/data/db/todo_database.dart';

part 'sync_dao.g.dart';

/// Drift DAO owning sync outbox operations, account cursors, and per-folder
/// task delta links.
@DriftAccessor(
  tables: [SyncOutboxRecords, AccountSyncStateRecords, TaskDeltaLinkRecords],
)
class SyncDao extends DatabaseAccessor<TodoDatabase> with _$SyncDaoMixin {
  SyncDao(super.attachedDatabase);

  Future<List<SyncOutboxRecord>> selectOutbox(String accountKey) =>
      (select(syncOutboxRecords)
            ..where((t) => t.accountKey.equals(accountKey))
            ..orderBy([(t) => OrderingTerm.asc(t.seq)]))
          .get();

  Future<void> applyOutboxDelta(
    String accountKey, {
    required List<int> deleteSeqs,
    required List<SyncOutboxRecordsCompanion> upserts,
  }) {
    if (deleteSeqs.isEmpty && upserts.isEmpty) return Future<void>.value();
    return transaction(() async {
      if (deleteSeqs.isNotEmpty) {
        await (delete(syncOutboxRecords)..where(
              (t) => t.accountKey.equals(accountKey) & t.seq.isIn(deleteSeqs),
            ))
            .go();
      }
      if (upserts.isNotEmpty) {
        await batch(
          (b) => b.insertAll(
            syncOutboxRecords,
            upserts,
            mode: InsertMode.insertOrReplace,
          ),
        );
      }
    });
  }

  Future<AccountSyncStateRecord?> selectAccountSyncState(String accountKey) =>
      (select(
        accountSyncStateRecords,
      )..where((t) => t.accountKey.equals(accountKey))).getSingleOrNull();

  Future<void> upsertAccountSyncState(AccountSyncStateRecordsCompanion row) =>
      into(accountSyncStateRecords).insertOnConflictUpdate(row);

  Future<List<TaskDeltaLinkRecord>> selectTaskDeltaLinks(String accountKey) =>
      (select(
        taskDeltaLinkRecords,
      )..where((t) => t.accountKey.equals(accountKey))).get();

  Future<void> replaceTaskDeltaLinks(
    String accountKey,
    List<TaskDeltaLinkRecordsCompanion> rows,
  ) => attachedDatabase.replaceScopedRecords(
    table: taskDeltaLinkRecords,
    rows: rows,
    keepKeys: [
      for (final r in rows)
        if (r.folderId.present) r.folderId.value,
    ],
    scope: (t) => t.accountKey.equals(accountKey),
    keyColumn: (t) => t.folderId,
  );

  Future<void> deleteAccountSyncState(String accountKey) {
    return transaction(() async {
      await (delete(
        syncOutboxRecords,
      )..where((t) => t.accountKey.equals(accountKey))).go();
      await (delete(
        accountSyncStateRecords,
      )..where((t) => t.accountKey.equals(accountKey))).go();
      await (delete(
        taskDeltaLinkRecords,
      )..where((t) => t.accountKey.equals(accountKey))).go();
    });
  }
}
