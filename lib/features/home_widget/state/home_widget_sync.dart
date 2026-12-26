import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yata/core/result/app_result.dart';
import 'package:yata/features/accounts/data/account_local_storage.dart';
import 'package:yata/features/accounts/state/account_provider.dart';
import 'package:yata/features/accounts/state/session_providers.dart';
import 'package:yata/features/home_widget/data/home_widget_service.dart';
import 'package:yata/features/home_widget/state/home_widget_event_processor.dart';
import 'package:yata/features/settings/state/todo_settings_provider.dart';
import 'package:yata/features/todo/state/todo_provider.dart';
import 'package:yata/shared/data/preferences.dart';
import 'package:yata/shared/models/account.dart';

export 'package:yata/features/home_widget/data/home_widget_service.dart';
export 'package:yata/features/home_widget/state/home_widget_event_processor.dart';

part 'home_widget_sync.g.dart';

@Riverpod(keepAlive: true)
WidgetEventProcessor widgetEventProcessor(Ref ref) {
  return WidgetEventProcessor(
    ref: ref,
    widgetService: ref.watch(homeWidgetServiceProvider),
  );
}

@Riverpod(keepAlive: true)
HomeWidgetSyncController homeWidgetSync(Ref ref) {
  final controller = HomeWidgetSyncController(
    ref: ref,
    prefs: ref.watch(sharedPreferencesProvider),
    service: ref.watch(homeWidgetServiceProvider),
    eventProcessor: ref.watch(widgetEventProcessorProvider),
  );
  ref.onDispose(controller.dispose);
  return controller;
}

/// Keeps the home widget aligned with active account and task mutations.
@Riverpod(keepAlive: true)
class HomeWidgetAutoSyncNotifier() extends _$HomeWidgetAutoSyncNotifier {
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
      controller.handleSignedIn(account.id!);
    });
  }
}

/// Coordinates app-side home widget synchronization, lifecycle, and click URIs.
class HomeWidgetSyncController({
  required final Ref _ref,
  required final SharedPreferences _prefs,
  required final HomeWidgetService _service,
  required final WidgetEventProcessor _eventProcessor,
}) with WidgetsBindingObserver {
  this
    : _lastKnownMutationMs = _prefs.getInt(kWidgetLastMutationMsKey) ?? 0,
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

  final StreamController<HomeWidgetAction> _actionsController =
      StreamController<HomeWidgetAction>.broadcast();

  StreamSubscription<String>? _syncRequestSub;
  StreamSubscription<Uri?>? _clickSub;
  Future<void> _syncChain = Future<void>.value();
  int _lastKnownMutationMs;
  bool _isAppForeground;
  HomeWidgetStrings _strings;
  String? _activeAccountId;
  bool _disposed = false;

  Stream<HomeWidgetAction> get actions => _actionsController.stream;

  void handleSignedOut() {
    _activeAccountId = null;
    unawaited(_service.clearWidgetData());
  }

  void handleSignedIn(String accountId) {
    final wasSignedIn = _activeAccountId != null;
    final changed = _activeAccountId != accountId;
    _activeAccountId = accountId;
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
        await _reloadProvidersAfterBackgroundMutation();
        if (_disposed) return;
      }

      await _eventProcessor.process(
        strings: _strings,
        isBackground: false,
        isAppForeground: _isAppForeground,
        isActive: () => !_disposed,
        reason: reason,
      );
      if (_disposed) return;

      if (reason == 'resume') {
        pushCurrentState();
      }
    });
  }

  Future<void> _reloadProvidersAfterBackgroundMutation() async {
    if (!_ref.mounted) return;
    final persisted = AccountLocalStorage(_prefs).load();
    final current = _ref.read(accountProvider);
    final accountsChanged =
        persisted.activeAccountId != current.activeAccountId ||
        !const ListEquality<Account>().equals(
          persisted.accounts,
          current.accounts,
        );
    if (accountsChanged) {
      _ref.invalidate(accountProvider);
    }
    if (_ref.read(accountProvider).activeAccount != null) {
      final reloaded = await _ref.read(todoRepositoryProvider).preload();
      if (!_ref.mounted || reloaded.isError()) return;
      _ref.invalidate(todoProvider);
      _ref.invalidate(todoSettingsProvider);
    }
  }

  void syncState(
    TodoState state, {
    TodoSettings? settings,
    bool force = false,
  }) {
    if (_disposed) return;
    final account = _ref.read(accountProvider).activeAccount;
    if (account == null) {
      unawaited(_service.clearWidgetData());
      return;
    }
    unawaited(
      _service.syncWithState(
        state,
        settings: settings ?? _ref.read(todoSettingsProvider),
        accountId: account.id,
        strings: _strings,
        force: force,
      ),
    );
  }

  void pushCurrentState({bool force = false}) {
    if (_disposed) return;
    if (_ref.read(accountProvider).activeAccount == null) {
      unawaited(_service.clearWidgetData());
      return;
    }
    syncState(
      _ref.read(todoProvider),
      settings: _ref.read(todoSettingsProvider),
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
