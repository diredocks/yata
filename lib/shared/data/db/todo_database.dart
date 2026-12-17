import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:yata/shared/models/task_item.dart' show RecurrenceType;
import 'package:yata/shared/models/todo_list.dart'
    show ListThemeColor, ListThemePhoto, SmartListType, TaskSortOption;
import 'package:yata/shared/models/sync_outbox.dart'
    show SyncEntityType, SyncOpKind;
import 'package:yata/shared/data/db/daos/entity_dao.dart';
import 'package:yata/shared/data/db/daos/sync_dao.dart';
import 'package:yata/shared/data/db/drift_converters.dart';
import 'package:yata/shared/data/db/tables/entity_tables.dart';
import 'package:yata/shared/data/db/tables/sync_tables.dart';

export 'package:yata/shared/data/db/daos/entity_dao.dart';
export 'package:yata/shared/data/db/daos/sync_dao.dart';
export 'package:yata/shared/data/db/tables/entity_tables.dart';
export 'package:yata/shared/data/db/tables/sync_tables.dart';

part 'todo_database.g.dart';

/// Relational Drift database wiring [EntityDao] and [SyncDao] without importing
/// Freezed models so Drift codegen stays isolated.
@DriftDatabase(
  tables: [
    ListGroupRecords,
    TodoListRecords,
    TaskItemRecords,
    TaskStepRecords,
    TaskAttachmentRecords,
    SyncOutboxRecords,
    AccountSyncStateRecords,
    TaskDeltaLinkRecords,
  ],
  daos: [EntityDao, SyncDao],
)
class TodoDatabase extends _$TodoDatabase {
  TodoDatabase([QueryExecutor? executor])
    : _persistToSqlite =
          executor != null ||
          (kIsWeb || !Platform.environment.containsKey('FLUTTER_TEST')),
      super(executor ?? _openConnection());

  final bool _persistToSqlite;

  /// In-memory sessions keep their data in the repository cache instead.
  bool get persistToSqlite => _persistToSqlite;

  @override
  int get schemaVersion => 1;

  static QueryExecutor _openConnection() {
    if (!kIsWeb && Platform.environment.containsKey('FLUTTER_TEST')) {
      return NativeDatabase.memory();
    }
    return LazyDatabase(() async {
      final dir = await getApplicationSupportDirectory();
      final file = File(p.join(dir.path, 'yata.sqlite'));
      return NativeDatabase.createInBackground(
        file,
        setup: (database) {
          database.execute('PRAGMA journal_mode=WAL;');
          database.execute('PRAGMA busy_timeout=5000;');
        },
      );
    });
  }

  /// Transactional row-level diff upsert: prunes only removed keys within
  /// [scope] and upserts present [rows] without wiping the table.
  Future<void> replaceScopedRecords<T extends Table, D>({
    required TableInfo<T, D> table,
    required List<Insertable<D>> rows,
    required List<String> keepKeys,
    required Expression<bool> Function(T t) scope,
    required GeneratedColumn<String> Function(T t) keyColumn,
  }) {
    return transaction(() async {
      if (keepKeys.isEmpty) {
        await (delete(table)..where(scope)).go();
        return;
      }
      await (delete(
        table,
      )..where((t) => scope(t) & keyColumn(t).isNotIn(keepKeys))).go();
      await batch(
        (b) => b.insertAll(table, rows, mode: InsertMode.insertOrReplace),
      );
    });
  }

  Future<void> deleteAllAccountRecords(String accountKey) {
    return transaction(() async {
      await entityDao.deleteAccountEntities(accountKey);
      await syncDao.deleteAccountSyncState(accountKey);
    });
  }
}
