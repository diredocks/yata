part of 'todo_provider.dart';

extension TodoNotifierBatchX on TodoNotifier {
  void _mapSelectedTasks(
    Set<String> taskIds,
    TaskItem Function(TaskItem task) transform,
  ) {
    final updated = [
      for (final task in _state.tasks)
        if (taskIds.contains(task.id)) transform(task) else task,
    ];
    mutateEntities(tasks: updated, touchedTaskIds: taskIds);
  }

  void batchSetMyDay(Set<String> taskIds, bool value) {
    final now = DateTime.now();
    final settings = _settingsState;
    final committedOrder = value
        ? computeNewOrderDateTime(
            existingOrders: _state.tasks
                .where((t) => t.isInMyDay)
                .map((t) => t.committedOrder),
            addToTop: settings.addNewTasksOnTop,
            fallbackNow: now,
          )
        : null;
    _mapSelectedTasks(taskIds, (task) {
      return syncMyDayFlag(
        task.copyWith(
          myDayDate: value ? now : null,
          committedOrder: committedOrder,
          postponedDay: value
              ? null
              : (!value &&
                        task.dueDate != null &&
                        isSameCalendarDay(task.dueDate!, now)
                    ? now
                    : task.postponedDay),
        ),
        now: now,
        showDueTodayInMyDay: settings.showDueTodayInMyDay,
      );
    });
  }

  void batchAddToMyDay(Set<String> taskIds) {
    batchSetMyDay(taskIds, true);
  }

  void batchMarkImportant(Set<String> taskIds) {
    final moveStarredTasksToTop = _settingsState.moveStarredTasksToTop;
    final movedToTop = <TaskItem>[];
    final rest = <TaskItem>[];
    final maxOrderByList = <String, DateTime>{};
    DateTime? maxCommittedOrder;

    for (final t in _state.tasks) {
      if (t.orderDateTime != null) {
        final prev = maxOrderByList[t.listId];
        if (prev == null || t.orderDateTime!.isAfter(prev)) {
          maxOrderByList[t.listId] = t.orderDateTime!;
        }
      }
      if (t.isInMyDay && t.committedOrder != null) {
        if (maxCommittedOrder == null ||
            t.committedOrder!.isAfter(maxCommittedOrder)) {
          maxCommittedOrder = t.committedOrder!;
        }
      }
    }

    var bumpIndex = 0;
    for (final task in _state.tasks) {
      if (!taskIds.contains(task.id)) {
        rest.add(task);
        continue;
      }
      var next = task.copyWith(isImportant: true);
      if (moveStarredTasksToTop && !task.isImportant) {
        bumpIndex += 1;
        final existingListMax = maxOrderByList[task.listId];
        final bumpedOrder = computeNewOrderDateTime(
          existingOrders: [existingListMax],
          addToTop: true,
        ).add(Duration(milliseconds: 1000 * (taskIds.length - bumpIndex + 1)));
        maxOrderByList[task.listId] = bumpedOrder;

        var bumpedCommitted = next.committedOrder;
        if (task.isInMyDay) {
          bumpedCommitted =
              computeNewOrderDateTime(
                existingOrders: [maxCommittedOrder],
                addToTop: true,
              ).add(
                Duration(milliseconds: 1000 * (taskIds.length - bumpIndex + 1)),
              );
          maxCommittedOrder = bumpedCommitted;
        }

        next = next.copyWith(
          orderDateTime: bumpedOrder,
          committedOrder: bumpedCommitted,
        );
        movedToTop.add(next);
      } else {
        rest.add(next);
      }
    }
    mutateEntities(tasks: [...movedToTop, ...rest], touchedTaskIds: taskIds);
  }

  void batchCopyToList(Set<String> taskIds, String targetListId) {
    final now = DateTime.now();
    final addNewTasksOnTop = _settingsState.addNewTasksOnTop;
    final baseOrder = computeNewOrderDateTime(
      existingOrders: _state.tasks
          .where((t) => t.listId == targetListId)
          .map((t) => t.orderDateTime),
      addToTop: addNewTasksOnTop,
      fallbackNow: now,
    );
    var copyIndex = 0;
    final copies = <TaskItem>[
      for (final task in _state.tasks)
        if (taskIds.contains(task.id))
          () {
            final stepOffset = Duration(seconds: copyIndex++);
            final order = addNewTasksOnTop
                ? baseOrder.add(stepOffset)
                : baseOrder.subtract(stepOffset);
            return task.copyWith(
              id: nextId('task'),
              listId: targetListId,
              createdAt: now.toUtc(),
              remoteId: null,
              remoteParentFolderId: null,
              changeKey: null,
              orderDateTime: order,
              committedOrder: null,
              steps: [
                for (final step in task.steps)
                  TaskStep(
                    id: nextId('step'),
                    title: step.title,
                    isCompleted: step.isCompleted,
                    orderDateTime: step.orderDateTime,
                  ),
              ],
            );
          }(),
    ];
    if (copies.isEmpty) return;
    final updated = addNewTasksOnTop
        ? [...copies, ..._state.tasks]
        : [..._state.tasks, ...copies];
    mutateEntities(
      tasks: updated,
      touchedTaskIds: {for (final c in copies) c.id},
    );
  }

  void batchSetDueDate(Set<String> taskIds, DateTime? dueDate) {
    final now = DateTime.now();
    final showDueTodayInMyDay = _settingsState.showDueTodayInMyDay;
    _mapSelectedTasks(
      taskIds,
      (task) => applyDueDate(
        task,
        dueDate,
        now: now,
        showDueTodayInMyDay: showDueTodayInMyDay,
      ),
    );
  }

  void batchMoveToList(Set<String> taskIds, String targetListId) {
    _mapSelectedTasks(taskIds, (task) => task.copyWith(listId: targetListId));
  }

  void batchDeleteTasks(Set<String> taskIds) {
    deleteTasks(taskIds);
  }
}
