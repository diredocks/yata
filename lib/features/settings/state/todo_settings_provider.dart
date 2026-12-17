import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:yata/features/accounts/state/account_provider.dart';
import 'package:yata/features/accounts/state/session_providers.dart';
import 'package:yata/features/settings/data/todo_settings_specs.dart';
import 'package:yata/features/settings/data/todo_settings_store.dart';
import 'package:yata/features/settings/data/todo_settings_sync.dart';
import 'package:yata/features/sync/state/outbox_mutation_version_provider.dart';
import 'package:yata/features/todo/state/todo_provider.dart';
import 'package:yata/shared/data/backgrounds/custom_background_service.dart';
import 'package:yata/shared/data/preferences.dart';
import 'package:yata/shared/models/todo_settings_state.dart';

export 'package:yata/shared/models/todo_settings_state.dart';

part 'todo_settings_provider.g.dart';

@Riverpod(keepAlive: true)
TodoSettingsStore todoSettingsStore(Ref ref) {
  return TodoSettingsStore(
    ref.watch(sharedPreferencesProvider),
    accountId: ref.watch(accountProvider.select((s) => s.activeAccountId)),
  );
}

@Riverpod(keepAlive: true)
class TodoSettingsNotifier extends _$TodoSettingsNotifier {
  @override
  TodoSettingsState build() => ref.watch(todoSettingsStoreProvider).load();

  void update(TodoSettingsState Function(TodoSettingsState current) transform) {
    final prev = state;
    final next = normalizeTodoSettings(prev, transform(prev));
    if (next == prev) return;

    final store = ref.read(todoSettingsStoreProvider);
    final repository = ref.read(todoRepositoryProvider);
    final changedKeys = detectGlobalSettingChanges(prev, next);
    for (final key in changedKeys) {
      repository.outbox.enqueueSetting(key);
    }
    state = next;
    if (changedKeys.isNotEmpty) {
      ref.read(outboxMutationVersionProvider.notifier).bump();
      unawaited(repository.persistSyncBatch(saveOutbox: true));
    }
    unawaited(store.saveDiff(prev, next));

    if (prev.showDueTodayInMyDay != next.showDueTodayInMyDay) {
      ref
          .read(todoProvider.notifier)
          .resyncMyDayFlags(showDueTodayInMyDay: next.showDueTodayInMyDay);
    }
  }

  void applyRemoteSettings(TodoSettingsState nextState) {
    if (state != nextState) {
      state = nextState;
    }
  }

  void addCustomBackground(CustomBackground background) {
    update(
      (s) => s.copyWith(
        customBackgrounds: [
          background,
          ...s.customBackgrounds.where((b) => b.id != background.id),
        ],
      ),
    );
  }

  void deleteCustomBackground(CustomBackground background) {
    update(
      (s) => s.copyWith(
        customBackgrounds: s.customBackgrounds
            .where(
              (b) => b.id != background.id && b.filePath != background.filePath,
            )
            .toList(growable: false),
      ),
    );
    ref
        .read(todoProvider.notifier)
        .clearCustomBackgroundFromLists(background.filePath);
    unawaited(
      ref.read(customBackgroundServiceProvider).deleteFile(background.filePath),
    );
  }
}
