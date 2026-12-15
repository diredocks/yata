part of 'todo_provider.dart';

extension TodoNotifierDetailX on TodoNotifier {
  void toggleTaskMyDay(String taskId) {
    final now = DateTime.now();
    final settings = _settingsState;
    mutateTask(taskId, (task) {
      final adding = !task.isInMyDay;
      final dueToday =
          task.dueDate != null && isSameCalendarDay(task.dueDate!, now);
      final committedOrder = adding
          ? computeNewOrderDateTime(
              existingOrders: _state.tasks
                  .where((t) => t.isInMyDay)
                  .map((t) => t.committedOrder),
              addToTop: settings.addNewTasksOnTop,
              fallbackNow: now,
            )
          : null;
      return syncMyDayFlag(
        task.copyWith(
          myDayDate: adding ? now : null,
          committedOrder: committedOrder,
          postponedDay: adding
              ? null
              : (!adding && dueToday ? now : task.postponedDay),
        ),
        now: now,
        showDueTodayInMyDay: settings.showDueTodayInMyDay,
      );
    });
  }

  void updateTaskTitle(String taskId, String title) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    mutateTask(taskId, (task) => task.copyWith(title: trimmed));
  }

  void updateTaskNote(
    String taskId,
    String note, {
    String? noteHtml,
    String? noteContentType,
  }) {
    final nowUtc = DateTime.now().toUtc();
    final resolvedType =
        noteContentType ?? (noteHtml != null ? 'HTML' : 'Text');
    final resolvedHtml = resolvedType.toLowerCase() == 'html'
        ? (noteHtml ?? '')
        : '';
    mutateTask(taskId, (task) {
      if (task.note == note &&
          task.noteHtml == resolvedHtml &&
          task.noteContentType == resolvedType) {
        return task;
      }
      return task.copyWith(
        note: note,
        noteHtml: resolvedHtml,
        noteContentType: resolvedType,
        noteUpdatedAt: nowUtc,
      );
    });
  }

  void moveTaskToList(String taskId, String targetListId) {
    mutateTask(taskId, (task) => task.copyWith(listId: targetListId));
  }

  void setTaskDueDate(String taskId, DateTime? dueDate) {
    final now = DateTime.now();
    final showDueTodayInMyDay = _settingsState.showDueTodayInMyDay;
    mutateTask(
      taskId,
      (task) => applyDueDate(
        task,
        dueDate,
        now: now,
        showDueTodayInMyDay: showDueTodayInMyDay,
      ),
    );
  }

  void setTaskReminder(String taskId, DateTime? reminderAt) {
    mutateTask(
      taskId,
      (task) => task.copyWith(reminderAt: reminderAt?.toUtc()),
    );
  }

  void setTaskRecurrence(
    String taskId,
    RecurrenceType recurrence, {
    Map<String, dynamic>? rawRecurrence,
  }) {
    final now = DateTime.now();
    final showDueTodayInMyDay = _settingsState.showDueTodayInMyDay;
    mutateTask(
      taskId,
      (task) => applyRecurrence(
        task,
        recurrence,
        now: now,
        showDueTodayInMyDay: showDueTodayInMyDay,
        fallbackDueDate: defaultDueDateForRecurrence(
          recurrence,
          reminderAt: task.reminderAt,
        ),
        rawRecurrence: rawRecurrence,
      ),
    );
  }

  void deleteTask(String taskId) {
    deleteTasks({taskId});
  }

  String nextAttachmentId() => nextId('att');

  void addAttachment(String taskId, TaskAttachment attachment) {
    mutateTask(
      taskId,
      (task) => task.copyWith(attachments: [...task.attachments, attachment]),
    );
  }

  void updateAttachment(String taskId, TaskAttachment attachment) {
    mutateTask(
      taskId,
      (task) => task.copyWith(
        attachments: [
          for (final item in task.attachments)
            if (item.id == attachment.id) attachment else item,
        ],
      ),
    );
  }

  void deleteAttachment(String taskId, String attachmentId) {
    mutateTask(
      taskId,
      (task) => task.copyWith(
        attachments: task.attachments
            .where((a) => a.id != attachmentId)
            .toList(),
      ),
    );
  }

  void addStep(String taskId, String title) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    mutateTask(
      taskId,
      (task) => task.copyWith(
        steps: [
          ...task.steps,
          TaskStep(
            id: nextId('step'),
            title: trimmed,
            orderDateTime: computeNewOrderDateTime(
              existingOrders: task.steps.map((s) => s.orderDateTime),
              addToTop: false,
            ),
          ),
        ],
      ),
    );
  }

  void toggleStepCompleted(String taskId, String stepId) {
    mutateTask(
      taskId,
      (task) => task.copyWith(
        steps: [
          for (final step in task.steps)
            if (step.id == stepId)
              step.copyWith(isCompleted: !step.isCompleted)
            else
              step,
        ],
      ),
    );
  }

  void deleteStep(String taskId, String stepId) {
    mutateTask(
      taskId,
      (task) => task.copyWith(
        steps: task.steps.where((s) => s.id != stepId).toList(),
      ),
    );
  }

  void reorderSteps(String taskId, int oldIndex, int newIndex) {
    final task = _state.tasks.firstWhereOrNull((t) => t.id == taskId);
    if (task == null) return;
    final steps = task.steps;
    if (oldIndex < 0 || oldIndex >= steps.length) return;
    if (newIndex < 0 || newIndex >= steps.length || oldIndex == newIndex) {
      return;
    }

    final reordered = [...steps];
    final moved = reordered.removeAt(oldIndex);
    reordered.insert(newIndex, moved);

    final newPositions = computeReorderedOrderDateTimes([
      for (final s in reordered) s.orderDateTime,
    ], newIndex);
    for (final entry in newPositions.entries) {
      reordered[entry.key] = reordered[entry.key].copyWith(
        orderDateTime: entry.value,
      );
    }

    mutateTask(taskId, (t) => t.copyWith(steps: reordered));
  }

  void renameStep(String taskId, String stepId, String newTitle) {
    final trimmed = newTitle.trim();
    if (trimmed.isEmpty) {
      deleteStep(taskId, stepId);
      return;
    }
    mutateTask(
      taskId,
      (task) => task.copyWith(
        steps: [
          for (final step in task.steps)
            if (step.id == stepId) step.copyWith(title: trimmed) else step,
        ],
      ),
    );
  }

  void promoteStepToTask(String taskId, String stepId) {
    final addNewTasksOnTop = _settingsState.addNewTasksOnTop;
    TaskItem? promoted;
    final updated = <TaskItem>[];
    for (final task in _state.tasks) {
      if (task.id != taskId) {
        updated.add(task);
        continue;
      }
      final step = task.steps.firstWhereOrNull((s) => s.id == stepId);
      if (step == null || step.isCompleted) {
        updated.add(task);
        continue;
      }
      final nowUtc = DateTime.now().toUtc();
      promoted = TaskItem(
        id: nextId('task'),
        listId: task.listId,
        title: step.title,
        createdAt: nowUtc,
        orderDateTime: computeNewOrderDateTime(
          existingOrders: _state.tasks
              .where((t) => t.listId == task.listId)
              .map((t) => t.orderDateTime),
          addToTop: addNewTasksOnTop,
          fallbackNow: nowUtc,
        ),
        isCompleted: false,
      );
      updated.add(
        task.copyWith(steps: task.steps.where((s) => s.id != stepId).toList()),
      );
    }
    if (promoted == null) return;
    if (addNewTasksOnTop) {
      updated.insert(0, promoted);
    } else {
      updated.add(promoted);
    }
    mutateEntities(tasks: updated, touchedTaskIds: {taskId, promoted.id});
  }
}
