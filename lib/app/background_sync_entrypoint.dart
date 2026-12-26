import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:yata/core/error/app_error.dart';
import 'package:yata/core/logging/app_logger.dart';
import 'package:yata/core/result/app_result.dart';
import 'package:yata/features/accounts/data/account_local_storage.dart';
import 'package:yata/features/accounts/state/session_providers.dart';
import 'package:yata/shared/data/preferences.dart';
import 'package:yata/features/todo/state/todo_provider.dart';
import 'package:yata/features/settings/state/todo_settings_provider.dart';
import 'package:yata/shared/data/db/todo_repository.dart';
import 'package:yata/features/settings/data/todo_settings_store.dart';
import 'package:yata/features/home_widget/state/home_widget_sync.dart';
import 'package:yata/shared/models/account.dart';
import 'package:yata/shared/models/default_lists.dart';
import 'package:yata/features/sync/data/background_sync_bridge.dart';
import 'package:yata/features/sync/data/microsoft/microsoft_todo_api.dart';
import 'package:yata/features/sync/data/microsoft/substrate_push_engine.dart';
import 'package:yata/features/sync/state/sync_provider.dart';
import 'package:yata/features/sync/data/sync_store.dart';
import 'package:yata/shared/data/db/todo_database.dart';

final _log = appLogFor('BackgroundEntrypoint');

typedef BackgroundPassOutcome = ({
  bool shouldRetry,
  bool hasPendingTransfers,
  bool didMutateDb,
});

/// Unified headless Dart entrypoint invoked by Android's `YataBackgroundEngineHost`
/// (shared across WorkManager sync jobs, attachment transfers, and home widget ops).
@pragma('vm:entry-point')
Future<void> yataBackgroundSyncEntrypoint() async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(kBackgroundSyncChannelName);
  const scheduler = PlatformBackgroundSyncScheduler();

  channel.setMethodCallHandler((call) async {
    if (call.method != 'runBackgroundSync') return null;
    final args = call.arguments as Map<Object?, Object?>? ?? const {};
    final laneName =
        args['lane'] as String? ?? BackgroundSyncLane.metadata.name;
    final reason = args['reason'] as String? ?? 'background';
    final outcome = await _runHeadlessSyncPass(
      laneName: laneName,
      reason: reason,
    );
    await scheduler.notifyBackgroundRunCompleted(
      lane: laneName,
      shouldRetry: outcome.shouldRetry,
      hasPendingTransfers: outcome.hasPendingTransfers,
    );
    return null;
  });

  await guardAsyncUnit(
    () => channel.invokeMethod<void>('backgroundEngineReady'),
    operation: 'backgroundEngineReady',
  );
}

/// Pushes pending outbox operations directly for the requested [lane] and
/// persists committed results to SQLite without intermediate SyncJob records.
Future<BackgroundPassOutcome> runBackgroundOutboxPass({
  required TodoRepository repository,
  required TodoSettingsStore settings,
  required MicrosoftTodoApi todoApi,
  required BackgroundSyncLane? lane,
  required String reason,
  void Function(BackgroundDbChangedEvent event)? onDbChanged,
}) async {
  final laneFilter = lane == BackgroundSyncLane.transfer
      ? PushLaneFilter.attachmentsOnly
      : PushLaneFilter.metadataOnly;
  final wantAttachments = laneFilter == PushLaneFilter.attachmentsOnly;
  final hasMatchingOps = repository.outbox.ops.any(
    (op) => op.isAttachmentUpload == wantAttachments,
  );
  if (!hasMatchingOps) {
    final hasPendingTransfers =
        lane != BackgroundSyncLane.transfer &&
        repository.outbox.ops.any((op) => op.isAttachmentUpload);
    return (
      shouldRetry: false,
      hasPendingTransfers: hasPendingTransfers,
      didMutateDb: false,
    );
  }

  final store = SyncStore(repository: repository, settings: settings);
  var didCommitAny = false;
  final snapshot = _buildSnapshotState(repository, settings);
  final result = await SubstratePushEngine(todoApi).pushOutbox(
    readState: () => snapshot.state,
    readSettings: () => snapshot.settings,
    outbox: repository.outbox,
    nowUtc: DateTime.now().toUtc(),
    onItemCommitted: (itemOutcome) async {
      didCommitAny |= itemOutcome.didWork;
      await store.commitPushHeadless(itemOutcome);
    },
    laneFilter: laneFilter,
    reason: reason,
  );

  return result.fold(
    (outcome) {
      final didMutateDb = outcome.didWork || didCommitAny;
      if (didMutateDb) {
        (onDbChanged ?? BackgroundWorkerEventBus.emit)(
          BackgroundDbChangedEvent(
            accountKey: repository.accountKey,
            lane: lane,
            reason: reason,
          ),
        );
      }
      final hasPendingTransfers = repository.outbox.ops.any(
        (op) => op.isAttachmentUpload,
      );
      _log.info(
        'Headless outbox push lane=${lane?.name ?? 'all'} reason=$reason '
        'didWork=$didMutateDb pendingTransfers=$hasPendingTransfers',
      );
      return (
        shouldRetry: false,
        hasPendingTransfers: hasPendingTransfers,
        didMutateDb: didMutateDb,
      );
    },
    (error) {
      if (didCommitAny) {
        (onDbChanged ?? BackgroundWorkerEventBus.emit)(
          BackgroundDbChangedEvent(
            accountKey: repository.accountKey,
            lane: lane,
            reason: reason,
          ),
        );
      }
      _log.warning(
        'Headless outbox push failed lane=${lane?.name ?? 'all'} '
        'reason=$reason: ${error.describe()}',
      );
      final hasPendingTransfers =
          lane != BackgroundSyncLane.transfer &&
          repository.outbox.ops.any((op) => op.isAttachmentUpload);
      return (
        shouldRetry: error.isRetryable,
        hasPendingTransfers: hasPendingTransfers,
        didMutateDb: didCommitAny,
      );
    },
  );
}

Future<({bool shouldRetry, bool hasPendingTransfers})> _runHeadlessSyncPass({
  required String laneName,
  required String reason,
}) async {
  var shouldRetry = false;
  var hasPendingTransfers = false;
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  final snapshot = AccountLocalStorage(prefs).load();
  final active = snapshot.accounts.firstWhereOrNull(
    (a) => a.id == snapshot.activeAccountId,
  );
  if (active == null) {
    return (shouldRetry: false, hasPendingTransfers: false);
  }

  final database = TodoDatabase();
  try {
    final settings = TodoSettingsStore(prefs, accountId: active.id);
    final repo = TodoRepository.forSession(database, settings);
    final preloaded = await repo.preload();
    if (preloaded.isError()) {
      _log.warning(
        'Aborting headless pass lane=$laneName reason=$reason: preload failed',
      );
      return (shouldRetry: true, hasPendingTransfers: false);
    }

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        todoDatabaseProvider.overrideWithValue(database),
        todoRepositoryProvider.overrideWithValue(repo),
        realtimeSyncEnabledProvider.overrideWithValue(false),
        periodicSyncEnabledProvider.overrideWithValue(false),
        startupSyncEnabledProvider.overrideWithValue(false),
      ],
    );
    try {
      if (laneName == 'widget') {
        return await _runWidgetPass(
          container: container,
          prefs: prefs,
          repository: repo,
          activeAccount: active,
          reason: reason,
        );
      }

      if (active is! MicrosoftAccount) {
        return (shouldRetry: false, hasPendingTransfers: false);
      }

      final targetLane = BackgroundSyncLane.values.firstWhereOrNull(
        (lane) => lane.name == laneName,
      );
      final outcome = await runBackgroundOutboxPass(
        repository: repo,
        settings: settings,
        todoApi: container.read(microsoftTodoApiProvider),
        lane: targetLane,
        reason: reason,
      );
      shouldRetry = outcome.shouldRetry;
      hasPendingTransfers = outcome.hasPendingTransfers;
    } finally {
      container.dispose();
    }
  } finally {
    await guardAsyncUnit(database.close, operation: 'closeHeadlessTodoDatabase');
  }
  return (shouldRetry: shouldRetry, hasPendingTransfers: hasPendingTransfers);
}

({TodoState state, TodoSettings settings}) _buildSnapshotState(
  TodoRepository repository,
  TodoSettingsStore settings,
) {
  return (
    state: TodoState(
      lists: normalizeSmartLists(repository.readCachedLists()),
      groups: repository.readCachedGroups(),
      tasks: repository.readCachedTasks(),
      selectedListId: settings.loadSelectedListId(),
      completedExpandedByList: settings.loadCompletedExpandedByList(),
    ),
    settings: settings.load(),
  );
}

Future<({bool shouldRetry, bool hasPendingTransfers})> _runWidgetPass({
  required ProviderContainer container,
  required SharedPreferences prefs,
  required TodoRepository repository,
  required Account activeAccount,
  required String reason,
}) async {
  final strings = await HomeWidgetService.resolveSystemStrings();
  final result = await container
      .read(widgetEventProcessorProvider)
      .process(
        strings: strings,
        isBackground: true,
        isAppForeground: false,
        reason: reason,
      );
  if (result.didMutate || result.didSync) {
    await prefs.setInt(
      kWidgetLastMutationMsKey,
      DateTime.now().millisecondsSinceEpoch,
    );
    BackgroundWorkerEventBus.emit(
      BackgroundDbChangedEvent(
        accountKey: activeAccount.id,
        lane: BackgroundSyncLane.metadata,
        reason: 'widget_$reason',
      ),
    );
  }
  var hasPendingTransfers = false;
  if (activeAccount is MicrosoftAccount) {
    final ops = repository.outbox.ops;
    final hasPendingMetadata = ops.any((op) => !op.isAttachmentUpload);
    hasPendingTransfers = ops.any((op) => op.isAttachmentUpload);
    if (hasPendingMetadata) {
      await container
          .read(backgroundSyncSchedulerProvider)
          .enqueueSync(
            lane: BackgroundSyncLane.metadata,
            reason: 'widget_pending_outbox',
            requiresNetwork: true,
            expedited: true,
          );
    }
  }
  return (shouldRetry: false, hasPendingTransfers: hasPendingTransfers);
}
