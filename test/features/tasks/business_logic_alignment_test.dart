import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yata/shared/models/task_item.dart';
import 'package:yata/shared/models/todo_list.dart';
import 'package:yata/features/tasks/state/todo_provider.dart';
import 'package:yata/features/settings/state/todo_settings_provider.dart';
import 'package:yata/features/tasks/data/task_list_query.dart';
import 'package:yata/features/search/state/search_providers.dart';
import 'package:yata/shared/data/preferences.dart';

Future<ProviderContainer> _createContainer() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  return ProviderContainer.test(
    overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
  );
}

void main() {
  test('My Day separates explicit commit from due-today auto-population and postponedDay', () async {
    final container = await _createContainer();

    final todoNotifier = container.read(todoProvider.notifier);
    final settingsNotifier = container.read(todoSettingsProvider.notifier);

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));

    // Create a task in Tasks list due today -> auto-populated into My Day
    todoNotifier.selectList('tasks');
    todoNotifier.addTask(title: 'Due today auto', dueDate: today);
    final autoTask = container.read(todoProvider).tasks.first;
    expect(autoTask.isInMyDay, isTrue);
    expect(autoTask.myDayDate, isNull);

    // Removing from My Day sets postponedDay and keeps it out even if setting is toggled
    todoNotifier.toggleTaskMyDay(autoTask.id);
    var updated = container.read(todoProvider).tasks.first;
    expect(updated.isInMyDay, isFalse);
    expect(updated.postponedDay, isNotNull);

    settingsNotifier.update((s) => s.copyWith(showDueTodayInMyDay: false));
    settingsNotifier.update((s) => s.copyWith(showDueTodayInMyDay: true));
    updated = container.read(todoProvider).tasks.first;
    expect(updated.isInMyDay, isFalse);

    // Explicitly committed task due today stays in My Day when moved to tomorrow
    todoNotifier.addTask(
      title: 'Explicit + due today',
      isInMyDay: true,
      dueDate: today,
    );
    final explicitTask = container
        .read(todoProvider)
        .tasks
        .firstWhere((t) => t.title == 'Explicit + due today');
    expect(explicitTask.myDayDate, isNotNull);

    todoNotifier.setTaskDueDate(explicitTask.id, tomorrow);
    final movedTask = container
        .read(todoProvider)
        .tasks
        .firstWhere((t) => t.id == explicitTask.id);
    expect(movedTask.isInMyDay, isTrue);
  });

  test('Recurrence clamps month-end and leap-day dates', () async {
    final container = await _createContainer();

    final todoNotifier = container.read(todoProvider.notifier);
    todoNotifier.addTask(
      title: 'Month end',
      dueDate: DateTime(2026, 1, 31),
      recurrence: RecurrenceType.monthly,
    );
    final monthlyId = container.read(todoProvider).tasks.first.id;
    todoNotifier.toggleTaskCompleted(monthlyId);

    final nextMonthly = container
        .read(todoProvider)
        .tasks
        .firstWhere((t) => !t.isCompleted && t.title == 'Month end');
    expect(nextMonthly.dueDate, DateTime(2026, 2, 28));

    todoNotifier.addTask(
      title: 'Leap year',
      dueDate: DateTime(2024, 2, 29),
      recurrence: RecurrenceType.yearly,
    );
    final yearlyId = container
        .read(todoProvider)
        .tasks
        .firstWhere((t) => t.title == 'Leap year')
        .id;
    todoNotifier.toggleTaskCompleted(yearlyId);

    final nextYearly = container
        .read(todoProvider)
        .tasks
        .firstWhere((t) => !t.isCompleted && t.title == 'Leap year');
    expect(nextYearly.dueDate, DateTime(2025, 2, 28));
  });

  test(
    'Sort defaults, toggle direction, and physical moveStarredTasksToTop',
    () async {
      final container = await _createContainer();

      final todoNotifier = container.read(todoProvider.notifier);
      todoNotifier.selectList('tasks');

      todoNotifier.addTask(title: 'Alpha');
      todoNotifier.addTask(title: 'Beta');
      final alpha = container
          .read(todoProvider)
          .tasks
          .firstWhere((t) => t.title == 'Alpha');

      // Starring Alpha moves it to top physically when moveStarredTasksToTop is true
      todoNotifier.toggleTaskImportant(alpha.id);
      var todoState = container.read(todoProvider);
      var ordered = tasksForList(todoState.tasks, todoState.selectedList);
      expect(ordered.first.title, 'Alpha');

      // Manual reorder can still move Alpha below Beta
      todoNotifier.reorderActiveTasks(ordered, 0, 1);
      todoState = container.read(todoProvider);
      ordered = tasksForList(todoState.tasks, todoState.selectedList);
      expect(ordered.first.title, 'Beta');

      // Selecting importance defaults to descending (important first), clicking again flips
      todoNotifier.setListSortOption('tasks', TaskSortOption.importance);
      expect(container.read(todoProvider).selectedList.sortAscending, isFalse);
      todoState = container.read(todoProvider);
      ordered = tasksForList(todoState.tasks, todoState.selectedList);
      expect(ordered.first.title, 'Alpha');

      todoNotifier.setListSortOption('tasks', TaskSortOption.importance);
      expect(container.read(todoProvider).selectedList.sortAscending, isTrue);
    },
  );

  test('Smart lists filtering, Completed badge count, groups dedup, duplicate & delete list', () async {
    final container = await _createContainer();

    final todoNotifier = container.read(todoProvider.notifier);

    // Group deduplication
    final g1 = todoNotifier.addGroup('Work');
    final g2 = todoNotifier.addGroup('Work');
    final g3 = todoNotifier.addGroup('Work');
    expect(g1.title, 'Work');
    expect(g2.title, 'Work (1)');
    expect(g3.title, 'Work (2)');

    // Custom list creation, duplicate appends (1)/(2), delete falls back to previous list
    todoNotifier.addList('Shopping', ListThemeColor.blue);
    final shoppingId = container.read(todoProvider).selectedListId;
    todoNotifier.addTask(title: 'Eggs');
    todoNotifier.duplicateList(shoppingId);
    final dupList = container.read(todoProvider).selectedList;
    expect(dupList.id, isNot(shoppingId));
    expect(dupList.title, 'Shopping (1)');

    todoNotifier.duplicateList(shoppingId);
    final dupList2 = container.read(todoProvider).selectedList;
    expect(dupList2.title, 'Shopping (2)');
    todoNotifier.deleteList(dupList2.id);
    expect(container.read(todoProvider).selectedListId, dupList.id);

    todoNotifier.deleteList(dupList.id);
    expect(container.read(todoProvider).selectedListId, shoppingId);

    // All smart list excludes completed tasks; Completed badge count is always 0
    final eggId = container.read(todoProvider).tasks.first.id;
    todoNotifier.toggleTaskCompleted(eggId);
    final state = container.read(todoProvider);
    final allList = state.lists.firstWhere(
      (l) => l.smartType == SmartListType.all,
    );
    final completedList = state.lists.firstWhere(
      (l) => l.smartType == SmartListType.completed,
    );
    expect(tasksForList(state.tasks, allList), isEmpty);
    expect(activeCountForList(state.tasks, completedList), 0);
  });

  test('duplicateList drops completed tasks when they are not kept', () async {
    final container = await _createContainer();

    final todoNotifier = container.read(todoProvider.notifier);

    todoNotifier.addList('Release', ListThemeColor.blue);
    final listId = container.read(todoProvider).selectedListId;

    todoNotifier.addTask(title: 'Active');
    todoNotifier.addTask(title: 'Done');
    todoNotifier.addTask(title: 'Partial');

    TaskItem taskByTitle(String title) => container
        .read(todoProvider)
        .tasks
        .firstWhere((t) => t.title == title && t.listId == listId);

    todoNotifier.setTaskCompleted(taskByTitle('Done').id, completed: true);
    todoNotifier.addStep(taskByTitle('Partial').id, 'Step A');
    todoNotifier.toggleStepCompleted(
      taskByTitle('Partial').id,
      taskByTitle('Partial').steps.first.id,
    );

    // Keeping completed tasks copies them with their completion state.
    todoNotifier.duplicateList(listId, keepCompleted: true);
    var dupState = container.read(todoProvider);
    final keptTasks = tasksForList(dupState.tasks, dupState.selectedList);
    expect(
      keptTasks.map((t) => t.title),
      containsAll(['Active', 'Done', 'Partial']),
    );
    final keptDone = keptTasks.firstWhere((t) => t.title == 'Done');
    expect(keptDone.isCompleted, isTrue);
    expect(keptDone.completedAt, isNotNull);

    // Dropping completed tasks omits them entirely while leaving the other
    // tasks and their step completion state untouched.
    todoNotifier.duplicateList(listId, keepCompleted: false);
    dupState = container.read(todoProvider);
    final droppedTasks = tasksForList(dupState.tasks, dupState.selectedList);
    expect(
      droppedTasks.map((t) => t.title),
      unorderedEquals(['Active', 'Partial']),
    );
    final droppedPartial = droppedTasks.firstWhere((t) => t.title == 'Partial');
    expect(droppedPartial.isCompleted, isFalse);
    expect(droppedPartial.steps.single.isCompleted, isTrue);

    // The source list itself is untouched.
    dupState = container.read(todoProvider);
    final sourceTasks = tasksForList(
      dupState.tasks,
      dupState.lists.firstWhere((l) => l.id == listId),
    );
    expect(
      sourceTasks.map((t) => t.title),
      unorderedEquals(['Active', 'Done', 'Partial']),
    );
  });

  test(
    'Steps promote/empty-rename, noteUpdatedAt guard, batchCopy & Search',
    () async {
      final container = await _createContainer();

      final todoNotifier = container.read(todoProvider.notifier);

      todoNotifier.selectList('tasks');
      todoNotifier.addTask(title: 'Parent task');
      final parent = container.read(todoProvider).tasks.first;

      // Empty rename deletes step
      todoNotifier.addStep(parent.id, 'Step 1');
      final step1Id = container.read(todoProvider).tasks.first.steps.first.id;
      todoNotifier.renameStep(parent.id, step1Id, '   ');
      expect(container.read(todoProvider).tasks.first.steps, isEmpty);

      // Completed step cannot be promoted
      todoNotifier.addStep(parent.id, 'Done step');
      final doneStepId = container
          .read(todoProvider)
          .tasks
          .first
          .steps
          .first
          .id;
      todoNotifier.toggleStepCompleted(parent.id, doneStepId);
      todoNotifier.promoteStepToTask(parent.id, doneStepId);
      expect(container.read(todoProvider).tasks.length, 1);

      // Note update with same text does not change noteUpdatedAt
      todoNotifier.updateTaskNote(parent.id, 'Hello world');
      final firstTime = container.read(todoProvider).tasks.first.noteUpdatedAt;
      todoNotifier.updateTaskNote(parent.id, 'Hello world');
      final secondTime = container.read(todoProvider).tasks.first.noteUpdatedAt;
      expect(secondTime, firstTime);

      // Batch copy preserves completed state
      todoNotifier.toggleTaskCompleted(parent.id);
      todoNotifier.batchCopyToList({parent.id}, 'tasks');
      expect(
        container.read(todoProvider).tasks.where((t) => t.isCompleted).length,
        2,
      );

      // Search matches multi-word tokens across title/note/steps and respects showCompleted
      expect(
        container
            .read(
              searchTasksProvider(query: 'parent task', showCompleted: true),
            )
            .length,
        2,
      );
      expect(
        container.read(
          searchTasksProvider(query: 'parent task', showCompleted: false),
        ),
        isEmpty,
      );
    },
  );
}
