import 'dart:collection';
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:yata/core/logging/app_logger.dart';
import 'package:yata/shared/models/todo_list.dart';
import 'package:yata/features/sync/data/microsoft/todo_wire_codecs.dart';
import 'package:yata/shared/models/todo_settings_state.dart';
import 'package:yata/shared/data/backgrounds/custom_background_service.dart';

final _log = appLogFor('TodoSettingsSpecs');

typedef PrefsKeyResolver = String Function(String suffix);
typedef PrefsWriter = Future<void> Function(
  SharedPreferences prefs,
  PrefsKeyResolver keyOf,
);
typedef PrefsPersistCallback = Future<void> Function(PrefsWriter writer);

class _RoutineNotificationConfig {
  const _RoutineNotificationConfig({required this.time, required this.days});

  final TimeOfDay time;
  final List<int> days;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is _RoutineNotificationConfig &&
          time == other.time &&
          const ListEquality<int>().equals(days, other.days));

  @override
  int get hashCode => Object.hash(time, const ListEquality<int>().hash(days));
}

List<int> normalizeRoutineDays(Iterable<int> days) =>
    SplayTreeSet<int>.of(days).toList(growable: false);

TodoSettingsState normalizeTodoSettings(
  TodoSettingsState prev,
  TodoSettingsState next,
) {
  if (!identical(prev.routineNotificationDays, next.routineNotificationDays)) {
    final normalized = normalizeRoutineDays(next.routineNotificationDays);
    if (!const ListEquality<int>().equals(
      normalized,
      next.routineNotificationDays,
    )) {
      return next.copyWith(routineNotificationDays: normalized);
    }
  }
  return next;
}

List<int>? _parseRoutineDays(SharedPreferences prefs, String key) {
  final raw = prefs.getStringList(key);
  if (raw == null || raw.isEmpty) {
    return null;
  }
  final parsed = SplayTreeSet<int>.of(
    raw
        .map(int.tryParse)
        .whereType<int>()
        .where((d) => d >= DateTime.monday && d <= DateTime.sunday),
  ).toList(growable: false);
  return parsed.isEmpty ? null : parsed;
}

_RoutineNotificationConfig? _decodeRoutineConfig(String raw) {
  final time = decodeRoutineConfigTime(raw);
  if (time == null) return null;
  final days = decodeRoutineConfigDays(raw);
  return _RoutineNotificationConfig(
    time: time,
    days: (days == null || days.isEmpty)
        ? const [1, 2, 3, 4, 5, 6, 7]
        : normalizeRoutineDays(days),
  );
}

List<CustomBackground>? _parseCustomBackgrounds(
  SharedPreferences prefs,
  String key,
) {
  final raw = prefs.getString(key);
  if (raw == null || raw.isEmpty) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return null;
    return decoded
        .map(CustomBackground.fromJson)
        .whereType<CustomBackground>()
        .toList(growable: false);
  } catch (error) {
    _log.warning('discarding unreadable $key', error);
    return null;
  }
}

/// Table-driven descriptor linking a [TodoSettingsState] field (or compound
/// group of fields) to `SharedPreferences` persistence, change detection, and
/// optional Substrate `/settings` wire synchronization.
class TodoSettingSpec<T extends Object> {
  TodoSettingSpec({
    required this.read,
    required this.apply,
    required this.loadFromPrefs,
    required this.saveToPrefs,
    this.wireKey,
    this.decodeWire,
    this.encodeWire,
  }) : assert(
         wireKey == null || (decodeWire != null && encodeWire != null),
         'Synced setting spec must provide both decodeWire and encodeWire',
       );

  factory TodoSettingSpec.boolean({
    required String prefsSuffix,
    String? wireKey,
    required bool Function(TodoSettingsState state) read,
    required TodoSettingsState Function(TodoSettingsState state, bool value)
    apply,
  }) {
    return TodoSettingSpec<bool>(
      read: read,
      apply: apply,
      loadFromPrefs: (prefs, keyOf, _) => prefs.getBool(keyOf(prefsSuffix)),
      saveToPrefs: (prefs, keyOf, value) =>
          prefs.setBool(keyOf(prefsSuffix), value),
      wireKey: wireKey,
      decodeWire: wireKey == null ? null : parseWireBoolOrNull,
      encodeWire: wireKey == null ? null : encodeBoolSetting,
    ) as TodoSettingSpec<T>;
  }

  static TodoSettingSpec<E> enumValue<E extends Enum>({
    required String prefsSuffix,
    required List<E> values,
    String? wireKey,
    E? Function(String raw)? decodeWire,
    String Function(E value)? encodeWire,
    required E Function(TodoSettingsState state) read,
    required TodoSettingsState Function(TodoSettingsState state, E value) apply,
  }) {
    return TodoSettingSpec<E>(
      read: read,
      apply: apply,
      loadFromPrefs: (prefs, keyOf, _) {
        final name = prefs.getString(keyOf(prefsSuffix));
        if (name == null) return null;
        for (final value in values) {
          if (value.name == name) return value;
        }
        return null;
      },
      saveToPrefs: (prefs, keyOf, value) =>
          prefs.setString(keyOf(prefsSuffix), value.name),
      wireKey: wireKey,
      decodeWire: decodeWire,
      encodeWire: encodeWire,
    );
  }

  final T Function(TodoSettingsState state) read;
  final TodoSettingsState Function(TodoSettingsState state, T value) apply;
  final T? Function(
    SharedPreferences prefs,
    PrefsKeyResolver keyOf,
    TodoSettingsState current,
  )
  loadFromPrefs;
  final Future<void> Function(
    SharedPreferences prefs,
    PrefsKeyResolver keyOf,
    T value,
  )
  saveToPrefs;
  final String? wireKey;
  final T? Function(String raw)? decodeWire;
  final String Function(T value)? encodeWire;

  bool hasChanged(TodoSettingsState prev, TodoSettingsState next) =>
      !const DeepCollectionEquality().equals(read(prev), read(next));

  TodoSettingsState loadInto(
    TodoSettingsState state,
    SharedPreferences prefs,
    PrefsKeyResolver keyOf,
  ) {
    final value = loadFromPrefs(prefs, keyOf, state);
    return value == null ? state : apply(state, value);
  }

  Future<void> saveState(
    TodoSettingsState state,
    SharedPreferences prefs,
    PrefsKeyResolver keyOf,
  ) => saveToPrefs(prefs, keyOf, read(state));

  String? encodeState(TodoSettingsState state) => encodeWire?.call(read(state));

  TodoSettingsState applyWire({
    required TodoSettingsState state,
    required String? raw,
    required PrefsPersistCallback persist,
    required List<Future<void>> persistFutures,
  }) {
    if (raw == null || decodeWire == null) return state;
    final value = decodeWire!(raw);
    if (value == null) return state;
    persistFutures.add(
      persist((prefs, keyOf) => saveToPrefs(prefs, keyOf, value)),
    );
    return apply(state, value);
  }
}

final List<TodoSettingSpec<Object>> todoSettingSpecs = [
  TodoSettingSpec.enumValue<ThemeMode>(
    prefsSuffix: 'theme_mode',
    values: ThemeMode.values,
    read: (s) => s.themeMode,
    apply: (s, v) => s.copyWith(themeMode: v),
  ),
  TodoSettingSpec<bool>.boolean(
    prefsSuffix: 'add_new_tasks_on_top',
    wireKey: TodoSettingKeys.addTasksToTop,
    read: (s) => s.addNewTasksOnTop,
    apply: (s, v) => s.copyWith(addNewTasksOnTop: v),
  ),
  TodoSettingSpec<bool>.boolean(
    prefsSuffix: 'move_starred_to_top',
    wireKey: TodoSettingKeys.moveStarredTasksToTop,
    read: (s) => s.moveStarredTasksToTop,
    apply: (s, v) => s.copyWith(moveStarredTasksToTop: v),
  ),
  TodoSettingSpec<bool>.boolean(
    prefsSuffix: 'play_completion_sound',
    wireKey: TodoSettingKeys.soundOnCompletion,
    read: (s) => s.playCompletionSound,
    apply: (s, v) => s.copyWith(playCompletionSound: v),
  ),
  TodoSettingSpec<bool>.boolean(
    prefsSuffix: 'confirm_before_deleting',
    wireKey: TodoSettingKeys.confirmOnDelete,
    read: (s) => s.confirmBeforeDeleting,
    apply: (s, v) => s.copyWith(confirmBeforeDeleting: v),
  ),
  TodoSettingSpec<bool>.boolean(
    prefsSuffix: 'show_due_today_in_my_day',
    wireKey: TodoSettingKeys.myDayShowDueTasks,
    read: (s) => s.showDueTodayInMyDay,
    apply: (s, v) => s.copyWith(showDueTodayInMyDay: v),
  ),
  TodoSettingSpec.enumValue<WeekStart>(
    prefsSuffix: 'start_of_week',
    values: WeekStart.values,
    wireKey: TodoSettingKeys.startWeekFrom,
    decodeWire: decodeWeekStart,
    encodeWire: (v) => encodeIntSetting(encodeWeekStart(v)),
    read: (s) => s.startOfWeek,
    apply: (s, v) => s.copyWith(startOfWeek: v),
  ),
  TodoSettingSpec<bool>.boolean(
    prefsSuffix: 'show_smart_important',
    wireKey: TodoSettingKeys.smartListStarredEnabled,
    read: (s) => s.showSmartListImportant,
    apply: (s, v) => s.copyWith(showSmartListImportant: v),
  ),
  TodoSettingSpec<bool>.boolean(
    prefsSuffix: 'show_smart_planned',
    wireKey: TodoSettingKeys.smartListPlannedEnabled,
    read: (s) => s.showSmartListPlanned,
    apply: (s, v) => s.copyWith(showSmartListPlanned: v),
  ),
  TodoSettingSpec<bool>.boolean(
    prefsSuffix: 'show_smart_all',
    wireKey: TodoSettingKeys.smartListAllEnabled,
    read: (s) => s.showSmartListAll,
    apply: (s, v) => s.copyWith(showSmartListAll: v),
  ),
  TodoSettingSpec<bool>.boolean(
    prefsSuffix: 'show_smart_completed',
    wireKey: TodoSettingKeys.smartListCompletedEnabled,
    read: (s) => s.showSmartListCompleted,
    apply: (s, v) => s.copyWith(showSmartListCompleted: v),
  ),
  TodoSettingSpec<bool>.boolean(
    prefsSuffix: 'autohide_smart_lists',
    wireKey: TodoSettingKeys.smartListsAutoHide,
    read: (s) => s.autoHideEmptySmartLists,
    apply: (s, v) => s.copyWith(autoHideEmptySmartLists: v),
  ),
  TodoSettingSpec.enumValue<PlannedDueDateFilter>(
    prefsSuffix: 'planned_due_date_filter',
    values: PlannedDueDateFilter.values,
    wireKey: TodoSettingKeys.smartListPlannedDueDateFilter,
    decodeWire: decodePlannedDueDateFilter,
    encodeWire: (v) => encodeIntSetting(encodePlannedDueDateFilter(v)),
    read: (s) => s.plannedDueDateFilter,
    apply: (s, v) => s.copyWith(plannedDueDateFilter: v),
  ),
  TodoSettingSpec.enumValue<PlannedGroupOption>(
    prefsSuffix: 'planned_group_option',
    values: PlannedGroupOption.values,
    wireKey: TodoSettingKeys.smartListPlannedGroupType,
    decodeWire: decodePlannedGroupOption,
    encodeWire: (v) => encodeIntSetting(encodePlannedGroupOption(v)),
    read: (s) => s.plannedGroupOption,
    apply: (s, v) => s.copyWith(plannedGroupOption: v),
  ),
  TodoSettingSpec<bool>.boolean(
    prefsSuffix: 'use_dynamic_color',
    read: (s) => s.useDynamicColor,
    apply: (s, v) => s.copyWith(useDynamicColor: v),
  ),
  TodoSettingSpec<bool>.boolean(
    prefsSuffix: 'reminder_notification_enabled',
    wireKey: TodoSettingKeys.reminderNotifications,
    read: (s) => s.remindersEnabled,
    apply: (s, v) => s.copyWith(remindersEnabled: v),
  ),
  TodoSettingSpec<bool>.boolean(
    prefsSuffix: 'reminder_pin_setting',
    wireKey: TodoSettingKeys.pinReminders,
    read: (s) => s.pinReminders,
    apply: (s, v) => s.copyWith(pinReminders: v),
  ),
  TodoSettingSpec<bool>.boolean(
    prefsSuffix: 'accurate_alarms_preference',
    wireKey: TodoSettingKeys.setAlarmClockReminderAndroid,
    read: (s) => s.accurateReminders,
    apply: (s, v) => s.copyWith(accurateReminders: v),
  ),
  TodoSettingSpec<bool>.boolean(
    prefsSuffix: 'due_date_notification_enabled',
    wireKey: TodoSettingKeys.dueDateNotifications,
    read: (s) => s.dueTodayNotificationsEnabled,
    apply: (s, v) => s.copyWith(dueTodayNotificationsEnabled: v),
  ),
  TodoSettingSpec<TimeOfDay>(
    wireKey: TodoSettingKeys.dueDateNotificationTime,
    read: (s) => TimeOfDay(
      hour: s.dueTodayNotificationHour,
      minute: s.dueTodayNotificationMinute,
    ),
    apply: (s, v) => s.copyWith(
      dueTodayNotificationHour: v.hour,
      dueTodayNotificationMinute: v.minute,
    ),
    loadFromPrefs: (prefs, keyOf, current) {
      final hour = prefs.getInt(keyOf('due_date_notification_hour'));
      final minute = prefs.getInt(keyOf('due_date_notification_minute'));
      if (hour == null && minute == null) return null;
      return TimeOfDay(
        hour: hour ?? current.dueTodayNotificationHour,
        minute: minute ?? current.dueTodayNotificationMinute,
      );
    },
    saveToPrefs: (prefs, keyOf, value) => Future.wait([
      prefs.setInt(keyOf('due_date_notification_hour'), value.hour),
      prefs.setInt(keyOf('due_date_notification_minute'), value.minute),
    ]),
    decodeWire: decodeTimeOfDaySetting,
    encodeWire: encodeTimeOfDaySetting,
  ),
  TodoSettingSpec<bool>.boolean(
    prefsSuffix: 'routine_notification_enabled',
    wireKey: TodoSettingKeys.routineNotification,
    read: (s) => s.routineNotificationEnabled,
    apply: (s, v) => s.copyWith(routineNotificationEnabled: v),
  ),
  TodoSettingSpec<_RoutineNotificationConfig>(
    wireKey: TodoSettingKeys.routineNotificationConfiguration,
    read: (s) => _RoutineNotificationConfig(
      time: TimeOfDay(
        hour: s.routineNotificationHour,
        minute: s.routineNotificationMinute,
      ),
      days: s.routineNotificationDays,
    ),
    apply: (s, v) => s.copyWith(
      routineNotificationHour: v.time.hour,
      routineNotificationMinute: v.time.minute,
      routineNotificationDays: v.days,
    ),
    loadFromPrefs: (prefs, keyOf, current) {
      final hour = prefs.getInt(keyOf('routine_notification_hour'));
      final minute = prefs.getInt(keyOf('routine_notification_minute'));
      final days = _parseRoutineDays(prefs, keyOf('routine_notification_days'));
      if (hour == null && minute == null && days == null) return null;
      return _RoutineNotificationConfig(
        time: TimeOfDay(
          hour: hour ?? current.routineNotificationHour,
          minute: minute ?? current.routineNotificationMinute,
        ),
        days: days ?? current.routineNotificationDays,
      );
    },
    saveToPrefs: (prefs, keyOf, value) {
      final sorted = normalizeRoutineDays(value.days);
      return Future.wait([
        prefs.setInt(keyOf('routine_notification_hour'), value.time.hour),
        prefs.setInt(keyOf('routine_notification_minute'), value.time.minute),
        prefs.setStringList(
          keyOf('routine_notification_days'),
          sorted.map((d) => d.toString()).toList(growable: false),
        ),
      ]);
    },
    decodeWire: _decodeRoutineConfig,
    encodeWire: (v) => encodeRoutineConfig(v.time, days: v.days),
  ),
  TodoSettingSpec<bool>.boolean(
    prefsSuffix: 'quick_add_notification_enabled',
    read: (s) => s.quickAddNotificationEnabled,
    apply: (s, v) => s.copyWith(quickAddNotificationEnabled: v),
  ),
  TodoSettingSpec<List<CustomBackground>>(
    read: (s) => s.customBackgrounds,
    apply: (s, v) => s.copyWith(customBackgrounds: v),
    loadFromPrefs: (prefs, keyOf, _) =>
        _parseCustomBackgrounds(prefs, keyOf('custom_backgrounds')),
    saveToPrefs: (prefs, keyOf, value) {
      final key = keyOf('custom_backgrounds');
      if (value.isEmpty) {
        return prefs.remove(key);
      }
      return prefs.setString(
        key,
        jsonEncode(value.map((e) => e.toJson()).toList()),
      );
    },
  ),
];

final List<TodoSettingSpec<Object>> syncedTodoSettingSpecs = todoSettingSpecs
    .where((spec) => spec.wireKey != null)
    .toList(growable: false);

final Map<String, TodoSettingSpec<Object>> todoSettingSpecByWireKey = {
  for (final spec in syncedTodoSettingSpecs) spec.wireKey!: spec,
};
