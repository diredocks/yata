import 'dart:convert';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yata/features/accounts/data/account_local_storage.dart';
import 'package:yata/features/accounts/state/account_provider.dart';
import 'package:yata/shared/data/preferences.dart';
import 'package:yata/features/todo/state/selected_task_provider.dart';
import 'package:yata/features/todo/state/todo_derived_providers.dart';
import 'package:yata/features/todo/state/todo_provider.dart';
import 'package:yata/features/settings/state/todo_settings_provider.dart';
import 'package:yata/shared/models/account.dart';
import 'package:yata/features/sync/state/remote_deletion_provider.dart';
import 'package:yata/features/todo/presentation/list/list_actions_service.dart';
import 'package:yata/features/todo/state/completion_sound_service.dart';

class _TrackingAudioPlayer() extends Fake implements AudioPlayer {
  int stopCalls = 0;
  int playCalls = 0;
  int disposeCalls = 0;

  @override
  Future<void> stop() async {
    stopCalls += 1;
  }

  @override
  Future<void> play(
    Source source, {
    double? volume,
    double? balance,
    AudioContext? ctx,
    Duration? position,
    PlayerMode? mode,
  }) async {
    playCalls += 1;
  }

  @override
  Future<void> dispose() {
    disposeCalls += 1;
    return Future<void>.value();
  }
}

class _CountingListActionsService() extends ListActionsService {
  int shortcutPinnedCalls = 0;

  @override
  Future<bool> isShortcutSupported() async => true;

  @override
  Future<bool> isShortcutPinned(String shortcutId) async {
    shortcutPinnedCalls += 1;
    return true;
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'CompletionSoundService disposes AudioPlayer on container dispose',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final player = _TrackingAudioPlayer();

      final container = ProviderContainer.test(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          completionSoundServiceProvider.overrideWith((ref) {
            final isEnabled = ref.watch(
              todoSettingsProvider.select((s) => s.playCompletionSound),
            );
            final service = CompletionSoundService(
              isEnabled: isEnabled,
              playerFactory: () => player,
            );
            ref.onDispose(service.dispose);
            return service;
          }),
        ],
      );

      await container.read(completionSoundServiceProvider).playIfEnabled();
      expect(player.playCalls, 1);
      expect(player.disposeCalls, 0);

      container.dispose();
      await pumpEventQueue();
      expect(player.disposeCalls, 1);
    },
  );

  test(
    'shortcutPinnedProvider is autoDispose and re-fetches when re-watched',
    () async {
      final fakeActions = _CountingListActionsService();
      final container = ProviderContainer.test(
        overrides: [listActionsServiceProvider.overrideWithValue(fakeActions)],
      );

      final sub1 = container.listen(
        shortcutPinnedProvider('acct|tasks'),
        (_, _) {},
      );
      expect(
        await container.read(shortcutPinnedProvider('acct|tasks').future),
        isTrue,
      );
      expect(fakeActions.shortcutPinnedCalls, 1);
      expect(
        container.read(shortcutPinnedProvider('acct|tasks').exists),
        isTrue,
      );

      sub1.close();
      await pumpEventQueue();
      expect(
        container.read(shortcutPinnedProvider('acct|tasks').exists),
        isFalse,
      );

      final sub2 = container.listen(
        shortcutPinnedProvider('acct|tasks'),
        (_, _) {},
      );
      addTearDown(sub2.close);
      expect(
        await container.read(shortcutPinnedProvider('acct|tasks').future),
        isTrue,
      );
      expect(fakeActions.shortcutPinnedCalls, 2);
    },
  );

  test(
    'AccountNotifier rebuilds when accountLocalStorageProvider is invalidated',
    () async {
      final alice = const LocalAccount(
        id: 'acct_alice',
        displayName: 'Alice',
        email: 'alice@example.com',
      );
      final bob = const LocalAccount(
        id: 'acct_bob',
        displayName: 'Bob',
        email: 'bob@example.com',
      );
      SharedPreferences.setMockInitialValues({
        'yata.accounts': jsonEncode([alice.toJson(), bob.toJson()]),
        'yata.active_account_id': alice.id,
      });
      final prefs = await SharedPreferences.getInstance();

      final container = ProviderContainer.test(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );

      expect(container.read(accountProvider).activeAccountId, alice.id);

      await prefs.setString(AccountLocalStorage.activeAccountIdKey, bob.id);
      container.invalidate(accountLocalStorageProvider);
      await pumpEventQueue();

      expect(container.read(accountProvider).activeAccountId, bob.id);
    },
  );

  test('RemoteDeletionNotifier exposes immutable state and resets on account switch', () async {
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer.test(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );

    final accounts = container.read(accountProvider.notifier);
    await accounts.signInLocal(
      'Alice',
      fallbackName: 'Alice',
      fallbackEmail: 'alice@example.com',
    );
    final bob = await accounts.signInLocal(
      'Bob',
      fallbackName: 'Bob',
      fallbackEmail: 'bob@example.com',
    );

    // Bob is active; publish remote deletions and verify immutability.
    container
        .read(remoteDeletionProvider.notifier)
        .publish(taskIds: const {'t1'}, listIds: const {'l1'});
    final deletionState = container.read(remoteDeletionProvider);
    expect(deletionState.sequence, 1);
    expect(deletionState.wasTaskRemoved('t1'), isTrue);
    expect(deletionState.removedListIds, contains('l1'));
    expect(
      () => deletionState.removedTaskIds.add('t2'),
      throwsUnsupportedError,
    );
    expect(
      () => deletionState.removedListIds.add('l2'),
      throwsUnsupportedError,
    );

    // Switching away from Bob resets remote deletion state cleanly.
    final aliceId = container
        .read(accountProvider)
        .accounts
        .firstWhere((a) => a.id != bob.id)
        .id;
    await accounts.switchAccount(aliceId);
    final resetState = container.read(remoteDeletionProvider);
    expect(resetState.sequence, 0);
    expect(resetState.wasTaskRemoved('t1'), isFalse);
    expect(resetState.removedListIds, isNot(contains('l1')));
  });

  test(
    'Domain providers and derived taskByIdProvider isolate rebuilds',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer.test(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );

      final todoNotifier = container.read(todoProvider.notifier);
      todoNotifier.addTask(title: 'Task A');
      todoNotifier.addTask(title: 'Task B');
      final tasks = container.read(todoProvider).tasks;
      final taskAId = tasks.firstWhere((t) => t.title == 'Task A').id;
      final taskBId = tasks.firstWhere((t) => t.title == 'Task B').id;

      var todoUpdates = 0;
      var settingsUpdates = 0;
      var selectedTaskUpdates = 0;
      var taskAUpdates = 0;
      var taskBUpdates = 0;

      container.listen(todoProvider, (_, _) => todoUpdates += 1);
      container.listen(todoSettingsProvider, (_, _) => settingsUpdates += 1);
      container.listen(
        selectedTaskIdProvider,
        (_, _) => selectedTaskUpdates += 1,
      );
      container.listen(taskByIdProvider(taskAId), (_, _) => taskAUpdates += 1);
      container.listen(taskByIdProvider(taskBId), (_, _) => taskBUpdates += 1);

      // 1. Settings mutation must not notify todoProvider or selectedTaskIdProvider.
      container
          .read(todoSettingsProvider.notifier)
          .update((s) => s.copyWith(playCompletionSound: false));
      await container.pump();
      expect(settingsUpdates, 1);
      expect(todoUpdates, 0);
      expect(selectedTaskUpdates, 0);

      // 2. Task mutation must notify taskA and todoProvider, but not settings,
      // selectedTaskId, or unrelated taskB.
      todoNotifier.updateTaskTitle(taskAId, 'Task A edited');
      await container.pump();
      expect(todoUpdates, 1);
      expect(taskAUpdates, 1);
      expect(taskBUpdates, 0);
      expect(settingsUpdates, 1);
      expect(selectedTaskUpdates, 0);

      // 3. Selecting a task notifies only selectedTaskIdProvider.
      container.read(selectedTaskIdProvider.notifier).select(taskAId);
      await container.pump();
      expect(selectedTaskUpdates, 1);
      expect(todoUpdates, 1);
      expect(settingsUpdates, 1);
      expect(taskAUpdates, 1);
      expect(taskBUpdates, 0);
    },
  );
}
