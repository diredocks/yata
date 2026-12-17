import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../models/task_item.dart' show RecurrenceType;
import '../../models/todo_list.dart'
    show ListThemeColor, ListThemePhoto, SmartListType, TaskSortOption;
import '../sync/sync_outbox.dart' show SyncEntityType, SyncOpKind;

part 'todo_database.g.dart';

/// Stores instant timestamps as UTC ISO-8601 strings with full sub-second precision.
class UtcDateTimeConverter extends TypeConverter<DateTime, String> {
  const UtcDateTimeConverter();

  @override
  DateTime fromSql(String fromDb) => DateTime.parse(fromDb).toUtc();

  @override
  String toSql(DateTime value) => value.toUtc().toIso8601String();
}

/// Stores local calendar dates without forcing UTC conversion.
class LocalDateTimeConverter extends TypeConverter<DateTime, String> {
  const LocalDateTimeConverter();

  @override
  DateTime fromSql(String fromDb) => DateTime.parse(fromDb);

  @override
  String toSql(DateTime value) => value.toIso8601String();
}

/// Stores arbitrary JSON object payloads (e.g. custom recurrence rules).
class JsonMapConverter extends TypeConverter<Map<String, dynamic>, String> {
  const JsonMapConverter();

  @override
  Map<String, dynamic> fromSql(String fromDb) {
    final decoded = jsonDecode(fromDb);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    throw FormatException('Expected a JSON object payload.', fromDb);
  }

  @override
  String toSql(Map<String, dynamic> value) => jsonEncode(value);
}

/// Stores sets of strings as JSON arrays (empty string for empty sets).
class StringSetConverter extends TypeConverter<Set<String>, String> {
  const StringSetConverter();

  @override
  Set<String> fromSql(String fromDb) {
    if (fromDb.isEmpty) return const <String>{};
    final decoded = jsonDecode(fromDb);
    if (decoded is! List) {
      throw FormatException('Expected a JSON array payload.', fromDb);
    }
    return {for (final item in decoded) item as String};
  }

  @override
  String toSql(Set<String> value) =>
      value.isEmpty ? '' : jsonEncode(value.toList(growable: false));
}

/// Drift table storing list groups per account.
class ListGroupRecords extends Table {
  TextColumn get accountKey => text()();
  TextColumn get id => text()();
  IntColumn get position => integer()();
  TextColumn get title => text()();
  BoolColumn get isExpanded => boolean()();
  TextColumn get remoteId => text().nullable()();
  TextColumn get orderDateTime =>
      text().map(const UtcDateTimeConverter()).nullable()();
  TextColumn get updatedAt =>
      text().map(const UtcDateTimeConverter()).nullable()();

  @override
  Set<Column<Object>> get primaryKey => {accountKey, id};
}

/// Drift table storing todo lists per account.
class TodoListRecords extends Table {
  TextColumn get accountKey => text()();
  TextColumn get id => text()();
  IntColumn get position => integer()();
  TextColumn get title => text()();
  TextColumn get smartType => textEnum<SmartListType>().nullable()();
  TextColumn get groupId => text().nullable()();
  TextColumn get emoji => text().nullable()();
  TextColumn get themeColor => textEnum<ListThemeColor>()();
  TextColumn get themePhoto => textEnum<ListThemePhoto>().nullable()();
  TextColumn get customBackgroundPath => text().nullable()();
  TextColumn get sortOption => textEnum<TaskSortOption>()();
  BoolColumn get sortAscending => boolean()();
  BoolColumn get showCompleted => boolean()();
  TextColumn get remoteId => text().nullable()();
  TextColumn get orderDateTime =>
      text().map(const UtcDateTimeConverter()).nullable()();
  TextColumn get updatedAt =>
      text().map(const UtcDateTimeConverter()).nullable()();

  @override
  Set<Column<Object>> get primaryKey => {accountKey, id};
}

/// Drift table storing tasks per account.
class TaskItemRecords extends Table {
  TextColumn get accountKey => text()();
  TextColumn get id => text()();
  TextColumn get listId => text()();
  IntColumn get position => integer()();
  TextColumn get title => text()();
  TextColumn get createdAt => text().map(const UtcDateTimeConverter())();
  BoolColumn get isCompleted => boolean()();
  BoolColumn get isImportant => boolean()();
  BoolColumn get isInMyDay => boolean()();
  TextColumn get myDayDate =>
      text().map(const LocalDateTimeConverter()).nullable()();
  TextColumn get postponedDay =>
      text().map(const LocalDateTimeConverter()).nullable()();
  TextColumn get dueDate =>
      text().map(const LocalDateTimeConverter()).nullable()();
  TextColumn get reminderAt =>
      text().map(const UtcDateTimeConverter()).nullable()();
  TextColumn get recurrence => textEnum<RecurrenceType>()();
  TextColumn get rawRecurrence =>
      text().map(const JsonMapConverter()).nullable()();
  TextColumn get note => text()();
  TextColumn get noteHtml => text()();
  TextColumn get noteContentType => text().nullable()();
  TextColumn get noteUpdatedAt =>
      text().map(const UtcDateTimeConverter()).nullable()();
  TextColumn get completedAt =>
      text().map(const UtcDateTimeConverter()).nullable()();
  TextColumn get remoteId => text().nullable()();
  TextColumn get remoteParentFolderId => text().nullable()();
  TextColumn get orderDateTime =>
      text().map(const UtcDateTimeConverter()).nullable()();
  TextColumn get committedOrder =>
      text().map(const UtcDateTimeConverter()).nullable()();
  TextColumn get changeKey => text().nullable()();
  TextColumn get updatedAt =>
      text().map(const UtcDateTimeConverter()).nullable()();

  @override
  Set<Column<Object>> get primaryKey => {accountKey, id};
}

/// Drift table storing ordered subtasks/steps belonging to a task.
class TaskStepRecords extends Table {
  TextColumn get accountKey => text()();
  TextColumn get taskId => text()();
  TextColumn get id => text()();
  IntColumn get position => integer()();
  TextColumn get title => text()();
  BoolColumn get isCompleted => boolean()();
  TextColumn get remoteId => text().nullable()();
  TextColumn get orderDateTime =>
      text().map(const UtcDateTimeConverter()).nullable()();

  @override
  Set<Column<Object>> get primaryKey => {accountKey, taskId, id};
}

/// Drift table storing ordered file/link attachments belonging to a task.
class TaskAttachmentRecords extends Table {
  TextColumn get accountKey => text()();
  TextColumn get taskId => text()();
  TextColumn get id => text()();
  IntColumn get position => integer()();
  TextColumn get displayName => text()();
  TextColumn get remoteId => text().nullable()();
  TextColumn get entityType => text()();
  TextColumn get entitySubType => text().nullable()();
  TextColumn get webLink => text().nullable()();
  TextColumn get contentType => text().nullable()();
  IntColumn get size => integer()();
  TextColumn get lastModifiedDateTime =>
      text().map(const UtcDateTimeConverter()).nullable()();
  TextColumn get localPath => text().nullable()();
  BoolColumn get isTransferring => boolean()();

  @override
  Set<Column<Object>> get primaryKey => {accountKey, taskId, id};
}

/// Drift table storing ordered sync outbox operations per account.
class SyncOutboxRecords extends Table {
  TextColumn get accountKey => text()();
  IntColumn get seq => integer()();
  TextColumn get entityType => textEnum<SyncEntityType>()();
  TextColumn get kind => textEnum<SyncOpKind>()();
  TextColumn get localId => text()();
  TextColumn get remoteId => text().nullable()();
  TextColumn get parentLocalId => text().nullable()();
  TextColumn get parentRemoteId => text().nullable()();
  TextColumn get fields => text().map(const StringSetConverter())();
  TextColumn get stepIds => text().map(const StringSetConverter())();
  TextColumn get baseNote => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {accountKey, seq};
}

/// Drift table storing per-account sync cursors and discovered endpoint.
class AccountSyncStateRecords extends Table {
  TextColumn get accountKey => text()();
  TextColumn get groupsDeltaLink => text().nullable()();
  TextColumn get foldersDeltaLink => text().nullable()();
  TextColumn get cachedEndpointUrl => text().nullable()();
  TextColumn get cachedEndpointFetchedAt =>
      text().map(const UtcDateTimeConverter()).nullable()();

  @override
  Set<Column<Object>> get primaryKey => {accountKey};
}

/// Drift table storing per-folder task delta links for an account.
class TaskDeltaLinkRecords extends Table {
  TextColumn get accountKey => text()();
  TextColumn get folderId => text()();
  TextColumn get deltaLink => text()();

  @override
  Set<Column<Object>> get primaryKey => {accountKey, folderId};
}

/// Relational Drift DAO; imports only enums so Drift codegen stays isolated
/// from Freezed models.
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
  Future<void> _replaceRecords<T extends Table, D>({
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

  Future<List<TodoListRecord>> selectTodoListRecords(String accountKey) =>
      (select(todoListRecords)
            ..where((t) => t.accountKey.equals(accountKey))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get();

  Future<void> replaceTodoListRecords(
    String accountKey,
    List<TodoListRecordsCompanion> rows,
  ) => _replaceRecords(
    table: todoListRecords,
    rows: rows,
    keepKeys: [
      for (final r in rows)
        if (r.id.present) r.id.value,
    ],
    scope: (t) => t.accountKey.equals(accountKey),
    keyColumn: (t) => t.id,
  );

  Future<List<ListGroupRecord>> selectListGroupRecords(String accountKey) =>
      (select(listGroupRecords)
            ..where((t) => t.accountKey.equals(accountKey))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get();

  Future<void> replaceListGroupRecords(
    String accountKey,
    List<ListGroupRecordsCompanion> rows,
  ) => _replaceRecords(
    table: listGroupRecords,
    rows: rows,
    keepKeys: [
      for (final r in rows)
        if (r.id.present) r.id.value,
    ],
    scope: (t) => t.accountKey.equals(accountKey),
    keyColumn: (t) => t.id,
  );

  Future<List<TaskItemRecord>> selectTaskItemRecords(String accountKey) =>
      (select(taskItemRecords)
            ..where((t) => t.accountKey.equals(accountKey))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get();

  Future<List<TaskStepRecord>> selectTaskStepRecords(String accountKey) =>
      (select(taskStepRecords)
            ..where((t) => t.accountKey.equals(accountKey))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get();

  Future<List<TaskAttachmentRecord>> selectTaskAttachmentRecords(
    String accountKey,
  ) =>
      (select(taskAttachmentRecords)
            ..where((t) => t.accountKey.equals(accountKey))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get();

  /// Applies a minimal row-level diff for tasks and their normalized child rows
  /// (steps and attachments) inside a single transaction.
  Future<void> applyTaskItemDiff(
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

  Future<List<SyncOutboxRecord>> selectSyncOutboxRecords(String accountKey) =>
      (select(syncOutboxRecords)
            ..where((t) => t.accountKey.equals(accountKey))
            ..orderBy([(t) => OrderingTerm.asc(t.seq)]))
          .get();

  Future<void> applySyncOutboxDelta(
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
  ) => _replaceRecords(
    table: taskDeltaLinkRecords,
    rows: rows,
    keepKeys: [
      for (final r in rows)
        if (r.folderId.present) r.folderId.value,
    ],
    scope: (t) => t.accountKey.equals(accountKey),
    keyColumn: (t) => t.folderId,
  );

  Future<void> deleteAllAccountRecords(String accountKey) {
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
