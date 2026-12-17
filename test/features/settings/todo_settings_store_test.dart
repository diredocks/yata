import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yata/shared/data/backgrounds/custom_background_service.dart';
import 'package:yata/features/settings/data/todo_settings_specs.dart';
import 'package:yata/features/settings/data/todo_settings_store.dart';
import 'package:yata/features/settings/data/todo_settings_sync.dart';
import 'package:yata/shared/data/preferences.dart';
import 'package:yata/features/accounts/state/session_providers.dart';
import 'package:yata/features/todo/state/todo_provider.dart';
import 'package:yata/features/settings/state/todo_settings_provider.dart';
import 'package:yata/shared/models/todo_list.dart';
import 'package:yata/features/sync/data/microsoft/todo_wire_codecs.dart';
import 'package:yata/shared/models/sync_outbox.dart';

TodoSettingsState _nonDefaultSettings() => const TodoSettingsState(
  themeMode: ThemeMode.dark,
  addNewTasksOnTop: false,
  moveStarredTasksToTop: false,
  playCompletionSound: false,
  confirmBeforeDeleting: false,
  showDueTodayInMyDay: false,
  startOfWeek: WeekStart.monday,
  showSmartListImportant: false,
  showSmartListPlanned: false,
  showSmartListAll: true,
  showSmartListCompleted: true,
  autoHideEmptySmartLists: true,
  plannedDueDateFilter: PlannedDueDateFilter.thisWeek,
  plannedGroupOption: PlannedGroupOption.byList,
  useDynamicColor: false,
  remindersEnabled: false,
  pinReminders: true,
  accurateReminders: false,
  dueTodayNotificationsEnabled: true,
  dueTodayNotificationHour: 7,
  dueTodayNotificationMinute: 45,
  routineNotificationEnabled: true,
  routineNotificationHour: 20,
  routineNotificationMinute: 15,
  routineNotificationDays: [1, 3, 5],
  quickAddNotificationEnabled: true,
  customBackgrounds: [
    CustomBackground(id: 'bg_1', filePath: '/tmp/bg1.jpg'),
    CustomBackground(id: 'bg_2', filePath: '/tmp/bg2.png'),
  ],
);

void main() {
  test('saveDiff and load round-trip all 27 fields with exact default and account keys', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final defaultStore = TodoSettingsStore(prefs);
    expect(defaultStore.load(), const TodoSettingsState());

    final target = _nonDefaultSettings();
    await defaultStore.saveDiff(const TodoSettingsState(), target);
    expect(defaultStore.load(), target);

    const expectedDefaultKeys = <String>[
      'yata.theme_mode',
      'yata.add_new_tasks_on_top',
      'yata.move_starred_to_top',
      'yata.play_completion_sound',
      'yata.confirm_before_deleting',
      'yata.show_due_today_in_my_day',
      'yata.start_of_week',
      'yata.show_smart_important',
      'yata.show_smart_planned',
      'yata.show_smart_all',
      'yata.show_smart_completed',
      'yata.autohide_smart_lists',
      'yata.planned_due_date_filter',
      'yata.planned_group_option',
      'yata.use_dynamic_color',
      'yata.reminder_notification_enabled',
      'yata.reminder_pin_setting',
      'yata.accurate_alarms_preference',
      'yata.due_date_notification_enabled',
      'yata.due_date_notification_hour',
      'yata.due_date_notification_minute',
      'yata.routine_notification_enabled',
      'yata.routine_notification_hour',
      'yata.routine_notification_minute',
      'yata.routine_notification_days',
      'yata.quick_add_notification_enabled',
      'yata.custom_backgrounds',
    ];
    for (final key in expectedDefaultKeys) {
      expect(prefs.containsKey(key), isTrue, reason: 'Missing key $key');
    }

    // Named account isolates keys under yata.acct.<id>.*
    final acctStore = TodoSettingsStore(prefs, accountId: 'acct_42');
    expect(acctStore.load(), const TodoSettingsState());
    await acctStore.saveDiff(const TodoSettingsState(), target);
    expect(acctStore.load(), target);
    expect(prefs.getString('yata.acct.acct_42.theme_mode'), 'dark');
    expect(prefs.getStringList('yata.acct.acct_42.routine_notification_days'), [
      '1',
      '3',
      '5',
    ]);
  });

  test('customBackgrounds empty removes key and corrupt/partial prefs fall back safely', () async {
    SharedPreferences.setMockInitialValues({
      'yata.theme_mode': 'invalid_mode',
      'yata.start_of_week': 'invalid_day',
      'yata.custom_backgrounds': '{not-json',
      'yata.routine_notification_days': ['0', '8', 'abc'],
      'yata.due_date_notification_hour': 11,
    });
    final prefs = await SharedPreferences.getInstance();
    final store = TodoSettingsStore(prefs);

    final loaded = store.load();
    expect(loaded.themeMode, ThemeMode.system);
    expect(loaded.startOfWeek, WeekStart.system);
    expect(loaded.customBackgrounds, isEmpty);
    expect(loaded.routineNotificationDays, [1, 2, 3, 4, 5, 6, 7]);
    expect(loaded.dueTodayNotificationHour, 11);
    expect(loaded.dueTodayNotificationMinute, 0);

    final withBg = const TodoSettingsState(
      customBackgrounds: [CustomBackground(id: 'bg1', filePath: '/tmp/1.jpg')],
    );
    await store.saveDiff(const TodoSettingsState(), withBg);
    expect(prefs.containsKey('yata.custom_backgrounds'), isTrue);

    await store.saveDiff(withBg, const TodoSettingsState());
    expect(prefs.containsKey('yata.custom_backgrounds'), isFalse);
  });

  test(
    'all 20 wire-synced specs round-trip and respect dirtySettings',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = TodoSettingsStore(prefs);

      expect(syncedTodoSettingSpecs, hasLength(20));

      const prev = TodoSettingsState();
      final next = _nonDefaultSettings();
      final changedKeys = detectGlobalSettingChanges(prev, next);
      expect(changedKeys, hasLength(20));

      final wirePayload = <String, String>{};
      for (final key in changedKeys) {
        final encoded = extractSettingValueForKey(
          const TodoState(
            lists: [],
            groups: [],
            tasks: [],
            selectedListId: 'my_day',
          ),
          key,
          settings: next,
        );
        expect(encoded, isNotNull, reason: 'Expected wire value for $key');
        wirePayload[key] = encoded!;
      }

      // Apply all wire settings except one marked dirty.
      final applied = applyRemoteSettingsWire(
        settings: store,
        currentSettings: prev,
        remoteSettings: wirePayload,
        lists: const [],
        dirtySettings: {TodoSettingKeys.confirmOnDelete},
      );
      await Future.wait(applied.persistFutures);

      // Dirty key kept its previous value; other 19 synced keys updated.
      expect(applied.settings.confirmBeforeDeleting, isTrue);
      expect(
        applied.settings,
        next.copyWith(
          confirmBeforeDeleting: true,
          // Local-only settings are untouched by wire sync.
          themeMode: prev.themeMode,
          useDynamicColor: prev.useDynamicColor,
          quickAddNotificationEnabled: prev.quickAddNotificationEnabled,
          customBackgrounds: prev.customBackgrounds,
        ),
      );
      // Persisted locally into SharedPreferences too.
      expect(store.load().plannedDueDateFilter, PlannedDueDateFilter.thisWeek);
      expect(store.load().routineNotificationDays, [1, 3, 5]);
      expect(store.load().confirmBeforeDeleting, isTrue);
    },
  );

  test('local-only settings do not emit wire changes or outbox ops', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer.test(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );

    const prev = TodoSettingsState();
    const localOnlyChanged = TodoSettingsState(
      themeMode: ThemeMode.dark,
      useDynamicColor: false,
      quickAddNotificationEnabled: true,
      customBackgrounds: [CustomBackground(id: 'bg1', filePath: '/tmp/a.jpg')],
    );
    expect(detectGlobalSettingChanges(prev, localOnlyChanged), isEmpty);

    container
        .read(todoSettingsProvider.notifier)
        .update((_) => localOnlyChanged);
    final repo = container.read(todoRepositoryProvider);
    expect(repo.outbox.pendingLocalIds(SyncEntityType.setting), isEmpty);
    expect(TodoSettingsStore(prefs).load(), localOnlyChanged);
  });

  test('TodoSettingsNotifier.update normalizes days, skips no-ops, syncs prefs/outbox, and resyncs My Day', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer.test(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );

    var updates = 0;
    container.listen(todoSettingsProvider, (_, _) => updates += 1);

    final notifier = container.read(todoSettingsProvider.notifier);

    // No-op update does not notify or enqueue.
    notifier.update((s) => s);
    await container.pump();
    expect(updates, 0);

    // Unsorted / duplicate routine days are normalized.
    notifier.update((s) => s.copyWith(routineNotificationDays: [5, 1, 5, 3]));
    await container.pump();
    expect(updates, 1);
    expect(container.read(todoSettingsProvider).routineNotificationDays, [
      1,
      3,
      5,
    ]);
    expect(prefs.getStringList('yata.routine_notification_days'), [
      '1',
      '3',
      '5',
    ]);
    final repo = container.read(todoRepositoryProvider);
    expect(
      repo.outbox.pendingLocalIds(SyncEntityType.setting),
      contains(TodoSettingKeys.routineNotificationConfiguration),
    );

    // Toggling showDueTodayInMyDay updates tasks' My Day auto-population flag.
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final todoNotifier = container.read(todoProvider.notifier);
    todoNotifier.selectList('tasks');
    todoNotifier.addTask(title: 'Due today', dueDate: today);
    expect(container.read(todoProvider).tasks.single.isInMyDay, isTrue);

    notifier.update((s) => s.copyWith(showDueTodayInMyDay: false));
    expect(container.read(todoProvider).tasks.single.isInMyDay, isFalse);
  });

  test('local UI/session helpers persist and load independently', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = TodoSettingsStore(prefs, accountId: 'acct_local');

    expect(store.loadSelectedListId(), 'my_day');
    expect(store.loadLastEnteredListId(), isNull);
    expect(store.loadCompletedExpandedByList(), isEmpty);
    expect(store.loadLastMyDayResetDate(), isNull);
    expect(store.notificationPermissionPrompted, isFalse);
    expect(store.reminderPermissionPrompted, isFalse);

    await store.saveSelectedListId('tasks');
    await store.saveLastEnteredListId('important');
    await store.saveCompletedExpandedByList({'my_day': false, 'tasks': true});
    await store.saveLastMyDayResetDate('2026-12-17');
    await store.saveNotificationPermissionPrompted(true);
    await store.saveReminderPermissionPrompted(true);

    expect(store.loadSelectedListId(), 'tasks');
    expect(store.loadLastEnteredListId(), 'important');
    expect(store.loadCompletedExpandedByList(), {
      'my_day': false,
      'tasks': true,
    });
    expect(store.loadLastMyDayResetDate(), '2026-12-17');
    expect(store.notificationPermissionPrompted, isTrue);
    expect(store.reminderPermissionPrompted, isTrue);

    await store.saveLastEnteredListId(null);
    await store.saveCompletedExpandedByList(const {});
    expect(store.loadLastEnteredListId(), isNull);
    expect(store.loadCompletedExpandedByList(), isEmpty);
  });
}
