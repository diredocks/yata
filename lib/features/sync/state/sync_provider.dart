import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:result_dart/result_dart.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:yata/core/error/app_error.dart';
import 'package:yata/features/accounts/state/account_provider.dart';
import 'package:yata/features/accounts/state/session_providers.dart';
import 'package:yata/features/sync/data/background_sync_bridge.dart';
import 'package:yata/features/sync/data/microsoft/microsoft_todo_api.dart';
import 'package:yata/features/sync/data/sync_dispatcher.dart';
import 'package:yata/features/sync/state/outbox_mutation_version_provider.dart';
import 'package:yata/features/sync/state/sync_coordinator.dart';
import 'package:yata/shared/models/account.dart';

export 'package:yata/features/sync/state/sync_coordinator.dart'
    show SyncState, SyncStatus;

part 'sync_provider.g.dart';

@Riverpod(keepAlive: true)
MicrosoftTodoApi microsoftTodoApi(Ref ref) {
  final authClient = ref.watch(microsoftAuthClientProvider);
  final tokenStorage = ref.watch(authTokenStorageProvider);
  final repository = ref.watch(todoRepositoryProvider);
  final sessionIdentity = ref.watch(
    accountProvider.select((s) {
      final active = s.activeAccount;
      return active is MicrosoftAccount
          ? (id: active.id, microsoftUserId: active.microsoftUserId)
          : null;
    }),
  );
  return HttpMicrosoftTodoApi(
    contextResolver: ({bool forceRefreshToken = false}) async {
      final liveAccount = ref.mounted
          ? ref.read(accountProvider).activeAccount
          : null;
      if (sessionIdentity == null || liveAccount is! MicrosoftAccount) {
        return const Failure(
          AppError.auth(
            message: 'No active Microsoft account',
            requiresReauth: true,
          ),
        );
      }
      return resolveSubstrateContext(
        authClient: authClient,
        tokenStorage: tokenStorage,
        account: liveAccount,
        repository: repository,
        forceRefreshToken: forceRefreshToken,
      );
    },
  );
}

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
class SyncNotifier() extends _$SyncNotifier {
  SyncCoordinator? _coordinator;

  @override
  SyncState build() {
    final realtimeEnabled = ref.watch(realtimeSyncEnabledProvider);
    final periodicEnabled = ref.watch(periodicSyncEnabledProvider);
    final startupEnabled = ref.watch(startupSyncEnabledProvider);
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

    if (microsoftAccount == null) {
      _coordinator = null;
      return const SyncState();
    }

    final coordinator = SyncCoordinator(
      ref: ref,
      repository: ref.watch(todoRepositoryProvider),
      todoApi: ref.watch(microsoftTodoApiProvider),
      backgroundScheduler: ref.watch(backgroundSyncSchedulerProvider),
      authClient: ref.watch(microsoftAuthClientProvider),
      tokenStorage: ref.watch(authTokenStorageProvider),
      realtimeEnabled: realtimeEnabled,
      periodicEnabled: periodicEnabled,
      startupSyncEnabled: startupEnabled,
      onStateChanged: (next) {
        if (ref.mounted) state = next;
      },
    );
    _coordinator = coordinator;
    ref.onDispose(coordinator.dispose);

    ref.listen<int>(outboxMutationVersionProvider, (prev, next) {
      if (prev != null && next > prev) {
        schedulePush();
      }
    });

    return coordinator.startSession(microsoftAccount);
  }

  void onAppPaused() => _coordinator?.onAppPaused();

  void onAppResumed() => _coordinator?.onAppResumed();

  Future<void> refresh({SyncReason reason = SyncReason.manual}) =>
      _coordinator?.refresh(reason: reason) ?? Future<void>.value();

  void syncOnSessionStart({bool accountChanged = false}) =>
      _coordinator?.syncOnSessionStart(accountChanged: accountChanged);

  void scheduleDebouncedSync({
    Duration delay = SyncCoordinator.debounceDuration,
    bool forceFullSync = false,
    SyncReason reason = SyncReason.debounced,
  }) => _coordinator?.scheduleDebouncedSync(
    delay: delay,
    forceFullSync: forceFullSync,
    reason: reason,
  );

  void schedulePull(
    PullCommand command, {
    Duration delay = SyncCoordinator.debounceDuration,
  }) => _coordinator?.schedulePull(command, delay: delay);

  void schedulePush({
    Duration delay = SyncCoordinator.mutationDebounceDuration,
    SyncReason reason = SyncReason.localMutation,
  }) => _coordinator?.schedulePush(delay: delay, reason: reason);

  Future<void> syncNow({
    bool forceFullSync = false,
    SyncReason reason = SyncReason.manual,
  }) =>
      _coordinator?.syncNow(forceFullSync: forceFullSync, reason: reason) ??
      Future<void>.value();
}
