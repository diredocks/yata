import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../models/task_item.dart';
import '../../models/todo_list.dart';
import '../../tasksview/my_day_suggestions.dart';
import '../../ui/task_grouping.dart';
import '../ordering/list_ordering.dart';
import 'todo_provider.dart';
import 'todo_settings_provider.dart';

part 'todo_derived_providers.g.dart';

@riverpod
TaskItem? taskById(Ref ref, String taskId) {
  return ref.watch(
    todoProvider.select((s) => s.tasks.firstWhereOrNull((t) => t.id == taskId)),
  );
}

@riverpod
TodoList? listById(Ref ref, String listId) {
  return ref.watch(
    todoProvider.select((s) => s.lists.firstWhereOrNull((l) => l.id == listId)),
  );
}

@riverpod
TodoList selectedList(Ref ref) {
  return ref.watch(todoProvider.select((s) => s.selectedList));
}

@riverpod
({List<TaskItem> all, List<TaskItem> active, List<TaskItem> completed})
selectedListTasks(Ref ref) {
  final currentList = ref.watch(selectedListProvider);
  final tasks = ref.watch(todoProvider.select((s) => s.tasks));
  final lists = ref.watch(todoProvider.select((s) => s.lists));
  final selectedListId = ref.watch(
    todoProvider.select((s) => s.selectedListId),
  );
  final filterSettings = ref.watch(
    todoSettingsProvider.select(
      (s) => (
        plannedDueDateFilter: s.plannedDueDateFilter,
        startOfWeek: s.startOfWeek,
      ),
    ),
  );
  final viewState = TodoState(
    lists: lists,
    groups: const [],
    tasks: tasks,
    selectedListId: selectedListId,
  );
  final all = viewState.tasksForList(
    currentList,
    plannedDueDateFilter: filterSettings.plannedDueDateFilter,
    startOfWeek: filterSettings.startOfWeek,
  );
  final (:active, :completed) = splitTasksForDisplay(all, currentList);
  return (all: all, active: active, completed: completed);
}

@riverpod
({
  List<TodoList> smartLists,
  List<TodoList> orderedCustomLists,
  List<HomeSidebarEntry> orderedEntries,
  Map<String, int> activeCounts,
})
homeSidebarData(Ref ref) {
  final entityData = ref.watch(
    todoProvider.select(
      (s) => (lists: s.lists, groups: s.groups, tasks: s.tasks),
    ),
  );
  final filterSettings = ref.watch(
    todoSettingsProvider.select(
      (s) => (
        showSmartListImportant: s.showSmartListImportant,
        showSmartListPlanned: s.showSmartListPlanned,
        showSmartListAll: s.showSmartListAll,
        showSmartListCompleted: s.showSmartListCompleted,
        autoHideEmptySmartLists: s.autoHideEmptySmartLists,
        plannedDueDateFilter: s.plannedDueDateFilter,
        startOfWeek: s.startOfWeek,
      ),
    ),
  );
  final settingsView = TodoSettingsState(
    showSmartListImportant: filterSettings.showSmartListImportant,
    showSmartListPlanned: filterSettings.showSmartListPlanned,
    showSmartListAll: filterSettings.showSmartListAll,
    showSmartListCompleted: filterSettings.showSmartListCompleted,
    autoHideEmptySmartLists: filterSettings.autoHideEmptySmartLists,
    plannedDueDateFilter: filterSettings.plannedDueDateFilter,
    startOfWeek: filterSettings.startOfWeek,
  );
  final viewState = TodoState(
    lists: entityData.lists,
    groups: entityData.groups,
    tasks: entityData.tasks,
    selectedListId: 'my_day',
  );
  final smartLists = entityData.lists
      .where(
        (l) =>
            l.isSmartList &&
            viewState.isSmartListVisible(l, settings: settingsView),
      )
      .toList();
  final orderedCustomLists = sortCustomListsByOrder(
    entityData.lists.where((l) => !l.isSmartList).toList(),
  );
  final orderedEntries = buildOrderedHomeSidebarEntries(
    groups: entityData.groups,
    lists: entityData.lists,
  );
  final activeCounts = <String, int>{
    for (final list in smartLists)
      list.id: viewState.activeCountForList(
        list,
        plannedDueDateFilter: filterSettings.plannedDueDateFilter,
        startOfWeek: filterSettings.startOfWeek,
      ),
    for (final list in orderedCustomLists)
      list.id: viewState.activeCountForList(
        list,
        plannedDueDateFilter: filterSettings.plannedDueDateFilter,
        startOfWeek: filterSettings.startOfWeek,
      ),
  };
  return (
    smartLists: smartLists,
    orderedCustomLists: orderedCustomLists,
    orderedEntries: orderedEntries,
    activeCounts: activeCounts,
  );
}

@riverpod
List<SuggestionBucket> myDaySuggestions(Ref ref) {
  final tasks = ref.watch(todoProvider.select((s) => s.tasks));
  return computeMyDaySuggestions(tasks);
}
