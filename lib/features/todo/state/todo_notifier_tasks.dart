part of 'todo_provider.dart';

extension TodoNotifierTasksX on TodoNotifier {
  void addTaskFromDraft(TaskEntryDraft draft) => addTask(
    title: draft.title,
    targetListId: draft.targetListId,
    dueDate: draft.dueDate,
    reminderAt: draft.reminderAt,
    recurrence: draft.recurrence,
    rawRecurrence: draft.rawRecurrence,
  );

  void addTask({
    required String title,
    String? targetListId,
    bool isInMyDay = false,
    bool isImportant = false,
    DateTime? dueDate,
    DateTime? reminderAt,
    RecurrenceType recurrence = RecurrenceType.none,
    Map<String, dynamic>? rawRecurrence,
  }) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;

    final settings = _settingsState;
    final currentList = _state.selectedList;
    final resolvedListId =
        targetListId ?? (currentList.isSmartList ? 'tasks' : currentList.id);

    final now = DateTime.now();
    final effectiveDueDate =
        dueDate ??
        (currentList.smartType == SmartListType.planned ? now : null);
    final committedToMyDay =
        isInMyDay || currentList.smartType == SmartListType.myDay;
    final orderDateTime = computeNewOrderDateTime(
      existingOrders: _state.tasks
          .where((t) => t.listId == resolvedListId)
          .map((t) => t.orderDateTime),
      addToTop: settings.addNewTasksOnTop,
      fallbackNow: now,
    );
    final committedOrder = committedToMyDay
        ? computeNewOrderDateTime(
            existingOrders: _state.tasks
                .where((t) => t.isInMyDay)
                .map((t) => t.committedOrder),
            addToTop: settings.addNewTasksOnTop,
            fallbackNow: now,
          )
        : null;
    final newTask = syncMyDayFlag(
      TaskItem(
        id: nextId('task'),
        listId: resolvedListId,
        title: trimmed,
        createdAt: now.toUtc(),
        isInMyDay: committedToMyDay,
        myDayDate: committedToMyDay ? now : null,
        orderDateTime: orderDateTime,
        committedOrder: committedOrder,
        isImportant:
            isImportant || currentList.smartType == SmartListType.important,
        dueDate: effectiveDueDate,
        reminderAt: reminderAt?.toUtc(),
        recurrence: recurrence,
        rawRecurrence: normalizeRawRecurrence(rawRecurrence),
      ),
      now: now,
      showDueTodayInMyDay: settings.showDueTodayInMyDay,
    );

    insertTask(newTask, addToTop: settings.addNewTasksOnTop);
  }

  void toggleTaskCompleted(String taskId) {
    final target = _state.tasks.firstWhereOrNull((t) => t.id == taskId);
    if (target == null) return;
    setTaskCompleted(taskId, completed: !target.isCompleted);
  }

  void setTaskCompleted(String taskId, {required bool completed}) {
    final target = _state.tasks.firstWhereOrNull((t) => t.id == taskId);
    if (target == null || target.isCompleted == completed) return;

    final now = DateTime.now();
    final willSpawn =
        completed &&
        target.hasRecurrence &&
        shouldSpawnRecurringLocally(
          target,
          activeAccount: _ref.read(accountProvider).activeAccount,
        );
    if (!willSpawn) {
      mutateTask(
        taskId,
        (task) => task.copyWith(
          isCompleted: completed,
          completedAt: completed ? now.toUtc() : null,
        ),
      );
      return;
    }

    final settings = _settingsState;
    final nextOccurrence = _buildNextRecurringTask(target, now, settings);
    final updated = [
      for (final task in _state.tasks)
        if (task.id == taskId)
          task.copyWith(isCompleted: true, completedAt: now.toUtc())
        else
          task,
    ];
    if (settings.addNewTasksOnTop) {
      updated.insert(0, nextOccurrence);
    } else {
      updated.add(nextOccurrence);
    }
    mutateEntities(tasks: updated, touchedTaskIds: {taskId, nextOccurrence.id});
  }

  void toggleTaskImportant(String taskId) {
    final target = _state.tasks.firstWhereOrNull((t) => t.id == taskId);
    if (target == null) return;

    final nextImportant = !target.isImportant;
    if (!nextImportant || !_settingsState.moveStarredTasksToTop) {
      mutateTask(taskId, (task) => task.copyWith(isImportant: nextImportant));
      return;
    }

    final topOrder = computeNewOrderDateTime(
      existingOrders: _state.tasks
          .where((t) => t.listId == target.listId && t.id != target.id)
          .map((t) => t.orderDateTime),
      addToTop: true,
    );
    final topCommitted = target.isInMyDay
        ? computeNewOrderDateTime(
            existingOrders: _state.tasks
                .where((t) => t.isInMyDay && t.id != target.id)
                .map((t) => t.committedOrder),
            addToTop: true,
          )
        : target.committedOrder;
    final movedToTop = target.copyWith(
      isImportant: true,
      orderDateTime: topOrder,
      committedOrder: topCommitted,
    );
    final updated = [
      movedToTop,
      for (final task in _state.tasks)
        if (task.id != taskId) task,
    ];
    mutateEntities(tasks: updated, touchedTaskIds: {taskId});
  }

  TaskItem _buildNextRecurringTask(
    TaskItem task,
    DateTime now,
    TodoSettingsState settings,
  ) {
    final baseDate = task.dueDate ?? DateTime(now.year, now.month, now.day);
    final nextDue = computeNextDueDate(
      baseDate,
      task.recurrence,
      rawRecurrence: task.rawRecurrence,
    );
    DateTime? nextReminder;
    if (task.reminderAt case final reminderAt?) {
      final localReminder = reminderAt.toLocal();
      nextReminder = DateTime(
        nextDue.year,
        nextDue.month,
        nextDue.day,
        localReminder.hour,
        localReminder.minute,
      ).toUtc();
    }
    return syncMyDayFlag(
      TaskItem(
        id: nextId('task'),
        listId: task.listId,
        title: task.title,
        createdAt: now.toUtc(),
        orderDateTime: computeNewOrderDateTime(
          existingOrders: _state.tasks
              .where((t) => t.listId == task.listId)
              .map((t) => t.orderDateTime),
          addToTop: settings.addNewTasksOnTop,
          fallbackNow: now,
        ),
        isImportant: task.isImportant,
        dueDate: nextDue,
        reminderAt: nextReminder,
        recurrence: task.recurrence,
        rawRecurrence: normalizeRawRecurrence(task.rawRecurrence),
        note: task.note,
        noteHtml: task.noteHtml,
        noteContentType: task.noteContentType,
        steps: [
          for (final step in task.steps)
            TaskStep(
              id: nextId('step'),
              title: step.title,
              orderDateTime: step.orderDateTime,
            ),
        ],
      ),
      now: now,
      showDueTodayInMyDay: settings.showDueTodayInMyDay,
    );
  }

  void setListSortOption(
    String listId,
    TaskSortOption option, {
    bool? ascending,
  }) {
    mutateList(
      listId,
      (list) => list.copyWith(
        sortOption: option,
        sortAscending:
            ascending ??
            (list.sortOption == option && option != TaskSortOption.defaultOrder
                ? !list.sortAscending
                : option.defaultAscending),
      ),
    );
  }

  void toggleListSortDirection(String listId) {
    mutateList(
      listId,
      (list) => list.sortOption == TaskSortOption.defaultOrder
          ? list
          : list.copyWith(sortAscending: !list.sortAscending),
    );
  }

  void updateList(
    String listId, {
    required String title,
    String? emoji,
    bool clearEmoji = false,
    ListThemeColor? themeColor,
    ListThemePhoto? themePhoto,
    bool clearThemePhoto = false,
    String? customBackgroundPath,
    bool clearCustomBackgroundPath = false,
  }) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    mutateList(
      listId,
      (list) => list.isSmartList
          ? list
          : list.copyWith(
              title: trimmed,
              emoji: clearEmoji ? null : (emoji ?? list.emoji),
              themeColor: themeColor ?? list.themeColor,
              themePhoto: clearThemePhoto
                  ? null
                  : (themePhoto ?? list.themePhoto),
              customBackgroundPath: clearCustomBackgroundPath
                  ? null
                  : (customBackgroundPath ?? list.customBackgroundPath),
            ),
    );
  }

  void changeListTheme(
    String listId,
    ListThemeColor themeColor, {
    ListThemePhoto? themePhoto,
    String? customBackgroundPath,
  }) {
    mutateList(
      listId,
      (list) => list.copyWith(
        themeColor: themeColor,
        themePhoto: themePhoto,
        customBackgroundPath: customBackgroundPath,
      ),
    );
  }

  String _deduplicateListTitle(String title) {
    final existing = {
      for (final l in _state.lists)
        if (!l.isSmartList) l.title,
    };
    var candidate = title;
    var index = 1;
    while (existing.contains(candidate)) {
      candidate = '$title ($index)';
      index += 1;
    }
    return candidate;
  }

  void duplicateList(String listId, {bool keepCompleted = true}) {
    final source = _state.lists.firstWhereOrNull((l) => l.id == listId);
    if (source == null || source.isSmartList) return;

    final now = DateTime.now();
    final newListId = nextId('list');
    final siblingOrders = source.groupId != null
        ? _state.lists
              .where((l) => !l.isSmartList && l.groupId == source.groupId)
              .map((l) => l.orderDateTime)
        : [
            ..._state.lists
                .where((l) => !l.isSmartList && l.groupId == null)
                .map((l) => l.orderDateTime),
            ..._state.groups.map((g) => g.orderDateTime),
          ];
    final duplicatedList = TodoList(
      id: newListId,
      title: _deduplicateListTitle(source.title),
      groupId: source.groupId,
      emoji: source.emoji,
      sortAscending: false,
      orderDateTime: computeNewOrderDateTime(
        existingOrders: siblingOrders,
        addToTop: false,
        fallbackNow: now,
      ),
    );
    final tasksToCopy = _state.tasks.where(
      (t) => t.listId == listId && (keepCompleted || !t.isCompleted),
    );
    var copyIndex = 0;
    final baseTaskOrder = now.toUtc();
    final copiedTasks = [
      for (final task in tasksToCopy)
        task.copyWith(
          id: nextId('task'),
          listId: newListId,
          createdAt: now.toUtc(),
          remoteId: null,
          remoteParentFolderId: null,
          changeKey: null,
          orderDateTime: baseTaskOrder.subtract(Duration(seconds: copyIndex++)),
          committedOrder: null,
          steps: [
            for (final step in task.steps)
              step.copyWith(id: nextId('step'), remoteId: null),
          ],
        ),
    ];

    final updatedLists = sortListsPreservingSmartLists([
      ..._state.lists,
      duplicatedList,
    ]);
    final updatedTasks = [...copiedTasks, ..._state.tasks];
    mutateEntities(
      lists: updatedLists,
      tasks: updatedTasks,
      touchedListIds: {newListId},
      touchedTaskIds: {for (final t in copiedTasks) t.id},
      selectedListId: newListId,
      clearSelectedTaskId: true,
    );
    unawaited(_settingsStore.saveSelectedListId(newListId));
    if (_settingsStore.loadLastEnteredListId() != null) {
      setLastEnteredListId(newListId);
    }
  }

  void deleteList(String listId) {
    final targetIndex = _state.lists.indexWhere((l) => l.id == listId);
    if (targetIndex < 0) return;
    final target = _state.lists[targetIndex];
    if (target.isSmartList) return;

    final updatedLists = _state.lists.where((l) => l.id != listId).toList();
    final updatedTasks = _state.tasks.where((t) => t.listId != listId).toList();
    var nextSelected = _state.selectedListId;
    if (_state.selectedListId == listId) {
      nextSelected = targetIndex > 0
          ? _state.lists[targetIndex - 1].id
          : 'my_day';
    }

    mutateEntities(
      lists: updatedLists,
      tasks: updatedTasks,
      deletedListIds: {listId},
      selectedListId: nextSelected,
      clearSelectedTaskId: true,
    );
    unawaited(_settingsStore.saveSelectedListId(nextSelected));
  }

  void reorderActiveTasks(
    List<TaskItem> visibleActiveTasks,
    int oldIndex,
    int newIndex,
  ) {
    if (oldIndex < 0 || oldIndex >= visibleActiveTasks.length) return;
    if (newIndex < 0 ||
        newIndex >= visibleActiveTasks.length ||
        oldIndex == newIndex) {
      return;
    }

    final reorderedVisible = [...visibleActiveTasks];
    final moved = reorderedVisible.removeAt(oldIndex);
    reorderedVisible.insert(newIndex, moved);

    final isMyDayView = _state.selectedList.smartType == SmartListType.myDay;
    final currentOrders = [
      for (final t in reorderedVisible)
        isMyDayView ? t.committedOrder : t.orderDateTime,
    ];
    final newPositions = computeReorderedOrderDateTimes(
      currentOrders,
      newIndex,
    );
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final touchedTaskIds = <String>{};
    for (final entry in newPositions.entries) {
      final current = reorderedVisible[entry.key];
      touchedTaskIds.add(current.id);
      if (isMyDayView) {
        final needsMyDayDate =
            current.myDayDate == null ||
            !isSameCalendarDay(current.myDayDate!, now);
        reorderedVisible[entry.key] = current.copyWith(
          committedOrder: entry.value,
          myDayDate: needsMyDayDate ? today : current.myDayDate,
        );
      } else {
        reorderedVisible[entry.key] = current.copyWith(
          orderDateTime: entry.value,
        );
      }
    }

    final visibleIds = {for (final t in visibleActiveTasks) t.id};
    var visibleCursor = 0;
    final updated = [
      for (final task in _state.tasks)
        if (visibleIds.contains(task.id))
          reorderedVisible[visibleCursor++]
        else
          task,
    ];

    final updatedLists = [
      for (final list in _state.lists)
        if (list.id == _state.selectedListId)
          list.copyWith(sortOption: TaskSortOption.defaultOrder)
        else
          list,
    ];
    mutateEntities(
      lists: updatedLists,
      tasks: updated,
      touchedListIds: {_state.selectedListId},
      touchedTaskIds: touchedTaskIds,
    );
  }
}
