import 'dart:io';

import 'package:collection/collection.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:result_dart/result_dart.dart';

import '../core/error/app_error.dart';
import '../core/result/app_result.dart';
import '../l10n/app_localizations.dart';
import '../models/task_item.dart';
import '../models/todo_list.dart';
import '../data/state/todo_derived_providers.dart';
import '../data/state/todo_provider.dart';
import '../data/state/todo_settings_provider.dart';
import '../sync/remote_deletion_provider.dart';
import '../ui/app_toast.dart';
import '../ui/completion_sound_service.dart';
import '../theme/todo_theme.dart';
import 'attachments/attachment_service.dart';
import 'attachments/attachments_card_view.dart';
import 'details/detail_cards.dart';
import 'header/details_header_view.dart';
import 'note/note_card_view.dart';
import '../ui/widgets/task_pickers.dart';
import 'steps/steps_section.dart';
import 'attachments/attachment_format.dart';
import '../data/attachments/attachment_storage.dart';

/// Task detail view matching `detailview/DetailViewFragment`.
/// Route matching the original app's `DetailViewActivity` shared-element
/// expand/collapse + fade transition (`detailview_shared_enter.xml` &
/// `detailview_enter.xml` / `detailview_return.xml`).
Route<void> buildDetailViewRoute({required String taskId}) {
  return PageRouteBuilder<void>(
    transitionDuration: const Duration(milliseconds: 260),
    reverseTransitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (context, animation, secondaryAnimation) =>
        DetailViewScreen(taskId: taskId),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(opacity: curved, child: child);
    },
  );
}

class DetailViewScreen extends ConsumerStatefulWidget {
  const DetailViewScreen({
    super.key,
    required this.taskId,
    this.listTitle,
    this.onClose,
  });

  final String taskId;
  final String? listTitle;
  final VoidCallback? onClose;

  @override
  ConsumerState<DetailViewScreen> createState() => _DetailViewScreenState();
}

class _DetailViewScreenState extends ConsumerState<DetailViewScreen> {
  void _close() {
    final onClose = widget.onClose;
    if (onClose != null) {
      onClose();
      return;
    }
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    Navigator.of(context).popUntil((candidate) => candidate == route);
    Navigator.of(context).pop();
  }

  Future<void> _pickDueDate(TaskItem task, WeekStart startOfWeek) async {
    final result = await showDueDatePickerSheet(
      context,
      startOfWeek: startOfWeek,
      initialDate: task.dueDate,
      includeRemoveOption: task.dueDate != null,
    );
    if (result == null || !mounted) return;
    if (result.cleared) {
      ref.read(todoProvider.notifier).setTaskDueDate(task.id, null);
    } else if (result.date != null) {
      ref.read(todoProvider.notifier).setTaskDueDate(task.id, result.date);
    }
  }

  Future<void> _pickReminder(TaskItem task, WeekStart startOfWeek) async {
    final picked = await showReminderPickerSheet(
      context,
      startOfWeek: startOfWeek,
      initialReminder: task.reminderAt,
    );
    if (picked != null && mounted) {
      ref.read(todoProvider.notifier).setTaskReminder(task.id, picked);
    }
  }

  Future<void> _pickRecurrence(TaskItem task) async {
    final picked = await showRecurrencePickerSheet(
      context,
      initialRecurrence: task.recurrence,
      initialRawRecurrence: task.rawRecurrence,
      dueDate: task.dueDate,
    );

    if (picked != null && mounted) {
      ref
          .read(todoProvider.notifier)
          .setTaskRecurrence(
            task.id,
            picked.recurrence,
            rawRecurrence: picked.rawRecurrence,
          );
    }
  }

  Future<void> _confirmDeleteStep(TaskItem task, String stepId) async {
    final l10n = AppLocalizations.of(context);
    final confirmRequired = ref
        .read(todoSettingsProvider)
        .confirmBeforeDeleting;

    if (confirmRequired) {
      final stepTitle =
          task.steps.firstWhereOrNull((s) => s.id == stepId)?.title ?? '';
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l10n.deleteStep),
          content: Text(l10n.deleteTaskConfirm(stepTitle)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(l10n.delete),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    ref.read(todoProvider.notifier).deleteStep(task.id, stepId);
  }

  Future<({String sourcePath, String fileName})?> _pickAttachmentSource(
    AttachmentSourceChoice choice,
  ) async {
    if (choice == AttachmentSourceChoice.camera) {
      final photo = await ImagePicker().pickImage(source: ImageSource.camera);
      if (photo == null || photo.path.isEmpty) return null;
      final name = photo.name.isNotEmpty
          ? photo.name
          : 'JPG_${DateTime.now().millisecondsSinceEpoch}.jpg';
      return (sourcePath: photo.path, fileName: name);
    }

    final files = await FilePicker.pickFiles();
    if (files.isEmpty) return null;
    final picked = files.first;
    final path = picked.path;
    if (path == null || path.isEmpty) return null;
    return (sourcePath: path, fileName: picked.name);
  }

  AsyncAppResult<
    ({String attachmentId, String fileName, String localPath, int size})
  >
  _stagePickedAttachment({
    required TaskItem task,
    required String sourcePath,
    required String fileName,
  }) async {
    final service = ref.read(attachmentServiceProvider);
    final attachmentId = ref.read(todoProvider.notifier).nextAttachmentId();
    final resolvedName = AttachmentStorage.sanitizeFileName(
      fileName.isNotEmpty ? fileName : p.basename(sourcePath),
    );
    final sourceFile = File(sourcePath);
    if (!await sourceFile.exists()) {
      return const Failure(AppError.notFound(entity: 'attachmentSource'));
    }

    final fileSizeResult = await guardAsync(
      sourceFile.length,
      operation: 'readAttachmentSize',
    );
    if (fileSizeResult.isError()) {
      return Failure(fileSizeResult.exceptionOrNull()!);
    }

    if (exceedsTaskSizeLimit(task, fileSizeResult.getOrThrow())) {
      return const Failure(
        AppError.validation(message: 'Attachment total exceeds 25 MB limit'),
      );
    }

    return guardAsync(() async {
      final staged = await service.stageLocalFile(
        attachmentId: attachmentId,
        sourcePath: sourcePath,
        fileName: resolvedName,
      );
      return (
        attachmentId: attachmentId,
        fileName: resolvedName,
        localPath: staged.localPath,
        size: staged.size,
      );
    }, operation: 'stageLocalAttachment');
  }

  Future<void> _addAttachment(TaskItem task) async {
    final l10n = AppLocalizations.of(context);
    final choice = await showAttachmentSourceSheet(context);
    if (choice == null || !mounted) return;

    final picked = await _pickAttachmentSource(choice);
    if (picked == null || !mounted) return;

    final stageResult = await _stagePickedAttachment(
      task: task,
      sourcePath: picked.sourcePath,
      fileName: picked.fileName,
    );

    if (choice == AttachmentSourceChoice.file &&
        (Platform.isAndroid || Platform.isIOS)) {
      await guardAsyncUnit(
        FilePicker.clearTemporaryFiles,
        operation: 'clearFilePickerTempFiles',
      );
    }

    if (!mounted) return;
    if (stageResult.isError()) {
      if (stageResult.exceptionOrNull() is ValidationError) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l10n.attachmentTotalTooLarge)));
      }
      return;
    }

    final staged = stageResult.getOrThrow();
    ref
        .read(todoProvider.notifier)
        .addAttachment(
          task.id,
          TaskAttachment(
            id: staged.attachmentId,
            displayName: staged.fileName,
            entityType: 'file',
            contentType: guessContentType(staged.fileName),
            size: staged.size,
            lastModifiedDateTime: DateTime.now().toUtc(),
            localPath: staged.localPath,
            isTransferring: task.remoteId != null,
          ),
        );
  }

  Future<void> _tapAttachment(TaskItem task, TaskAttachment attachment) async {
    final l10n = AppLocalizations.of(context);
    final service = ref.read(attachmentServiceProvider);
    final notifier = ref.read(todoProvider.notifier);

    if (attachment.isLinkOnly) {
      final res = await service.openAttachment(attachment);
      if (res.isError() && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.attachmentOpenError)));
      }
      return;
    }

    final localPath = attachment.localPath;
    if (localPath != null &&
        localPath.isNotEmpty &&
        await File(localPath).exists()) {
      final res = await service.openAttachment(attachment);
      if (res.isError() && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.attachmentOpenError)));
      }
      return;
    }

    notifier.updateAttachment(
      task.id,
      attachment.copyWith(isTransferring: true),
    );
    final downloadRes = await service.downloadAttachment(attachment);
    if (!mounted) return;

    if (downloadRes.isError()) {
      notifier.updateAttachment(
        task.id,
        attachment.copyWith(isTransferring: false),
      );
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.attachmentDownloadError)));
      return;
    }

    final downloadedPath = downloadRes.getOrThrow();
    final updatedAttachment = attachment.copyWith(
      localPath: downloadedPath,
      isTransferring: false,
    );
    notifier.updateAttachment(task.id, updatedAttachment);

    final openRes = await service.openAttachment(updatedAttachment);
    if (openRes.isError() && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.attachmentOpenError)));
    }
  }

  Future<void> _confirmDeleteAttachment(
    TaskItem task,
    TaskAttachment attachment,
  ) async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.deleteFileTitle),
        content: Text(l10n.deleteFileConfirm(attachment.displayName)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    ref.read(todoProvider.notifier).deleteAttachment(task.id, attachment.id);
  }

  Future<void> _confirmDelete(TaskItem task) async {
    final l10n = AppLocalizations.of(context);
    final confirmRequired = ref
        .read(todoSettingsProvider)
        .confirmBeforeDeleting;

    if (confirmRequired) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l10n.deleteTaskTitle),
          content: Text(l10n.deleteTaskConfirm(task.title)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(l10n.delete),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    ref.read(todoProvider.notifier).deleteTask(task.id);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(taskByIdProvider(widget.taskId).select((t) => t != null), (
      _,
      exists,
    ) {
      if (exists) return;
      if (ref.read(remoteDeletionProvider).wasTaskRemoved(widget.taskId)) {
        showAppToast(context, AppLocalizations.of(context).taskNoLongerExists);
      }
      _close();
    });
    final task = ref.watch(taskByIdProvider(widget.taskId));
    if (task == null) {
      return const SizedBox.shrink();
    }
    final originList = ref.watch(listByIdProvider(task.listId));
    final viewSettings = ref.watch(
      todoSettingsProvider.select(
        (s) => (useDynamicColor: s.useDynamicColor, startOfWeek: s.startOfWeek),
      ),
    );
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final useDynamicColors =
        viewSettings.useDynamicColor &&
        theme.scaffoldBackgroundColor != TodoColors.primaryBackgroundLight &&
        theme.scaffoldBackgroundColor != TodoColors.primaryBackgroundDark;
    final primaryBg = useDynamicColors
        ? theme.colorScheme.surfaceContainerLow
        : TodoColors.detailHeaderBackground(theme.brightness);
    final bodyBg = useDynamicColors
        ? theme.scaffoldBackgroundColor
        : TodoColors.detailBodyBackground(theme.brightness);
    final cardBg = useDynamicColors
        ? theme.colorScheme.surfaceContainerLow
        : (isDark ? TodoColors.secondaryBackgroundDark : Colors.white);
    final secondaryText = isDark
        ? TodoColors.secondaryTextDark
        : TodoColors.secondaryTextLight;

    final listAccent = originList == null
        ? (isDark ? TodoColors.attentionDark : TodoColors.attentionLight)
        : TodoColors.listAccentFor(originList, brightness: theme.brightness);
    final originListTitle =
        widget.listTitle ??
        (originList == null
            ? l10n.tasks
            : (originList.smartType == SmartListType.tasks
                  ? l10n.tasks
                  : originList.title));

    final detailContent = _DetailHeroContainer(
      taskId: widget.taskId,
      enabled: widget.onClose == null,
      cardColor: cardBg,
      bodyColor: bodyBg,
      child: Scaffold(
        backgroundColor: bodyBg,
        body: Column(
          children: [
            ColoredBox(
              color: primaryBg,
              child: SafeArea(
                bottom: false,
                child: DetailsHeaderView(
                  task: task,
                  originListTitle: originListTitle,
                  backgroundColor: primaryBg,
                  accentColor: listAccent,
                  onToggleCompleted: () {
                    if (!task.isCompleted) {
                      ref.read(completionSoundServiceProvider).playIfEnabled();
                    }
                    ref
                        .read(todoProvider.notifier)
                        .toggleTaskCompleted(task.id);
                  },
                  onToggleImportant: () => ref
                      .read(todoProvider.notifier)
                      .toggleTaskImportant(task.id),
                  onTitleSubmitted: (val) => ref
                      .read(todoProvider.notifier)
                      .updateTaskTitle(task.id, val),
                  onClose: widget.onClose,
                ),
              ),
            ),
            Expanded(
              child: SafeArea(
                top: false,
                child: Column(
                  children: [
                    Expanded(
                      child: ListView(
                        padding: EdgeInsets.zero,
                        children: [
                          StepsSection(
                            task: task,
                            backgroundColor: primaryBg,
                            accentColor: listAccent,
                            onToggleStepCompleted: (stepId) => ref
                                .read(todoProvider.notifier)
                                .toggleStepCompleted(task.id, stepId),
                            onRenameStep: (stepId, val) => ref
                                .read(todoProvider.notifier)
                                .renameStep(task.id, stepId, val),
                            onPromoteStepToTask: (stepId) => ref
                                .read(todoProvider.notifier)
                                .promoteStepToTask(task.id, stepId),
                            onDeleteStep: (stepId) =>
                                _confirmDeleteStep(task, stepId),
                            onAddStep: (val) => ref
                                .read(todoProvider.notifier)
                                .addStep(task.id, val),
                            onReorderSteps: (oldIndex, newIndex) => ref
                                .read(todoProvider.notifier)
                                .reorderSteps(task.id, oldIndex, newIndex),
                          ),
                          Container(
                            height: 3,
                            decoration: TodoColors.horizontalShadowDecoration,
                          ),
                          Padding(
                            padding: const EdgeInsets.all(8),
                            child: Column(
                              children: [
                                MyDayCardView(
                                  task: task,
                                  cardColor: cardBg,
                                  accentColor: listAccent,
                                  onToggleMyDay: () => ref
                                      .read(todoProvider.notifier)
                                      .toggleTaskMyDay(task.id),
                                ),
                                TaskSchedulingCardView(
                                  task: task,
                                  cardColor: cardBg,
                                  accentColor: listAccent,
                                  recurrenceLabel: formatRecurrenceLabel(
                                    l10n,
                                    task.recurrence,
                                    task.rawRecurrence,
                                  ),
                                  onPickReminder: () => _pickReminder(
                                    task,
                                    viewSettings.startOfWeek,
                                  ),
                                  onClearReminder: () => ref
                                      .read(todoProvider.notifier)
                                      .setTaskReminder(task.id, null),
                                  onPickDueDate: () => _pickDueDate(
                                    task,
                                    viewSettings.startOfWeek,
                                  ),
                                  onClearDueDate: () => ref
                                      .read(todoProvider.notifier)
                                      .setTaskDueDate(task.id, null),
                                  onPickRecurrence: () => _pickRecurrence(task),
                                  onClearRecurrence: () => ref
                                      .read(todoProvider.notifier)
                                      .setTaskRecurrence(
                                        task.id,
                                        RecurrenceType.none,
                                      ),
                                ),
                                AttachmentsCardView(
                                  task: task,
                                  cardColor: cardBg,
                                  accentColor: listAccent,
                                  onAddAttachment: () => _addAttachment(task),
                                  onTapAttachment: (att) =>
                                      _tapAttachment(task, att),
                                  onDeleteAttachment: (att) =>
                                      _confirmDeleteAttachment(task, att),
                                ),
                                NoteCardView(
                                  task: task,
                                  cardColor: cardBg,
                                  onNoteChanged: (val) => ref
                                      .read(todoProvider.notifier)
                                      .updateTaskNote(task.id, val),
                                  onRichNoteChanged:
                                      (plainText, html, contentType) => ref
                                          .read(todoProvider.notifier)
                                          .updateTaskNote(
                                            task.id,
                                            plainText,
                                            noteHtml: html,
                                            noteContentType: contentType,
                                          ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    _DetailFooterBar(
                      backgroundColor: primaryBg,
                      textColor: secondaryText,
                      createdAt: task.createdAt,
                      deleteTooltip: l10n.delete,
                      onDelete: () => _confirmDelete(task),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (widget.onClose != null) {
      return detailContent;
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: TodoTheme.systemUiOverlayStyleFor(primaryBg),
      child: detailContent,
    );
  }
}

class _DetailHeroContainer extends StatelessWidget {
  const _DetailHeroContainer({
    required this.taskId,
    required this.enabled,
    required this.cardColor,
    required this.bodyColor,
    required this.child,
  });

  final String taskId;
  final bool enabled;
  final Color cardColor;
  final Color bodyColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return HeroMode(
      enabled: enabled,
      child: Hero(
        tag: 'task_card_$taskId',
        flightShuttleBuilder:
            (
              flightContext,
              animation,
              flightDirection,
              fromHeroContext,
              toHeroContext,
            ) {
              final curved = CurvedAnimation(
                parent: animation,
                curve: Curves.easeOutCubic,
              );
              return AnimatedBuilder(
                animation: curved,
                builder: (context, _) {
                  final radius = 4.0 * (1.0 - curved.value);
                  return Material(
                    color: Color.lerp(cardColor, bodyColor, curved.value),
                    borderRadius: BorderRadius.circular(radius),
                    elevation: 1.0 * (1.0 - curved.value),
                  );
                },
              );
            },
        child: child,
      ),
    );
  }
}

class _DetailFooterBar extends StatelessWidget {
  const _DetailFooterBar({
    required this.backgroundColor,
    required this.textColor,
    required this.createdAt,
    required this.deleteTooltip,
    required this.onDelete,
  });

  final Color backgroundColor;
  final Color textColor;
  final DateTime createdAt;
  final String deleteTooltip;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: backgroundColor,
      elevation: 3,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Divider(height: 1),
          SizedBox(
            height: 48,
            child: Row(
              children: [
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    formatCreatedDateLabel(context, createdAt),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: textColor,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: onDelete,
                  icon: Icon(Icons.delete_outline, color: textColor),
                  tooltip: deleteTooltip,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
