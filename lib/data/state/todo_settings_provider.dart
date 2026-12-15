import 'dart:async';
import 'dart:collection';

import 'package:material_ui/material_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../models/todo_list.dart';
import '../lists/custom_background_service.dart';
import '../lists/todo_settings_sync.dart';
import 'outbox_mutation_version_provider.dart';
import 'todo_provider.dart';
import 'todo_settings_state.dart';

export 'todo_settings_state.dart';

part 'todo_settings_provider.g.dart';

@Riverpod(keepAlive: true)
class TodoSettingsNotifier extends _$TodoSettingsNotifier {
  @override
  TodoSettingsState build() {
    final store = ref.watch(todoSettingsStoreProvider);
    return TodoSettingsState.fromStore(store.load());
  }

  void _mutateSetting(
    TodoSettingsState nextState, {
    Future<void> Function()? persistLocal,
  }) {
    final repository = ref.read(todoRepositoryProvider);
    final changedKeys = detectGlobalSettingChanges(state, nextState);
    for (final key in changedKeys) {
      repository.outbox.enqueueSetting(key);
    }
    final syncNeeded = changedKeys.isNotEmpty;
    state = nextState;
    if (syncNeeded) {
      ref.read(outboxMutationVersionProvider.notifier).bump();
      unawaited(repository.persistSyncBatch(saveOutbox: true));
    }
    if (persistLocal != null) {
      unawaited(persistLocal());
    }
  }

  void applyRemoteSettings(TodoSettingsState nextState) {
    if (state != nextState) {
      state = nextState;
    }
  }

  void addCustomBackground(CustomBackground background) {
    final updated = [
      background,
      ...state.customBackgrounds.where((b) => b.id != background.id),
    ];
    state = state.copyWith(customBackgrounds: updated);
    unawaited(
      ref.read(todoSettingsStoreProvider).saveCustomBackgrounds(updated),
    );
  }

  void deleteCustomBackground(CustomBackground background) {
    final updatedBackgrounds = state.customBackgrounds
        .where(
          (b) => b.id != background.id && b.filePath != background.filePath,
        )
        .toList(growable: false);
    state = state.copyWith(customBackgrounds: updatedBackgrounds);
    unawaited(
      ref
          .read(todoSettingsStoreProvider)
          .saveCustomBackgrounds(updatedBackgrounds),
    );
    ref
        .read(todoProvider.notifier)
        .clearCustomBackgroundFromLists(background.filePath);
    unawaited(
      ref.read(customBackgroundServiceProvider).deleteFile(background.filePath),
    );
  }

  void setThemeMode(ThemeMode mode) {
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(themeMode: mode),
      persistLocal: () => store.saveThemeMode(mode),
    );
  }

  void setUseDynamicColor(bool value) {
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(useDynamicColor: value),
      persistLocal: () => store.saveUseDynamicColor(value),
    );
  }

  void setAddNewTasksOnTop(bool value) {
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(addNewTasksOnTop: value),
      persistLocal: () => store.saveAddNewTasksOnTop(value),
    );
  }

  void setMoveStarredTasksToTop(bool value) {
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(moveStarredTasksToTop: value),
      persistLocal: () => store.saveMoveStarredTasksToTop(value),
    );
  }

  void setPlayCompletionSound(bool value) {
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(playCompletionSound: value),
      persistLocal: () => store.savePlayCompletionSound(value),
    );
  }

  void setConfirmBeforeDeleting(bool value) {
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(confirmBeforeDeleting: value),
      persistLocal: () => store.saveConfirmBeforeDeleting(value),
    );
  }

  void setShowDueTodayInMyDay(bool value) {
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(showDueTodayInMyDay: value),
      persistLocal: () => store.saveShowDueTodayInMyDay(value),
    );
    ref
        .read(todoProvider.notifier)
        .resyncMyDayFlags(showDueTodayInMyDay: value);
  }

  void setStartOfWeek(WeekStart value) {
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(startOfWeek: value),
      persistLocal: () => store.saveStartOfWeek(value),
    );
  }

  void setShowSmartListImportant(bool value) {
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(showSmartListImportant: value),
      persistLocal: () => store.saveShowSmartListImportant(value),
    );
  }

  void setShowSmartListPlanned(bool value) {
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(showSmartListPlanned: value),
      persistLocal: () => store.saveShowSmartListPlanned(value),
    );
  }

  void setShowSmartListAll(bool value) {
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(showSmartListAll: value),
      persistLocal: () => store.saveShowSmartListAll(value),
    );
  }

  void setShowSmartListCompleted(bool value) {
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(showSmartListCompleted: value),
      persistLocal: () => store.saveShowSmartListCompleted(value),
    );
  }

  void setAutoHideEmptySmartLists(bool value) {
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(autoHideEmptySmartLists: value),
      persistLocal: () => store.saveAutoHideEmptySmartLists(value),
    );
  }

  void setPlannedDueDateFilter(PlannedDueDateFilter filter) {
    if (state.plannedDueDateFilter == filter) return;
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(plannedDueDateFilter: filter),
      persistLocal: () => store.savePlannedDueDateFilter(filter),
    );
  }

  void setPlannedGroupOption(PlannedGroupOption option) {
    if (state.plannedGroupOption == option) return;
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(plannedGroupOption: option),
      persistLocal: () => store.savePlannedGroupOption(option),
    );
  }

  void setRemindersEnabled(bool value) {
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(remindersEnabled: value),
      persistLocal: () => store.saveRemindersEnabled(value),
    );
  }

  void setPinReminders(bool value) {
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(pinReminders: value),
      persistLocal: () => store.savePinReminders(value),
    );
  }

  void setAccurateReminders(bool value) {
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(accurateReminders: value),
      persistLocal: () => store.saveAccurateReminders(value),
    );
  }

  void setDueTodayNotificationsEnabled(bool value) {
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(dueTodayNotificationsEnabled: value),
      persistLocal: () => store.saveDueTodayNotificationsEnabled(value),
    );
  }

  void setDueTodayNotificationTime(int hour, int minute) {
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(
        dueTodayNotificationHour: hour,
        dueTodayNotificationMinute: minute,
      ),
      persistLocal: () => store.saveDueTodayNotificationTime(hour, minute),
    );
  }

  void setRoutineNotificationEnabled(bool value) {
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(routineNotificationEnabled: value),
      persistLocal: () => store.saveRoutineNotificationEnabled(value),
    );
  }

  void setRoutineNotificationTime(int hour, int minute) {
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(
        routineNotificationHour: hour,
        routineNotificationMinute: minute,
      ),
      persistLocal: () => store.saveRoutineNotificationTime(hour, minute),
    );
  }

  void setRoutineNotificationDays(List<int> days) {
    final store = ref.read(todoSettingsStoreProvider);
    final sorted = SplayTreeSet<int>.of(days).toList();
    _mutateSetting(
      state.copyWith(routineNotificationDays: sorted),
      persistLocal: () => store.saveRoutineNotificationDays(sorted),
    );
  }

  void setQuickAddNotificationEnabled(bool value) {
    final store = ref.read(todoSettingsStoreProvider);
    _mutateSetting(
      state.copyWith(quickAddNotificationEnabled: value),
      persistLocal: () => store.saveQuickAddNotificationEnabled(value),
    );
  }
}
