import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:yata/shared/models/custom_background.dart';
import 'package:yata/shared/models/todo_list.dart';

part 'todo_settings_state.freezed.dart';

@freezed
abstract class TodoSettingsState with _$TodoSettingsState {
  const TodoSettingsState._();

  const factory TodoSettingsState({
    @Default(ThemeMode.system) ThemeMode themeMode,
    @Default(true) bool addNewTasksOnTop,
    @Default(true) bool moveStarredTasksToTop,
    @Default(true) bool playCompletionSound,
    @Default(true) bool confirmBeforeDeleting,
    @Default(true) bool showDueTodayInMyDay,
    @Default(WeekStart.system) WeekStart startOfWeek,
    @Default(true) bool showSmartListImportant,
    @Default(true) bool showSmartListPlanned,
    @Default(false) bool showSmartListAll,
    @Default(false) bool showSmartListCompleted,
    @Default(false) bool autoHideEmptySmartLists,
    @Default(PlannedDueDateFilter.all)
    PlannedDueDateFilter plannedDueDateFilter,
    @Default(PlannedGroupOption.byDueDate)
    PlannedGroupOption plannedGroupOption,
    @Default(true) bool useDynamicColor,
    @Default(true) bool remindersEnabled,
    @Default(false) bool pinReminders,
    @Default(true) bool accurateReminders,
    @Default(false) bool dueTodayNotificationsEnabled,
    @Default(9) int dueTodayNotificationHour,
    @Default(0) int dueTodayNotificationMinute,
    @Default(false) bool routineNotificationEnabled,
    @Default(8) int routineNotificationHour,
    @Default(30) int routineNotificationMinute,
    @Default(<int>[1, 2, 3, 4, 5, 6, 7]) List<int> routineNotificationDays,
    @Default(false) bool quickAddNotificationEnabled,
    @Default(<CustomBackground>[]) List<CustomBackground> customBackgrounds,
  }) = _TodoSettingsState;
}
