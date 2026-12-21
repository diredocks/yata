import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:yata/features/todo/state/todo_provider.dart';
import 'package:yata/features/settings/state/todo_settings_provider.dart';
import 'package:yata/features/notifications/state/notification_service.dart';

part 'notification_sync_provider.g.dart';

/// Synchronizes scheduled local notifications whenever task/list state or
/// notification settings change, decoupled from UI widget trees.
@Riverpod(keepAlive: true)
class NotificationSyncNotifier() extends _$NotificationSyncNotifier {
  @override
  NotificationStrings? build() {
    ref.listen(
      todoProvider.select((s) => (tasks: s.tasks, lists: s.lists)),
      (_, _) => _syncNow(),
    );
    ref.listen(
      todoSettingsProvider.select(
        (s) => (
          remindersEnabled: s.remindersEnabled,
          pinReminders: s.pinReminders,
          accurateReminders: s.accurateReminders,
          dueTodayNotificationsEnabled: s.dueTodayNotificationsEnabled,
          dueTodayNotificationHour: s.dueTodayNotificationHour,
          dueTodayNotificationMinute: s.dueTodayNotificationMinute,
          routineNotificationEnabled: s.routineNotificationEnabled,
          routineNotificationHour: s.routineNotificationHour,
          routineNotificationMinute: s.routineNotificationMinute,
          routineNotificationDays: s.routineNotificationDays,
          quickAddNotificationEnabled: s.quickAddNotificationEnabled,
        ),
      ),
      (_, _) => _syncNow(),
    );
    return null;
  }

  void updateStrings(NotificationStrings strings) {
    if (state == strings) return;
    state = strings;
    _syncNow();
  }

  void _syncNow() {
    final strings = state;
    if (strings == null) return;
    unawaited(
      ref
          .read(notificationServiceProvider)
          .syncWithState(
            ref.read(todoProvider),
            settings: ref.read(todoSettingsProvider),
            strings: strings,
          ),
    );
  }
}
