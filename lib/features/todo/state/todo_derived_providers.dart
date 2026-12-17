import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:yata/features/settings/state/todo_settings_provider.dart';
import 'package:yata/features/todo/data/list_ordering.dart';
import 'package:yata/features/todo/data/my_day_suggestions.dart';
import 'package:yata/features/todo/data/task_grouping.dart';
import 'package:yata/features/todo/data/task_list_query.dart';
import 'package:yata/features/todo/state/todo_provider.dart';
import 'package:yata/shared/models/task_item.dart';
import 'package:yata/shared/models/todo_list.dart';

part 'todo_derived_providers.g.dart';

@riverpod
DateTime currentLocalDate(Ref ref) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final delay = DateTime(now.year, now.month, now.day + 1).difference(now);
  final timer = Timer(
    delay < const Duration(seconds: 1) ? const Duration(seconds: 1) : delay,
    ref.invalidateSelf,
  );
  ref.onDispose(timer.cancel);
  return today;
}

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
  final today = ref.watch(currentLocalDateProvider);
  final filterSettings = ref.watch(
    todoSettingsProvider.select(
      (s) => (
        plannedDueDateFilter: s.plannedDueDateFilter,
        startOfWeek: s.startOfWeek,
      ),
    ),
  );
  final all = tasksForList(
    tasks,
    currentList,
    plannedDueDateFilter: filterSettings.plannedDueDateFilter,
    startOfWeek: filterSettings.startOfWeek,
    now: today,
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
  final today = ref.watch(currentLocalDateProvider);
  final settings = ref.watch(todoSettingsProvider);
  final smartLists = entityData.lists
      .where(
        (l) =>
            l.isSmartList &&
            isSmartListVisible(
              entityData.tasks,
              l,
              settings: settings,
              now: today,
            ),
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
      list.id: activeCountForList(
        entityData.tasks,
        list,
        plannedDueDateFilter: settings.plannedDueDateFilter,
        startOfWeek: settings.startOfWeek,
        now: today,
      ),
    for (final list in orderedCustomLists)
      list.id: activeCountForList(
        entityData.tasks,
        list,
        plannedDueDateFilter: settings.plannedDueDateFilter,
        startOfWeek: settings.startOfWeek,
        now: today,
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
  final today = ref.watch(currentLocalDateProvider);
  return computeMyDaySuggestions(tasks, now: today);
}
