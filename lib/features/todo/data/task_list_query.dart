import 'package:yata/shared/models/task_item.dart';
import 'package:yata/shared/models/todo_list.dart';
import 'package:yata/features/todo/data/todo_sorting.dart';
import 'package:yata/shared/models/todo_settings_state.dart';

/// Returns the tasks belonging to [list], filtered and sorted according to the
/// list's configuration and optional Planned filter settings.
List<TaskItem> tasksForList(
  List<TaskItem> tasks,
  TodoList list, {
  PlannedDueDateFilter plannedDueDateFilter = PlannedDueDateFilter.all,
  WeekStart startOfWeek = WeekStart.system,
  DateTime? now,
}) {
  final result = _filterTasksForList(
    tasks,
    list,
    plannedDueDateFilter: plannedDueDateFilter,
    startOfWeek: startOfWeek,
    now: now,
  ).toList();
  _sortTasks(result, list);
  return result;
}

/// Returns the active (incomplete) task badge count for [list].
int activeCountForList(
  List<TaskItem> tasks,
  TodoList list, {
  PlannedDueDateFilter plannedDueDateFilter = PlannedDueDateFilter.all,
  WeekStart startOfWeek = WeekStart.system,
  DateTime? now,
}) {
  if (list.smartType == SmartListType.completed) {
    return 0;
  }
  return _filterTasksForList(
    tasks,
    list,
    plannedDueDateFilter: plannedDueDateFilter,
    startOfWeek: startOfWeek,
    now: now,
  ).where((t) => !t.isCompleted).length;
}

/// Returns whether a smart list (or regular list) should be shown in the
/// sidebar given the current smart-list visibility [settings].
bool isSmartListVisible(
  List<TaskItem> tasks,
  TodoList list, {
  TodoSettingsState settings = const TodoSettingsState(),
  DateTime? now,
}) {
  final visibleByToggle = switch (list.smartType) {
    SmartListType.myDay => true,
    SmartListType.important => settings.showSmartListImportant,
    SmartListType.planned => settings.showSmartListPlanned,
    SmartListType.all => settings.showSmartListAll,
    SmartListType.completed => settings.showSmartListCompleted,
    SmartListType.tasks => true,
    null => true,
  };
  if (!visibleByToggle) return false;

  if (settings.autoHideEmptySmartLists &&
      list.smartType != SmartListType.myDay &&
      list.smartType != SmartListType.tasks) {
    final matching = _filterTasksForList(
      tasks,
      list,
      plannedDueDateFilter: settings.plannedDueDateFilter,
      startOfWeek: settings.startOfWeek,
      now: now,
    );
    var hasAny = false;
    var hasActive = false;
    for (final task in matching) {
      hasAny = true;
      if (!task.isCompleted) {
        hasActive = true;
        break;
      }
    }
    if (!hasAny) return false;
    if (list.smartType == SmartListType.completed) return true;
    if (!hasActive &&
        list.smartType == SmartListType.important &&
        !list.showCompleted) {
      return false;
    }
  }
  return true;
}

Iterable<TaskItem> _filterTasksForList(
  List<TaskItem> tasks,
  TodoList list, {
  required PlannedDueDateFilter plannedDueDateFilter,
  required WeekStart startOfWeek,
  DateTime? now,
}) {
  if (list.smartType == SmartListType.planned) {
    if (plannedDueDateFilter == PlannedDueDateFilter.all) {
      return tasks.where(
        (t) => !t.isCompleted && (t.dueDate != null || t.reminderAt != null),
      );
    }
    final current = (now ?? DateTime.now()).toLocal();
    final today = DateTime(current.year, current.month, current.day);
    final tomorrow = DateTime(today.year, today.month, today.day + 1);
    final firstWeekday = startOfWeek.resolvedWeekday;
    final offsetFromWeekStart = (today.weekday - firstWeekday + 7) % 7;
    final weekStart = DateTime(
      today.year,
      today.month,
      today.day - offsetFromWeekStart,
    );
    final weekEndInclusive = DateTime(
      weekStart.year,
      weekStart.month,
      weekStart.day + 6,
    );
    return tasks.where(
      (t) =>
          !t.isCompleted &&
          (t.dueDate != null || t.reminderAt != null) &&
          _matchesPlannedFilter(
            t,
            plannedDueDateFilter: plannedDueDateFilter,
            today: today,
            tomorrow: tomorrow,
            weekEndInclusive: weekEndInclusive,
          ),
    );
  }

  return switch (list.smartType) {
    SmartListType.myDay => tasks.where((t) => t.isInMyDay),
    SmartListType.important => tasks.where((t) => t.isImportant),
    SmartListType.planned => throw StateError('Handled above'),
    SmartListType.all => tasks.where((t) => !t.isCompleted),
    SmartListType.completed => tasks.where((t) => t.isCompleted),
    SmartListType.tasks => tasks.where((t) => t.listId == 'tasks'),
    null => tasks.where((t) => t.listId == list.id),
  };
}

bool _matchesPlannedFilter(
  TaskItem task, {
  required PlannedDueDateFilter plannedDueDateFilter,
  required DateTime today,
  required DateTime tomorrow,
  required DateTime weekEndInclusive,
}) {
  final target = task.dueDate ?? task.reminderAt?.toLocal();
  if (target == null) return false;
  final targetDay = DateTime(target.year, target.month, target.day);

  return switch (plannedDueDateFilter) {
    PlannedDueDateFilter.all => true,
    PlannedDueDateFilter.overdue => targetDay.isBefore(today),
    PlannedDueDateFilter.today => targetDay == today,
    PlannedDueDateFilter.tomorrow => targetDay == tomorrow,
    PlannedDueDateFilter.thisWeek =>
      !targetDay.isBefore(today) && !targetDay.isAfter(weekEndInclusive),
    PlannedDueDateFilter.later => targetDay.isAfter(weekEndInclusive),
  };
}

int _compareNullableDesc(DateTime? a, DateTime? b) {
  if (a != null && b != null) {
    return b.compareTo(a);
  }
  if (a != null) return -1;
  if (b != null) return 1;
  return 0;
}

void _sortTasks(List<TaskItem> result, TodoList list) {
  final dir = list.sortAscending ? 1 : -1;
  switch (list.sortOption) {
    case TaskSortOption.defaultOrder:
      if (list.smartType == SmartListType.completed) {
        result.sort(compareCompletedTasksDesc);
        return;
      }
      final isMyDay = list.smartType == SmartListType.myDay;
      final hasAnyOrder = isMyDay
          ? result.any(
              (t) => t.committedOrder != null || t.orderDateTime != null,
            )
          : result.any((t) => t.orderDateTime != null);
      if (!hasAnyOrder) return;
      final indexById = {
        for (var i = 0; i < result.length; i++) result[i].id: i,
      };
      result.sort((a, b) {
        if (isMyDay) {
          final cmpCommitted = _compareNullableDesc(
            a.committedOrder,
            b.committedOrder,
          );
          if (cmpCommitted != 0) return cmpCommitted;
        }
        final cmpOrder = _compareNullableDesc(a.orderDateTime, b.orderDateTime);
        if (cmpOrder != 0) return cmpOrder;
        final cmpCreated = a.createdAt.compareTo(b.createdAt);
        if (cmpCreated != 0) return cmpCreated;
        return (indexById[a.id] ?? 0).compareTo(indexById[b.id] ?? 0);
      });
    case TaskSortOption.importance:
      result.sort((a, b) {
        final aVal = a.isImportant ? 1 : 0;
        final bVal = b.isImportant ? 1 : 0;
        return aVal.compareTo(bVal) * dir;
      });
    case TaskSortOption.dueDate:
      result.sort((a, b) {
        if (a.dueDate == null && b.dueDate == null) return 0;
        if (a.dueDate == null) return 1;
        if (b.dueDate == null) return -1;
        return a.dueDate!.compareTo(b.dueDate!) * dir;
      });
    case TaskSortOption.addedToMyDay:
      result.sort((a, b) {
        if (a.isInMyDay != b.isInMyDay) {
          return a.isInMyDay ? -1 : 1;
        }
        final aDate = a.myDayDate ?? a.createdAt;
        final bDate = b.myDayDate ?? b.createdAt;
        return aDate.compareTo(bDate) * dir;
      });
    case TaskSortOption.alphabetical:
      result.sort(
        (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()) * dir,
      );
    case TaskSortOption.creationDate:
      result.sort((a, b) => a.createdAt.compareTo(b.createdAt) * dir);
  }
}
