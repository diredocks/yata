import 'package:drift/drift.dart' show Value;

import 'package:yata/shared/models/task_item.dart';
import 'package:yata/shared/models/todo_list.dart';
import 'package:yata/shared/models/sync_outbox.dart';
import 'package:yata/shared/data/db/todo_database.dart';

ListGroupRecordsCompanion listGroupToCompanion(
  String accountKey,
  ListGroup group,
  int position,
) => ListGroupRecordsCompanion.insert(
  accountKey: accountKey,
  id: group.id,
  position: position,
  title: group.title,
  isExpanded: group.isExpanded,
  remoteId: Value(group.remoteId),
  orderDateTime: Value(group.orderDateTime),
  updatedAt: Value(group.updatedAt),
);

ListGroup listGroupFromRecord(ListGroupRecord row) => ListGroup(
  id: row.id,
  title: row.title,
  isExpanded: row.isExpanded,
  remoteId: row.remoteId,
  orderDateTime: row.orderDateTime,
  updatedAt: row.updatedAt,
);

TodoListRecordsCompanion todoListToCompanion(
  String accountKey,
  TodoList list,
  int position,
) => TodoListRecordsCompanion.insert(
  accountKey: accountKey,
  id: list.id,
  position: position,
  title: list.title,
  smartType: Value(list.smartType),
  groupId: Value(list.groupId),
  emoji: Value(list.emoji),
  themeColor: list.themeColor,
  themePhoto: Value(list.themePhoto),
  customBackgroundPath: Value(list.customBackgroundPath),
  sortOption: list.sortOption,
  sortAscending: list.sortAscending,
  showCompleted: list.showCompleted,
  remoteId: Value(list.remoteId),
  orderDateTime: Value(list.orderDateTime),
  updatedAt: Value(list.updatedAt),
);

TodoList todoListFromRecord(TodoListRecord row) => TodoList(
  id: row.id,
  title: row.title,
  smartType: row.smartType,
  groupId: row.groupId,
  emoji: row.emoji,
  themeColor: row.themeColor,
  themePhoto: row.themePhoto,
  customBackgroundPath: row.customBackgroundPath,
  sortOption: row.sortOption,
  sortAscending: row.sortAscending,
  showCompleted: row.showCompleted,
  remoteId: row.remoteId,
  orderDateTime: row.orderDateTime,
  updatedAt: row.updatedAt,
);

TaskItemRecordsCompanion taskItemToCompanion(
  String accountKey,
  TaskItem task,
  int position,
) => TaskItemRecordsCompanion.insert(
  accountKey: accountKey,
  id: task.id,
  listId: task.listId,
  position: position,
  title: task.title,
  createdAt: task.createdAt,
  isCompleted: task.isCompleted,
  isImportant: task.isImportant,
  isInMyDay: task.isInMyDay,
  myDayDate: Value(task.myDayDate),
  postponedDay: Value(task.postponedDay),
  dueDate: Value(task.dueDate),
  reminderAt: Value(task.reminderAt),
  recurrence: task.recurrence,
  rawRecurrence: Value(task.rawRecurrence),
  note: task.note,
  noteHtml: task.noteHtml,
  noteContentType: Value(task.noteContentType),
  noteUpdatedAt: Value(task.noteUpdatedAt),
  completedAt: Value(task.completedAt),
  remoteId: Value(task.remoteId),
  remoteParentFolderId: Value(task.remoteParentFolderId),
  orderDateTime: Value(task.orderDateTime),
  committedOrder: Value(task.committedOrder),
  changeKey: Value(task.changeKey),
  updatedAt: Value(task.updatedAt),
);

TaskStepRecordsCompanion taskStepToCompanion(
  String accountKey,
  String taskId,
  TaskStep step,
  int position,
) => TaskStepRecordsCompanion.insert(
  accountKey: accountKey,
  taskId: taskId,
  id: step.id,
  position: position,
  title: step.title,
  isCompleted: step.isCompleted,
  remoteId: Value(step.remoteId),
  orderDateTime: Value(step.orderDateTime),
);

TaskStep taskStepFromRecord(TaskStepRecord row) => TaskStep(
  id: row.id,
  title: row.title,
  isCompleted: row.isCompleted,
  remoteId: row.remoteId,
  orderDateTime: row.orderDateTime,
);

TaskAttachmentRecordsCompanion taskAttachmentToCompanion(
  String accountKey,
  String taskId,
  TaskAttachment attachment,
  int position,
) => TaskAttachmentRecordsCompanion.insert(
  accountKey: accountKey,
  taskId: taskId,
  id: attachment.id,
  position: position,
  displayName: attachment.displayName,
  remoteId: Value(attachment.remoteId),
  entityType: attachment.entityType,
  entitySubType: Value(attachment.entitySubType),
  webLink: Value(attachment.webLink),
  contentType: Value(attachment.contentType),
  size: attachment.size,
  lastModifiedDateTime: Value(attachment.lastModifiedDateTime),
  localPath: Value(attachment.localPath),
  isTransferring: attachment.isTransferring,
);

TaskAttachment taskAttachmentFromRecord(TaskAttachmentRecord row) =>
    TaskAttachment(
      id: row.id,
      displayName: row.displayName,
      remoteId: row.remoteId,
      entityType: row.entityType,
      entitySubType: row.entitySubType,
      webLink: row.webLink,
      contentType: row.contentType,
      size: row.size,
      lastModifiedDateTime: row.lastModifiedDateTime,
      localPath: row.localPath,
      isTransferring: row.isTransferring,
    );

TaskItem taskItemFromRecords(
  TaskItemRecord row,
  List<TaskStepRecord> steps,
  List<TaskAttachmentRecord> attachments,
) => TaskItem(
  id: row.id,
  listId: row.listId,
  title: row.title,
  createdAt: row.createdAt,
  isCompleted: row.isCompleted,
  isImportant: row.isImportant,
  isInMyDay: row.isInMyDay,
  myDayDate: row.myDayDate,
  postponedDay: row.postponedDay,
  dueDate: row.dueDate,
  reminderAt: row.reminderAt,
  recurrence: row.recurrence,
  rawRecurrence: row.rawRecurrence,
  note: row.note,
  noteHtml: row.noteHtml,
  noteContentType: row.noteContentType,
  noteUpdatedAt: row.noteUpdatedAt,
  completedAt: row.completedAt,
  steps: [for (final step in steps) taskStepFromRecord(step)],
  attachments: [
    for (final attachment in attachments) taskAttachmentFromRecord(attachment),
  ],
  remoteId: row.remoteId,
  remoteParentFolderId: row.remoteParentFolderId,
  orderDateTime: row.orderDateTime,
  committedOrder: row.committedOrder,
  changeKey: row.changeKey,
  updatedAt: row.updatedAt,
);

SyncOutboxRecordsCompanion syncOutboxOpToCompanion(
  String accountKey,
  SyncOutboxOp op,
) => SyncOutboxRecordsCompanion.insert(
  accountKey: accountKey,
  seq: op.seq,
  entityType: op.entityType,
  kind: op.kind,
  localId: op.localId,
  remoteId: Value(op.remoteId),
  parentLocalId: Value(op.parentLocalId),
  parentRemoteId: Value(op.parentRemoteId),
  fields: op.fields,
  stepIds: op.stepIds,
  baseNote: Value(op.baseNote),
);

SyncOutboxOp syncOutboxOpFromRecord(SyncOutboxRecord row) => SyncOutboxOp(
  seq: row.seq,
  entityType: row.entityType,
  kind: row.kind,
  localId: row.localId,
  remoteId: row.remoteId,
  parentLocalId: row.parentLocalId,
  parentRemoteId: row.parentRemoteId,
  fields: row.fields,
  stepIds: row.stepIds,
  baseNote: row.baseNote,
);
