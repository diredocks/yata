import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../data/account/account_provider.dart';
import '../data/state/outbox_mutation_version_provider.dart';
import '../data/state/todo_provider.dart';
import '../data/state/todo_settings_provider.dart';
import '../models/account.dart';
import 'account_profile_refresher.dart';
import 'background_sync_bridge.dart';
import 'sync_coordinator.dart';
import 'sync_dispatcher.dart';

export 'sync_coordinator.dart' show SyncState, SyncStatus;

part 'sync_provider.g.dart';

/// Allows tests to disable background realtime long-polling streams.
@Riverpod(keepAlive: true)
bool realtimeSyncEnabled(Ref ref) => true;

/// Allows tests to disable foreground periodic sync timers.
@Riverpod(keepAlive: true)
bool periodicSyncEnabled(Ref ref) => true;

/// Allows tests to disable automatic cold-start sync on shell mount.
@Riverpod(keepAlive: true)
bool startupSyncEnabled(Ref ref) => true;

/// Thin Riverpod bridge around [SyncCoordinator].
@Riverpod(keepAlive: true)
class SyncNotifier extends _$SyncNotifier {
  late SyncCoordinator _coordinator;

  SyncCoordinator _createCoordinator() {
    return SyncCoordinator(
      host: SyncHost(
        readActiveAccount: () {
          final active = ref.read(accountProvider).activeAccount;
          return active is MicrosoftAccount ? active : null;
        },
        readTodoState: () => ref.read(todoProvider),
        readTodoSettings: () => ref.read(todoSettingsProvider),
        readRepository: () => ref.read(todoRepositoryProvider),
        nextId: (prefix) => ref.read(todoProvider.notifier).nextId(prefix),
        readTodoApi: () => ref.read(microsoftTodoApiProvider),
        readBackgroundScheduler: () =>
            ref.read(backgroundSyncSchedulerProvider),
        isRealtimeEnabled: () => ref.read(realtimeSyncEnabledProvider),
        isPeriodicEnabled: () => ref.read(periodicSyncEnabledProvider),
        isStartupSyncEnabled: () => ref.read(startupSyncEnabledProvider),
        commitPushBatch: (outcome) =>
            ref.read(todoProvider.notifier).commitPushBatch(outcome),
        applyRemoteState: ({groups, lists, tasks, remoteSettings}) => ref
            .read(todoProvider.notifier)
            .applyRemoteState(
              groups: groups,
              lists: lists,
              tasks: tasks,
              remoteSettings: remoteSettings,
            ),
        persistAccountSyncStatus:
            (active, {lastSyncedAt, syncError, required clearSyncError}) => ref
                .read(accountProvider.notifier)
                .updateSyncStatus(
                  active.id,
                  lastSyncedAt: lastSyncedAt,
                  syncError: syncError,
                  clearSyncError: clearSyncError,
                ),
        refreshProfileIfIncomplete: (active) =>
            refreshMicrosoftProfileIfIncomplete(
              authClient: ref.read(microsoftAuthClientProvider),
              tokenStorage: ref.read(authTokenStorageProvider),
              account: active,
              isDisposed: () => !ref.mounted,
              onProfileUpdated: ref
                  .read(accountProvider.notifier)
                  .updateMicrosoftProfile,
            ),
        onBackgroundDbReloaded: () => ref.invalidate(todoProvider),
        onStateChanged: (next) {
          if (ref.mounted) state = next;
        },
      ),
    );
  }

  @override
  SyncState build() {
    final coordinator = _createCoordinator();
    _coordinator = coordinator;
    ref.onDispose(coordinator.dispose);

    final realtimeEnabled = ref.watch(realtimeSyncEnabledProvider);
    final periodicEnabled = ref.watch(periodicSyncEnabledProvider);
    final sessionIdentity = ref.watch(
      accountProvider.select((s) {
        final active = s.activeAccount;
        return active is MicrosoftAccount
            ? (id: active.id, microsoftUserId: active.microsoftUserId)
            : null;
      }),
    );
    final liveActive = ref.read(accountProvider).activeAccount;
    final microsoftAccount =
        sessionIdentity != null && liveActive is MicrosoftAccount
        ? liveActive
        : null;

    ref.listen<int>(outboxMutationVersionProvider, (prev, next) {
      if (prev != null && next > prev) {
        schedulePush();
      }
    });

    return coordinator.configureSession(
      activeAccount: microsoftAccount,
      realtimeEnabled: microsoftAccount != null && realtimeEnabled,
      periodicEnabled: microsoftAccount != null && periodicEnabled,
    );
  }

  void onAppPaused() => _coordinator.onAppPaused();

  void onAppResumed() => _coordinator.onAppResumed();

  Future<void> refresh({SyncReason reason = SyncReason.manual}) =>
      _coordinator.refresh(reason: reason);

  void syncOnSessionStart({bool accountChanged = false}) =>
      _coordinator.syncOnSessionStart(accountChanged: accountChanged);

  void scheduleDebouncedSync({
    Duration delay = SyncCoordinator.debounceDuration,
    bool forceFullSync = false,
    SyncReason reason = SyncReason.debounced,
  }) => _coordinator.scheduleDebouncedSync(
    delay: delay,
    forceFullSync: forceFullSync,
    reason: reason,
  );

  void schedulePull(
    PullCommand command, {
    Duration delay = SyncCoordinator.debounceDuration,
  }) => _coordinator.schedulePull(command, delay: delay);

  void schedulePush({
    Duration delay = SyncCoordinator.mutationDebounceDuration,
    SyncReason reason = SyncReason.localMutation,
  }) => _coordinator.schedulePush(delay: delay, reason: reason);

  Future<void> syncNow({
    bool forceFullSync = false,
    SyncReason reason = SyncReason.manual,
  }) => _coordinator.syncNow(forceFullSync: forceFullSync, reason: reason);
}
