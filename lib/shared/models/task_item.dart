import 'package:freezed_annotation/freezed_annotation.dart';

part 'task_item.freezed.dart';

enum RecurrenceType { none, daily, weekdays, weekly, monthly, yearly }

@freezed
abstract class TaskStep with _$TaskStep {
  const factory TaskStep({
    required String id,
    required String title,
    @Default(false) bool isCompleted,
    String? remoteId,
    DateTime? orderDateTime,
  }) = _TaskStep;
}

@freezed
abstract class TaskAttachment with _$TaskAttachment {
  const TaskAttachment._();

  const factory TaskAttachment({
    required String id,
    required String displayName,
    String? remoteId,
    @Default('file') String entityType,
    String? entitySubType,
    String? webLink,
    String? contentType,
    @Default(0) int size,
    DateTime? lastModifiedDateTime,
    String? localPath,
    @Default(false) bool isTransferring,
  }) = _TaskAttachment;

  bool get isLinkOnly {
    final normalizedType = entityType.toLowerCase();
    if (normalizedType == 'plannertaskweburl') return true;
    return normalizedType != 'file' &&
        normalizedType != 'wunderlistfile' &&
        entitySubType?.toLowerCase() != 'exchange-file-attachment' &&
        webLink != null &&
        (webLink!.startsWith('https://') || webLink!.startsWith('http://'));
  }

  /// Uppercase file badge label (e.g. `PDF`, `JPG`, `DOC`, `LINK`), or null.
  String? get badgeLabel {
    if (isLinkOnly) return 'LINK';
    final dotIdx = displayName.lastIndexOf('.');
    if (dotIdx >= 0 && dotIdx < displayName.length - 1) {
      final ext = displayName.substring(dotIdx + 1).toUpperCase();
      if (ext.length <= 4) {
        return switch (ext) {
          'JPEG' => 'JPG',
          'DOCX' => 'DOC',
          'XLSX' => 'XLS',
          'PPTX' => 'PPT',
          _ => ext,
        };
      }
    }
    return null;
  }
}

@freezed
abstract class TaskItem with _$TaskItem {
  const TaskItem._();

  const factory TaskItem({
    required String id,
    required String listId,
    required String title,
    required DateTime createdAt,
    @Default(false) bool isCompleted,
    @Default(false) bool isImportant,
    @Default(false) bool isInMyDay,
    DateTime? myDayDate,
    DateTime? postponedDay,
    DateTime? dueDate,
    DateTime? reminderAt,
    @Default(RecurrenceType.none) RecurrenceType recurrence,
    Map<String, dynamic>? rawRecurrence,
    @Default('') String note,
    @Default('') String noteHtml,
    String? noteContentType,
    DateTime? noteUpdatedAt,
    DateTime? completedAt,
    @Default(<TaskStep>[]) List<TaskStep> steps,
    @Default(<TaskAttachment>[]) List<TaskAttachment> attachments,
    String? remoteId,
    String? remoteParentFolderId,
    DateTime? orderDateTime,
    DateTime? committedOrder,
    String? changeKey,
    DateTime? updatedAt,
  }) = _TaskItem;

  bool get hasRecurrence =>
      recurrence != RecurrenceType.none ||
      (rawRecurrence != null && rawRecurrence!.isNotEmpty);

  int get completedStepsCount => steps.where((step) => step.isCompleted).length;

  bool get isHtmlNote => noteContentType?.trim().toLowerCase() == 'html';

  bool get hasNote =>
      note.trim().isNotEmpty || noteHtml.toLowerCase().contains('<img');

  bool get isOverdue {
    if (dueDate == null || isCompleted) return false;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final due = DateTime(dueDate!.year, dueDate!.month, dueDate!.day);
    return due.isBefore(today);
  }
}

@freezed
abstract class TaskEntryDraft with _$TaskEntryDraft {
  const factory TaskEntryDraft({
    required String title,
    String? targetListId,
    DateTime? dueDate,
    DateTime? reminderAt,
    @Default(RecurrenceType.none) RecurrenceType recurrence,
    Map<String, dynamic>? rawRecurrence,
  }) = _TaskEntryDraft;
}
