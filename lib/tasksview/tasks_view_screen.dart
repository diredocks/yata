import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/account/account_provider.dart';
import '../data/state/selected_task_provider.dart';
import '../data/state/todo_derived_providers.dart';
import '../data/state/todo_provider.dart';
import '../data/state/todo_settings_provider.dart';
import '../ui/widgets/task_pickers.dart';
import '../l10n/app_localizations.dart';
import '../models/task_item.dart';
import '../models/todo_list.dart';
import '../sync/sync_provider.dart';
import '../ui/widgets/theme_picker_sheet.dart';
import '../theme/todo_theme.dart';
import '../ui/widgets/delayed_task_completion.dart';
import '../ui/completion_sound_service.dart';
import 'list_actions_service.dart';
import 'list_export_formatter.dart';
import 'my_day_suggestions_sheet.dart';
import '../ui/widgets/list_editor_dialog.dart';
import 'richentry/task_entry_sheet.dart';
import 'tasks_view_bars.dart';
import 'tasks_view_dialogs.dart';
import '../ui/task_grouping.dart';
import 'tasks_view_scroll_body.dart';
import 'tasks_view_slivers.dart';
import 'tasks_view_widgets.dart';

class TasksViewScreen extends ConsumerStatefulWidget {
  const TasksViewScreen({
    super.key,
    required this.onOpenTask,
    this.onBackPressed,
  });

  final void Function(TaskItem task) onOpenTask;
  final VoidCallback? onBackPressed;

  @override
  ConsumerState<TasksViewScreen> createState() => _TasksViewScreenState();
}

class _TasksViewScreenState extends ConsumerState<TasksViewScreen> {
  TasksViewMode _mode = TasksViewMode.browsing;
  double _scrollOffset = 0.0;
  bool _isSnappingHeader = false;
  final ScrollController _scrollController = ScrollController();
  final GlobalKey<NestedScrollViewState> _nestedScrollKey =
      GlobalKey<NestedScrollViewState>();
  final ValueNotifier<Set<String>> _selectionNotifier = ValueNotifier(const {});
  Set<String> get _multiSelectedIds => _selectionNotifier.value;
  String? _draggingTaskId;
  int? _dragStartIndex;
  double? _dragPointerStartY;
  double? _dragPointerY;
  double _dragVisibleTop = 0.0;
  Timer? _dragAutoScrollTimer;
  final Set<String> _collapsedPlannedBuckets = {};
  final Set<String> _swipedDeleteIds = {};
  final Set<String> _collapsedCompletedListBuckets = {};
  late final DelayedTaskCompletionController _completionController;
  final _scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

  @override
  void initState() {
    super.initState();
    _completionController = DelayedTaskCompletionController(
      onCommit: (taskId, {required completed}) => ref
          .read(todoProvider.notifier)
          .setTaskCompleted(taskId, completed: completed),
    );
  }

  @override
  void dispose() {
    _stopDragAutoScroll();
    _scrollController.dispose();
    _selectionNotifier.dispose();
    _completionController.dispose();
    super.dispose();
  }

  void _stopDragAutoScroll() {
    _dragAutoScrollTimer?.cancel();
    _dragAutoScrollTimer = null;
    _dragPointerY = null;
  }

  void _updateDragAutoScroll(double pointerY, double visibleTop) {
    _dragPointerY = pointerY;
    _dragVisibleTop = visibleTop;
    const edgeThreshold = 64.0;
    if (_draggingTaskId == null || pointerY >= visibleTop + edgeThreshold) {
      _dragAutoScrollTimer?.cancel();
      _dragAutoScrollTimer = null;
      return;
    }
    _dragAutoScrollTimer ??= Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _performDragAutoScrollStep(edgeThreshold),
    );
  }

  void _performDragAutoScrollStep(double edgeThreshold) {
    final y = _dragPointerY;
    if (!mounted || _draggingTaskId == null || y == null) {
      _stopDragAutoScroll();
      return;
    }
    final proximity = ((_dragVisibleTop + edgeThreshold - y) / edgeThreshold)
        .clamp(0.0, 1.0);
    if (proximity <= 0.0) return;
    final step = 4.0 + 10.0 * proximity;
    final inner = _nestedScrollKey.currentState?.innerController;
    if (inner != null && inner.hasClients && inner.offset > 0) {
      inner.jumpTo(
        (inner.offset - step).clamp(0.0, inner.position.maxScrollExtent),
      );
    } else if (_scrollController.hasClients && _scrollController.offset > 0) {
      _scrollController.jumpTo(
        (_scrollController.offset - step).clamp(
          0.0,
          _scrollController.position.maxScrollExtent,
        ),
      );
    }
  }

  void _snapHeaderIfNeeded(double collapseDelta) {
    if (_isSnappingHeader ||
        collapseDelta <= 0 ||
        !_scrollController.hasClients) {
      return;
    }
    final offset = _scrollController.offset;
    if (offset <= 0.5 || offset >= collapseDelta - 0.5) return;
    final maxScroll = _scrollController.position.maxScrollExtent;
    final target = (offset >= collapseDelta / 2 ? collapseDelta : 0.0).clamp(
      0.0,
      maxScroll,
    );
    if ((target - offset).abs() <= 0.5) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients || _isSnappingHeader) {
        return;
      }
      _isSnappingHeader = true;
      _scrollController
          .animateTo(
            target,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() => _isSnappingHeader = false);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _scrollToTop() {
    final inner = _nestedScrollKey.currentState?.innerController;
    if (inner != null && inner.hasClients && inner.offset > 0) {
      inner.animateTo(
        0,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    }
    if (!_scrollController.hasClients || _scrollController.offset <= 0) {
      return;
    }
    _isSnappingHeader = true;
    _scrollController
        .animateTo(
          0,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() => _isSnappingHeader = false);
  }

  void _enterReordering() {
    _selectionNotifier.value = const {};
    setState(() => _mode = TasksViewMode.reordering);
  }

  void _exitReordering() {
    setState(() => _mode = TasksViewMode.browsing);
  }

  void _toggleSelection(String taskId) {
    final next = Set<String>.from(_multiSelectedIds);
    if (!next.remove(taskId)) {
      next.add(taskId);
    }
    _selectionNotifier.value = Set<String>.unmodifiable(next);
    setState(() {
      _mode = next.isEmpty
          ? TasksViewMode.browsing
          : TasksViewMode.multiSelecting;
    });
  }

  void _clearSelection() {
    _selectionNotifier.value = const {};
    setState(() => _mode = TasksViewMode.browsing);
  }

  void _selectAll(List<TaskItem> tasks) {
    final next = Set<String>.from(_multiSelectedIds)
      ..addAll(tasks.map((t) => t.id));
    _selectionNotifier.value = Set<String>.unmodifiable(next);
    setState(() {
      _mode = next.isEmpty
          ? TasksViewMode.browsing
          : TasksViewMode.multiSelecting;
    });
  }

  void _toggleBucket(Set<String> collapsed, String key) {
    setState(() {
      if (!collapsed.remove(key)) {
        collapsed.add(key);
      }
    });
  }

  void _openAddTaskSheet({
    required List<TodoList> lists,
    required TodoList currentList,
    required WeekStart startOfWeek,
  }) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => TaskEntrySheet(
        lists: lists,
        currentList: currentList,
        startOfWeek: startOfWeek,
        onSubmit:
            ({
              required String title,
              String? targetListId,
              DateTime? dueDate,
              DateTime? reminderAt,
              RecurrenceType recurrence = RecurrenceType.none,
              Map<String, dynamic>? rawRecurrence,
            }) {
              ref
                  .read(todoProvider.notifier)
                  .addTask(
                    title: title,
                    targetListId: targetListId,
                    dueDate: dueDate,
                    reminderAt: reminderAt,
                    recurrence: recurrence,
                    rawRecurrence: rawRecurrence,
                  );
            },
      ),
    );
  }

  Future<void> _confirmDeleteList(TodoList list) async {
    final l10n = AppLocalizations.of(context);
    final confirmRequired = ref
        .read(todoSettingsProvider)
        .confirmBeforeDeleting;
    if (confirmRequired) {
      final confirmed = await showTasksConfirmDialog(
        context: context,
        title: l10n.deleteList,
        content: l10n.deleteListConfirm(list.title),
        confirmLabel: l10n.delete,
        cancelLabel: l10n.cancel,
      );
      if (!confirmed || !mounted) return;
    }
    ref.read(todoProvider.notifier).deleteList(list.id);
    widget.onBackPressed?.call();
  }

  Future<void> _batchPickDueDate(WeekStart startOfWeek) async {
    final result = await showDueDatePickerSheet(
      context,
      startOfWeek: startOfWeek,
      includeRemoveOption: true,
    );
    if (result == null || !mounted) return;
    final todoNotifier = ref.read(todoProvider.notifier);
    if (result.cleared) {
      todoNotifier.batchSetDueDate(_multiSelectedIds, null);
      _clearSelection();
      return;
    }
    if (result.date != null) {
      todoNotifier.batchSetDueDate(_multiSelectedIds, result.date);
      _clearSelection();
    }
  }

  Future<void> _batchCopyToList() async {
    final l10n = AppLocalizations.of(context);
    final lists = ref.read(todoProvider).lists;
    final picked = await pickTargetListSheet(
      context: context,
      lists: lists,
      sheetTitle: l10n.copyTasks,
    );
    if (picked == null || !mounted) return;
    ref.read(todoProvider.notifier).batchCopyToList(_multiSelectedIds, picked);
    _clearSelection();
  }

  Future<void> _batchMoveToList() async {
    final l10n = AppLocalizations.of(context);
    final lists = ref.read(todoProvider).lists;
    final picked = await pickTargetListSheet(
      context: context,
      lists: lists,
      sheetTitle: l10n.moveToList,
    );
    if (picked == null || !mounted) return;
    ref.read(todoProvider.notifier).batchMoveToList(_multiSelectedIds, picked);
    _clearSelection();
  }

  Future<void> _duplicateListWithPrompt(TodoList currentList) async {
    final l10n = AppLocalizations.of(context);
    final hasCompleted = ref
        .read(todoProvider)
        .tasks
        .any((t) => t.listId == currentList.id && t.isCompleted);

    var keepCompleted = false;
    if (hasCompleted) {
      final choice = await promptKeepCompletedOnDuplicate(context);
      if (choice == null || !mounted) return;
      keepCompleted = choice;
    }

    ref
        .read(todoProvider.notifier)
        .duplicateList(currentList.id, keepCompleted: keepCompleted);
    if (!mounted) return;
    _scaffoldMessengerKey.currentState?.showSnackBar(
      SnackBar(content: Text(l10n.duplicateListSuccess)),
    );
  }

  Future<void> _batchDelete() async {
    final l10n = AppLocalizations.of(context);
    final confirmRequired = ref
        .read(todoSettingsProvider)
        .confirmBeforeDeleting;
    if (confirmRequired) {
      final confirmed = await showTasksConfirmDialog(
        context: context,
        title: l10n.deleteTaskTitle,
        content: l10n.deleteSelectedConfirm(_multiSelectedIds.length),
        confirmLabel: l10n.delete,
        cancelLabel: l10n.cancel,
      );
      if (!confirmed || !mounted) return;
    }
    ref.read(todoProvider.notifier).batchDeleteTasks(_multiSelectedIds);
    _clearSelection();
  }

  Future<void> _handleMenuAction(
    ListMenuAction action,
    TodoList currentList,
  ) async {
    final l10n = AppLocalizations.of(context);
    switch (action) {
      case ListMenuAction.rename:
        final result = await showListEditorDialog(
          context: context,
          dialogTitle: l10n.renameList,
          confirmLabel: l10n.save,
          initialTitle: currentList.title,
          initialEmoji: currentList.emoji,
          initialColor: currentList.themeColor,
          initialPhoto: currentList.themePhoto,
          initialCustomBackgroundPath: currentList.customBackgroundPath,
        );
        if (result == null || !mounted) return;
        ref
            .read(todoProvider.notifier)
            .updateList(
              currentList.id,
              title: result.title,
              emoji: result.emoji,
              clearEmoji: result.emoji == null,
              themeColor: result.themeColor,
              themePhoto: result.themePhoto,
              clearThemePhoto: result.themePhoto == null,
              customBackgroundPath: result.customBackgroundPath,
              clearCustomBackgroundPath: result.customBackgroundPath == null,
            );
      case ListMenuAction.sort:
        await showTasksSortSheet(
          context: context,
          currentList: currentList,
          onSelectSortOption: (option) => ref
              .read(todoProvider.notifier)
              .setListSortOption(currentList.id, option),
        );
      case ListMenuAction.groupBy:
        await showPlannedGroupSheet(
          context: context,
          currentOption: ref.read(todoSettingsProvider).plannedGroupOption,
          onSelectGroupOption: (option) => ref
              .read(todoSettingsProvider.notifier)
              .update((s) => s.copyWith(plannedGroupOption: option)),
        );
      case ListMenuAction.reorder:
        if (currentList.sortOption != TaskSortOption.defaultOrder) {
          ref
              .read(todoProvider.notifier)
              .setListSortOption(currentList.id, TaskSortOption.defaultOrder);
        }
        _enterReordering();
      case ListMenuAction.addShortcut:
        await _pinOrUpdateListShortcut(currentList);
      case ListMenuAction.changeTheme:
        await showThemePickerBottomSheet(
          context: context,
          currentColor: currentList.themeColor,
          currentPhoto: currentList.themePhoto,
          currentCustomBackgroundPath: currentList.customBackgroundPath,
          onSelectTheme: (color, photo, customBackgroundPath) => ref
              .read(todoProvider.notifier)
              .changeListTheme(
                currentList.id,
                color,
                themePhoto: photo,
                customBackgroundPath: customBackgroundPath,
              ),
        );
      case ListMenuAction.sendCopy:
        await _shareListCopy(currentList);
      case ListMenuAction.duplicate:
        await _duplicateListWithPrompt(currentList);
      case ListMenuAction.printList:
        await _printList(currentList);
      case ListMenuAction.delete:
        await _confirmDeleteList(currentList);
    }
  }

  Future<void> _pinOrUpdateListShortcut(TodoList currentList) async {
    final l10n = AppLocalizations.of(context);
    final accountId = ref.read(accountProvider).activeAccount?.id;
    final shortcutId = shortcutIdForList(accountId, currentList.id);
    final label = localizedListTitle(l10n, currentList);
    final colorArgb = TodoColors.listAccentFor(
      currentList,
      brightness: Brightness.light,
    ).toARGB32();
    final result = await ref
        .read(listActionsServiceProvider)
        .pinOrUpdateShortcut(
          shortcutId: shortcutId,
          listId: currentList.id,
          label: label,
          colorArgb: colorArgb,
          smartType: currentList.smartType?.name,
          emoji: currentList.emoji,
        );
    if (!mounted || result == null) return;
    ref.invalidate(shortcutPinnedProvider(shortcutId));
    if (result == ShortcutPinResult.updated) {
      _showSnackBar(l10n.shortcutUpdated);
    }
  }

  Future<void> _shareListCopy(TodoList currentList) async {
    final l10n = AppLocalizations.of(context);
    final listTitle = localizedListTitle(l10n, currentList);
    final subject = '${l10n.appTitle} - $listTitle';
    final text = formatListForShare(
      l10n: l10n,
      state: ref.read(todoProvider),
      settings: ref.read(todoSettingsProvider),
      currentList: currentList,
    );
    final shared = await ref
        .read(listActionsServiceProvider)
        .shareText(subject: subject, text: text);
    if (shared || !mounted) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    _showSnackBar(l10n.copiedToClipboard);
  }

  Future<void> _printList(TodoList currentList) async {
    final l10n = AppLocalizations.of(context);
    final html = formatListForPrintHtml(
      l10n: l10n,
      state: ref.read(todoProvider),
      settings: ref.read(todoSettingsProvider),
      currentList: currentList,
    );
    final started = await ref
        .read(listActionsServiceProvider)
        .printHtml(jobName: l10n.appTitle, html: html);
    if (!started && mounted) {
      _showSnackBar(l10n.printError);
    }
  }

  void _showSnackBar(String message) {
    final messenger = _scaffoldMessengerKey.currentState;
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _handleMultiSelectAction(
    MultiSelectAction action,
    List<TaskItem> allTasks,
  ) {
    switch (action) {
      case MultiSelectAction.selectOrClearAll:
        final allSelected =
            allTasks.isNotEmpty &&
            allTasks.every((t) => _multiSelectedIds.contains(t.id));
        if (allSelected) {
          _clearSelection();
        } else {
          _selectAll(allTasks);
        }
      case MultiSelectAction.important:
        ref.read(todoProvider.notifier).batchMarkImportant(_multiSelectedIds);
        _clearSelection();
      case MultiSelectAction.move:
        _batchMoveToList();
      case MultiSelectAction.copy:
        _batchCopyToList();
      case MultiSelectAction.delete:
        _batchDelete();
    }
  }

  void _swipeDeleteTask(TaskItem task) {
    final l10n = AppLocalizations.of(context);
    final todoNotifier = ref.read(todoProvider.notifier);
    final originalIndex = ref
        .read(todoProvider)
        .tasks
        .indexWhere((t) => t.id == task.id);
    _swipedDeleteIds.add(task.id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _swipedDeleteIds.remove(task.id);
    });
    todoNotifier.batchDeleteTasks({task.id});
    final messenger = _scaffoldMessengerKey.currentState;
    messenger?.clearSnackBars();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(l10n.taskDeleted),
        persist: false,
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          label: l10n.undo,
          onPressed: () {
            _swipedDeleteIds.remove(task.id);
            todoNotifier.restoreTask(task, insertAt: originalIndex);
          },
        ),
      ),
    );
  }

  void _toggleTaskCompleted(TaskItem task, TodoList currentList) {
    if (!task.isCompleted && !_completionController.isPending(task.id)) {
      ref.read(completionSoundServiceProvider).playIfEnabled();
    }
    _completionController.toggle(
      task,
      instant: currentList.smartType == SmartListType.completed,
      onStateChanged: () {
        if (mounted) setState(() {});
      },
    );
  }

  void _handleDragReorderStart(int index, String taskId) {
    _draggingTaskId = taskId;
    _dragStartIndex = index;
    _toggleSelection(taskId);
  }

  void _handleDragReorderComplete(
    List<TaskItem> activeTasks,
    int oldIndex,
    int newIndex,
  ) {
    _draggingTaskId = null;
    _dragStartIndex = null;
    _dragPointerStartY = null;
    _stopDragAutoScroll();
    ref
        .read(todoProvider.notifier)
        .reorderActiveTasks(activeTasks, oldIndex, newIndex);
    if (_mode == TasksViewMode.multiSelecting && mounted) {
      _clearSelection();
    }
  }

  void _handleDragReorderEnd(int insertIndex) {
    _stopDragAutoScroll();
    final startIndex = _dragStartIndex;
    final adjustedNew = startIndex != null && insertIndex > startIndex
        ? insertIndex - 1
        : insertIndex;
    final willReorder = startIndex != null && adjustedNew != startIndex;
    if (willReorder) {
      // Keep _draggingTaskId non-null until onReorder fires after the
      // drop animation so AnimatedReorderableTaskSliver stays mounted.
      if (_mode == TasksViewMode.multiSelecting && mounted) {
        _clearSelection();
      }
      return;
    }
    _draggingTaskId = null;
    _dragStartIndex = null;
    _dragPointerStartY = null;
    if (mounted) setState(() {});
  }

  void _handlePointerMove(double pointerY, double visibleTop) {
    if (_draggingTaskId == null) return;
    _updateDragAutoScroll(pointerY, visibleTop);
    if (_mode == TasksViewMode.multiSelecting &&
        _dragPointerStartY != null &&
        (pointerY - _dragPointerStartY!).abs() > 18) {
      _clearSelection();
    }
  }

  PreferredSizeWidget? _buildAppBar({
    required AppLocalizations l10n,
    required TodoList currentList,
    required List<TaskItem> allTasks,
    required WeekStart startOfWeek,
    required bool isDark,
    required SystemUiOverlayStyle overlayStyle,
  }) {
    return switch (_mode) {
      TasksViewMode.browsing => null,
      TasksViewMode.reordering => buildReorderingAppBar(
        l10n: l10n,
        isDark: isDark,
        overlayStyle: overlayStyle,
        onExitReordering: _exitReordering,
      ),
      TasksViewMode.multiSelecting => buildMultiSelectAppBar(
        l10n: l10n,
        currentList: currentList,
        allTasks: allTasks,
        multiSelectedIds: _multiSelectedIds,
        isDark: isDark,
        overlayStyle: overlayStyle,
        onClearSelection: _clearSelection,
        onBatchAddToMyDay: () {
          ref.read(todoProvider.notifier).batchAddToMyDay(_multiSelectedIds);
          _clearSelection();
        },
        onBatchPickDueDate: () => _batchPickDueDate(startOfWeek),
        onSelectAction: (action) => _handleMultiSelectAction(action, allTasks),
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final currentList = ref.watch(selectedListProvider);
    final (:all, :active, :completed) = ref.watch(selectedListTasksProvider);
    final selectedTaskId = ref.watch(selectedTaskIdProvider);
    final lists = ref.watch(todoProvider.select((s) => s.lists));
    final explicitExpanded = ref.watch(
      todoProvider.select((s) => s.completedExpandedByList[currentList.id]),
    );
    final isCompletedExpanded = explicitExpanded ?? currentList.showCompleted;
    final viewSettings = ref.watch(
      todoSettingsProvider.select(
        (s) => (
          plannedDueDateFilter: s.plannedDueDateFilter,
          plannedGroupOption: s.plannedGroupOption,
          startOfWeek: s.startOfWeek,
        ),
      ),
    );
    final accountId = ref.watch(
      accountProvider.select((s) => s.activeAccount?.id),
    );
    final isMicrosoft = ref.watch(
      accountProvider.select((s) => s.activeAccount?.isMicrosoft ?? false),
    );
    final l10n = AppLocalizations.of(context);
    final brightness = Theme.of(context).brightness;
    final isDark = brightness == Brightness.dark;
    final shortcutId = shortcutIdForList(accountId, currentList.id);
    final showShortcut = ref.watch(shortcutSupportedProvider).value ?? false;
    final isShortcutPinned =
        ref.watch(shortcutPinnedProvider(shortcutId)).value ?? false;
    final showPrint = ref.watch(listPrintSupportedProvider).value ?? false;

    final baseTitle = localizedListTitle(l10n, currentList);
    final listTitle =
        (currentList.emoji != null && currentList.emoji!.isNotEmpty)
        ? '${currentList.emoji!} $baseTitle'
        : baseTitle;
    final accentColor = TodoColors.listAccentFor(
      currentList,
      brightness: brightness,
    );
    final backgroundColor = TodoColors.backgroundColorFor(
      currentList.themeColor,
      brightness: brightness,
    );
    final hasPhotoBackground =
        currentList.customBackgroundPath != null ||
        currentList.themePhoto != null;
    final headerFg = hasPhotoBackground
        ? Colors.white
        : TodoColors.headerForegroundFor(
            currentList.themeColor,
            brightness: brightness,
          );

    final subtitle = currentList.smartType == SmartListType.myDay
        ? DateFormat.MMMMEEEEd().format(DateTime.now())
        : null;
    final overlayStyle = switch (_mode) {
      TasksViewMode.browsing =>
        hasPhotoBackground
            ? TodoTheme.systemUiOverlayStyleForBrightness(Brightness.dark)
            : TodoTheme.systemUiOverlayStyleFor(backgroundColor),
      TasksViewMode.reordering ||
      TasksViewMode.multiSelecting => TodoTheme.systemUiOverlayStyleFor(
        isDark
            ? TodoColors.primaryBackgroundDark
            : TodoColors.secondaryTextLight,
      ),
    };

    final showEmptyState =
        active.isEmpty &&
        completed.isEmpty &&
        hasSmartListEmptyState(currentList.smartType);
    final taskSlivers = TasksSliverBuilder(
      l10n: l10n,
      lists: lists,
      currentList: currentList,
      selectedTaskId: selectedTaskId,
      isCompletedExpanded: isCompletedExpanded,
      plannedGroupOption: viewSettings.plannedGroupOption,
      startOfWeek: viewSettings.startOfWeek,
      accentColor: accentColor,
      headerFg: headerFg,
      isDark: isDark,
      mode: _mode,
      multiSelectedIds: _multiSelectedIds,
      selectionNotifier: _selectionNotifier,
      draggingTaskId: _draggingTaskId,
      swipedTaskIds: _swipedDeleteIds,
      collapsedPlannedBuckets: _collapsedPlannedBuckets,
      collapsedCompletedListBuckets: _collapsedCompletedListBuckets,
      completionController: _completionController,
      onToggleBucket: _toggleBucket,
      onToggleCompletedExpanded: (listId, expanded) => ref
          .read(todoProvider.notifier)
          .setCompletedExpanded(listId, expanded),
      onOpenTask: widget.onOpenTask,
      onToggleSelection: _toggleSelection,
      onSwipeMyDay: (task) => ref.read(todoProvider.notifier).batchSetMyDay({
        task.id,
      }, !task.isInMyDay),
      onSwipeDelete: _swipeDeleteTask,
      onToggleCompleted: (task) => _toggleTaskCompleted(task, currentList),
      onToggleImportant: (task) =>
          ref.read(todoProvider.notifier).toggleTaskImportant(task.id),
      onReorderActiveTasks: (visibleTasks, oldIndex, newIndex) => ref
          .read(todoProvider.notifier)
          .reorderActiveTasks(visibleTasks, oldIndex, newIndex),
      onDragReorderStart: _handleDragReorderStart,
      onDragReorderComplete: _handleDragReorderComplete,
      onDragReorderEnd: _handleDragReorderEnd,
    ).build(activeTasks: active, completedTasks: completed);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: PopScope(
        canPop: _mode == TasksViewMode.browsing,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (_mode == TasksViewMode.reordering) {
            _exitReordering();
          } else if (_mode == TasksViewMode.multiSelecting) {
            _clearSelection();
          }
        },
        child: ScaffoldMessenger(
          key: _scaffoldMessengerKey,
          child: Stack(
            fit: StackFit.expand,
            children: [
              TasksViewBackground(
                currentList: currentList,
                backgroundColor: backgroundColor,
              ),
              Scaffold(
                backgroundColor: Colors.transparent,
                appBar: _buildAppBar(
                  l10n: l10n,
                  currentList: currentList,
                  allTasks: all,
                  startOfWeek: viewSettings.startOfWeek,
                  isDark: isDark,
                  overlayStyle: overlayStyle,
                ),
                body: SafeArea(
                  top: false,
                  child: Stack(
                    children: [
                      TasksViewScrollBody(
                        l10n: l10n,
                        plannedDueDateFilter: viewSettings.plannedDueDateFilter,
                        currentList: currentList,
                        listTitle: listTitle,
                        subtitle: subtitle,
                        headerFg: headerFg,
                        backgroundColor: backgroundColor,
                        accentColor: accentColor,
                        activeTasksCount: active.length,
                        showShortcut: showShortcut,
                        isShortcutPinned: isShortcutPinned,
                        showPrint: showPrint,
                        isDark: isDark,
                        isMicrosoft: isMicrosoft,
                        mode: _mode,
                        scrollOffset: _scrollOffset,
                        scrollController: _scrollController,
                        nestedScrollKey: _nestedScrollKey,
                        overlayStyle: overlayStyle,
                        hasBackButton: widget.onBackPressed != null,
                        taskSlivers: taskSlivers,
                        showEmptyState: showEmptyState,
                        onBackPressed: widget.onBackPressed,
                        onScrollToTop: _scrollToTop,
                        onSelectMenuAction: (action) =>
                            _handleMenuAction(action, currentList),
                        onToggleSortDirection: () => ref
                            .read(todoProvider.notifier)
                            .toggleListSortDirection(currentList.id),
                        onClearSort: () => ref
                            .read(todoProvider.notifier)
                            .setListSortOption(
                              currentList.id,
                              TaskSortOption.defaultOrder,
                            ),
                        onOpenPlannedFilter: () => showPlannedFilterSheet(
                          context: context,
                          currentFilter: viewSettings.plannedDueDateFilter,
                          onSelectFilter: (filter) => ref
                              .read(todoSettingsProvider.notifier)
                              .update(
                                (s) => s.copyWith(plannedDueDateFilter: filter),
                              ),
                        ),
                        onScrollOffsetChanged: (offset) =>
                            setState(() => _scrollOffset = offset),
                        onScrollEnd: _snapHeaderIfNeeded,
                        onPointerDown: (y) => _dragPointerStartY = y,
                        onPointerMove: _handlePointerMove,
                        onPointerEnd: _stopDragAutoScroll,
                        onRefresh: () =>
                            ref.read(syncProvider.notifier).refresh(),
                      ),
                      if (currentList.smartType == SmartListType.myDay &&
                          _mode == TasksViewMode.browsing)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 26,
                          child: Center(
                            child: MyDaySuggestionsButton(
                              currentList: currentList,
                              label: l10n.suggestions,
                              onPressed: () => showMyDaySuggestionsSheet(
                                context: context,
                                accentColor: accentColor,
                                onOpenTask: widget.onOpenTask,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                floatingActionButton: TasksViewFab(
                  mode: _mode,
                  currentList: currentList,
                  l10n: l10n,
                  brightness: brightness,
                  onPressed: () => _openAddTaskSheet(
                    lists: lists,
                    currentList: currentList,
                    startOfWeek: viewSettings.startOfWeek,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
