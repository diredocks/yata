import 'package:drift/drift.dart';

import 'package:yata/shared/models/task_item.dart' show RecurrenceType;
import 'package:yata/shared/models/todo_list.dart'
    show ListThemeColor, ListThemePhoto, SmartListType, TaskSortOption;
import 'package:yata/shared/data/db/drift_converters.dart';

/// Shared ownership column for every per-account table.
mixin AccountScopedTable on Table {
  TextColumn get accountKey => text()();
}

/// Shared key and ordering columns for top-level account entities.
mixin OrderedEntityTable on Table {
  TextColumn get accountKey => text()();
  TextColumn get id => text()();
  IntColumn get position => integer()();
}

/// Shared ownership, parent foreign key, and ordering columns for task children.
mixin TaskChildTable on Table {
  TextColumn get accountKey => text()();
  TextColumn get taskId => text()();
  TextColumn get id => text()();
  IntColumn get position => integer()();
}

/// Drift table storing list groups per account.
class ListGroupRecords() extends Table with OrderedEntityTable {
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
class TodoListRecords() extends Table with OrderedEntityTable {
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
class TaskItemRecords() extends Table with OrderedEntityTable {
  TextColumn get listId => text()();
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
class TaskStepRecords() extends Table with TaskChildTable {
  TextColumn get title => text()();
  BoolColumn get isCompleted => boolean()();
  TextColumn get remoteId => text().nullable()();
  TextColumn get orderDateTime =>
      text().map(const UtcDateTimeConverter()).nullable()();

  @override
  Set<Column<Object>> get primaryKey => {accountKey, taskId, id};
}

/// Drift table storing ordered file/link attachments belonging to a task.
class TaskAttachmentRecords() extends Table with TaskChildTable {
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
