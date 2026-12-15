import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/result/app_result.dart';
import '../data/account/account_provider.dart';
import '../data/db/todo_repository.dart';
import '../data/preferences.dart';
import '../data/state/todo_provider.dart';
import '../data/state/todo_settings_provider.dart';
import '../models/account.dart';
import '../sync/sync_dispatcher.dart';
import '../sync/sync_provider.dart';
import 'home_widget_service.dart';

export 'home_widget_service.dart';

part 'home_widget_sync.g.dart';

/// Host callbacks decoupling [HomeWidgetSyncController] from Riverpod.
class HomeWidgetSyncHost {
  const HomeWidgetSyncHost({
    required this.readActiveAccount,
    required this.readTodoState,
    required this.readTodoSettings,
    required this.readRepository,
    required this.reloadProvidersAfterBackgroundMutation,
    required this.setTaskCompleted,
    required this.toggleTaskImportant,
    required this.runCloudSync,
    required this.scheduleBackgroundedAppCloudSync,
  });

  final Account? Function() readActiveAccount;
  final TodoState Function() readTodoState;
  final TodoSettingsState Function() readTodoSettings;
  final TodoRepository Function() readRepository;
  final Future<void> Function() reloadProvidersAfterBackgroundMutation;
  final void Function(String taskId, {required bool completed})
  setTaskCompleted;
  final void Function(String taskId) toggleTaskImportant;
  final Future<void> Function() runCloudSync;
  final VoidCallback scheduleBackgroundedAppCloudSync;
}

@Riverpod(keepAlive: true)
HomeWidgetSyncController homeWidgetSync(Ref ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  final service = ref.watch(homeWidgetServiceProvider);
  final controller = HomeWidgetSyncController(
    prefs: prefs,
    service: service,
    host: HomeWidgetSyncHost(
      readActiveAccount: () => ref.read(accountProvider).activeAccount,
      readTodoState: () => ref.read(todoProvider),
      readTodoSettings: () => ref.read(todoSettingsProvider),
      readRepository: () => ref.read(todoRepositoryProvider),
      reloadProvidersAfterBackgroundMutation: () async {
        if (!ref.mounted) return;
        ref.invalidate(accountProvider);
        if (ref.read(accountProvider).activeAccount != null) {
          await ref.read(todoRepositoryProvider).preload();
          if (!ref.mounted) return;
          ref.invalidate(todoProvider);
          ref.invalidate(todoSettingsProvider);
        }
      },
      setTaskCompleted: (taskId, {required completed}) => ref
          .read(todoProvider.notifier)
          .setTaskCompleted(taskId, completed: completed),
      toggleTaskImportant: (taskId) =>
          ref.read(todoProvider.notifier).toggleTaskImportant(taskId),
      runCloudSync: () => ref
          .read(syncProvider.notifier)
          .syncNow(reason: SyncReason.homeWidget),
      scheduleBackgroundedAppCloudSync: () => ref
          .read(syncProvider.notifier)
          .scheduleDebouncedSync(delay: const Duration(milliseconds: 400)),
    ),
  );
  ref.onDispose(controller.dispose);
  return controller;
}

/// Keeps the home widget aligned with active account and task mutations.
@Riverpod(keepAlive: true)
class HomeWidgetAutoSyncNotifier extends _$HomeWidgetAutoSyncNotifier {
  @override
  void build() {
    final controller = ref.watch(homeWidgetSyncProvider);
    final account = ref.watch(
      accountProvider.select(
        (s) => (id: s.activeAccount?.id, name: s.activeAccount?.displayName),
      ),
    );
    if (account.id == null) {
      Future.microtask(() {
        if (!ref.mounted) return;
        controller.handleSignedOut();
      });
      return;
    }

    void syncLatest() {
      controller.syncState(
        ref.read(todoProvider),
        settings: ref.read(todoSettingsProvider),
      );
    }

    ref.listen(
      todoProvider.select((s) => (lists: s.lists, tasks: s.tasks)),
      (_, _) => syncLatest(),
    );
    ref.listen(
      todoSettingsProvider.select(
        (s) => (
          showDueTodayInMyDay: s.showDueTodayInMyDay,
          startOfWeek: s.startOfWeek,
          plannedDueDateFilter: s.plannedDueDateFilter,
          moveStarredTasksToTop: s.moveStarredTasksToTop,
        ),
      ),
      (_, _) => syncLatest(),
    );

    Future.microtask(() {
      if (!ref.mounted) return;
      controller.handleSignedIn(account.id!, account.name ?? '');
    });
  }
}

/// Coordinates app-side home widget synchronization, lifecycle, and click URIs.
class HomeWidgetSyncController with WidgetsBindingObserver {
  HomeWidgetSyncController({
    required SharedPreferences prefs,
    required this._service,
    required this._host,
  }) : _prefs = prefs,
       _lastKnownMutationMs = prefs.getInt(kWidgetLastMutationMsKey) ?? 0,
       _isAppForeground =
           WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused,
       _strings = HomeWidgetStrings.fromLocales(
         PlatformDispatcher.instance.locales,
       ) {
    WidgetsBinding.instance.addObserver(this);
    _syncRequestSub = _service.widgetSyncRequests.listen((reason) {
      unawaited(syncFromWidget(reason: reason));
    });
    _clickSub = _service.widgetClicked.listen((uri) {
      if (uri != null) {
        unawaited(_handleClickedUri(uri));
      }
    });
  }

  final SharedPreferences _prefs;
  final HomeWidgetService _service;
  final HomeWidgetSyncHost _host;
  final StreamController<HomeWidgetAction> _actionsController =
      StreamController<HomeWidgetAction>.broadcast();

  StreamSubscription<String>? _syncRequestSub;
  StreamSubscription<Uri?>? _clickSub;
  Future<void> _syncChain = Future<void>.value();
  int _lastKnownMutationMs;
  bool _isAppForeground;
  HomeWidgetStrings _strings;
  String? _activeAccountId;
  String? _activeAccountName;
  bool _disposed = false;

  Stream<HomeWidgetAction> get actions => _actionsController.stream;

  void handleSignedOut() {
    _activeAccountId = null;
    _activeAccountName = null;
    unawaited(_service.clearWidgetData());
  }

  void handleSignedIn(String accountId, String accountName) {
    final wasSignedIn = _activeAccountId != null;
    final changed =
        _activeAccountId != accountId || _activeAccountName != accountName;
    _activeAccountId = accountId;
    _activeAccountName = accountName;
    if (wasSignedIn && changed) {
      pushCurrentState(force: true);
    }
  }

  Future<HomeWidgetAction?> bootstrap() async {
    HomeWidgetAction? action;
    await guardAsyncUnit(() async {
      _strings = await HomeWidgetService.resolveSystemStrings();
      if (_disposed) return;
      await syncFromWidget(reason: 'startup');
      if (_disposed) return;
      pushCurrentState(force: true);
      final uri = await _service.consumeInitialLaunchUri();
      if (_disposed) return;
      action = HomeWidgetAction.fromUri(uri);
    }, operation: 'homeWidgetBootstrap');
    return action;
  }

  Future<void> syncFromWidget({required String reason}) {
    return _enqueue(() async {
      if (_disposed) return;
      await _prefs.reload();
      if (_disposed) return;

      final latestMs = _prefs.getInt(kWidgetLastMutationMsKey) ?? 0;
      if (latestMs > _lastKnownMutationMs) {
        _lastKnownMutationMs = latestMs;
        await _host.reloadProvidersAfterBackgroundMutation();
        if (_disposed) return;
      }

      await WidgetEventProcessor(
        widgetService: _service,
        host: WidgetEventHost(
          readActiveAccount: _host.readActiveAccount,
          readTodoState: _host.readTodoState,
          readTodoSettings: _host.readTodoSettings,
          readRepository: _host.readRepository,
          setTaskCompleted: _host.setTaskCompleted,
          toggleTaskImportant: _host.toggleTaskImportant,
          runCloudSync: _host.runCloudSync,
          scheduleBackgroundedAppCloudSync:
              _host.scheduleBackgroundedAppCloudSync,
        ),
        strings: _strings,
        isBackground: false,
        isAppForeground: _isAppForeground,
        isActive: () => !_disposed,
      ).process(reason: reason);
      if (_disposed) return;

      if (reason == 'resume') {
        pushCurrentState();
      }
    });
  }

  void syncState(
    TodoState state, {
    TodoSettingsState? settings,
    bool force = false,
  }) {
    if (_disposed) return;
    final account = _host.readActiveAccount();
    if (account == null) {
      unawaited(_service.clearWidgetData());
      return;
    }
    unawaited(
      _service.syncWithState(
        state,
        settings: settings ?? _host.readTodoSettings(),
        accountId: account.id,
        accountName: account.displayName,
        strings: _strings,
        force: force,
      ),
    );
  }

  void pushCurrentState({bool force = false}) {
    if (_disposed) return;
    if (_host.readActiveAccount() == null) {
      unawaited(_service.clearWidgetData());
      return;
    }
    syncState(
      _host.readTodoState(),
      settings: _host.readTodoSettings(),
      force: force,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isAppForeground = true;
    } else if (state == AppLifecycleState.paused) {
      _isAppForeground = false;
    }
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    unawaited(_refreshStringsAndPush(locales));
  }

  Future<void> _refreshStringsAndPush(List<Locale>? locales) {
    return guardAsyncUnit(() async {
      _strings = await HomeWidgetService.resolveSystemStrings(locales: locales);
      if (_disposed) return;
      pushCurrentState();
    }, operation: 'homeWidgetRefreshStrings');
  }

  Future<void> _handleClickedUri(Uri uri) {
    return guardAsyncUnit(() async {
      await syncFromWidget(reason: 'click');
      if (_disposed) return;
      final action = HomeWidgetAction.fromUri(uri);
      if (action != null && !_actionsController.isClosed) {
        _actionsController.add(action);
      }
    }, operation: 'homeWidgetHandleClick');
  }

  Future<void> _enqueue(
    Future<void> Function() task, {
    String operation = 'homeWidgetSync',
  }) {
    final next = _syncChain.then(
      (_) => guardAsyncUnit(task, operation: operation),
    );
    _syncChain = next.then((_) {});
    return _syncChain;
  }

  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_syncRequestSub?.cancel());
    unawaited(_clickSub?.cancel());
    unawaited(_actionsController.close());
  }
}
