import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:yata/core/result/app_result.dart';
import 'package:yata/features/accounts/state/account_provider.dart';
import 'package:yata/features/accounts/state/session_providers.dart';
import 'package:yata/features/todo/state/todo_provider.dart';
import 'package:yata/features/settings/state/todo_settings_provider.dart';
import 'package:yata/shared/models/account.dart';
import 'package:yata/features/sync/data/sync_dispatcher.dart';
import 'package:yata/features/sync/state/sync_provider.dart';
import 'package:yata/features/home_widget/data/home_widget_service.dart';

@immutable
class const WidgetEventProcessResult({
  final bool didMutate = false,
  final bool didSync = false,
}) {}

class const WidgetEventProcessor({
  required final Ref _ref,
  required final HomeWidgetService _widgetService,
}) {
  Future<WidgetEventProcessResult> process({
    required HomeWidgetStrings strings,
    required bool isBackground,
    bool isAppForeground = true,
    bool Function()? isActive,
    String reason = '',
  }) {
    return _WidgetEventRun(
      ref: _ref,
      widgetService: _widgetService,
      strings: strings,
      isBackground: isBackground,
      isAppForeground: isAppForeground,
      isActive: isActive,
    ).process(reason: reason);
  }
}

class _WidgetEventRun({
  required final Ref _ref,
  required final HomeWidgetService _widgetService,
  required final HomeWidgetStrings _strings,
  required final bool _isBackground,
  required final bool _isAppForeground,
  final bool Function()? _isActive,
}) {
  static const Duration _refreshSyncTimeout = Duration(seconds: 20);
  static const Duration _bgMutationSyncTimeout = Duration(seconds: 15);
  static const int _maxDrainPasses = 5;

  bool _didMutate = false;
  bool _passDidMutate = false;
  bool _didSync = false;
  int _highestAckedOpId = 0;

  bool get _active => _isActive == null || _isActive();

  WidgetEventProcessResult get _result =>
      WidgetEventProcessResult(didMutate: _didMutate, didSync: _didSync);

  Future<WidgetEventProcessResult> process({String reason = ''}) async {
    if (!_active) return const WidgetEventProcessResult();

    for (var pass = 0; pass < _maxDrainPasses; pass++) {
      final prevAckedOpId = max(
        _highestAckedOpId,
        await _widgetService.readAckedOpId() ?? 0,
      );
      final pendingOps = await _readUnackedOps(prevAckedOpId);
      final refreshRequested = await _widgetService.readRefreshRequested();
      if (!_active) return _result;

      if (pass > 0 && pendingOps.isEmpty && !refreshRequested) {
        break;
      }

      final activeAccountId = _ref.read(accountProvider).activeAccount?.id;
      if (activeAccountId == null) {
        await _widgetService.clearWidgetData();
        return _result;
      }

      _passDidMutate = false;
      _highestAckedOpId = _applyOps(pendingOps, activeAccountId, prevAckedOpId);
      _didMutate = _didMutate || _passDidMutate;
      if (_passDidMutate) {
        await _ref.read(todoRepositoryProvider).flushPendingWrites();
        if (!_active) return _result;
      }

      final shouldPushForDateRollover = pass == 0 && reason == 'date_rollover';
      final didWork =
          _passDidMutate ||
          refreshRequested ||
          _highestAckedOpId > prevAckedOpId ||
          shouldPushForDateRollover;
      if (!didWork) break;

      if (refreshRequested) {
        await _handleRefreshRequest();
      } else {
        if (_highestAckedOpId > prevAckedOpId || shouldPushForDateRollover) {
          await _pushSnapshot(force: true);
        }
        await _handlePostMutationSync(didMutate: _passDidMutate);
      }
    }

    return _result;
  }

  Future<List<WidgetPendingOp>> _readUnackedOps(int ackedOpId) async {
    final raw = await _widgetService.readPendingOpsRaw();
    if (raw == null || raw.isEmpty) return const [];
    final decoded = guardSync<List<WidgetPendingOp>>(() {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map<Object?, Object?>>()
          .map(WidgetPendingOp.fromMap)
          .nonNulls
          .where((op) => op.opId > ackedOpId)
          .sortedBy((op) => op.opId);
    }, operation: 'decodeWidgetPendingOps');
    return decoded.getOrElse((_) => const []);
  }

  int _applyOps(
    List<WidgetPendingOp> ops,
    String activeAccountId,
    int prevAckedOpId,
  ) {
    var maxOpId = prevAckedOpId;
    for (final op in ops) {
      maxOpId = max(maxOpId, op.opId);
      if (op.accountId != null &&
          op.accountId!.isNotEmpty &&
          op.accountId != activeAccountId) {
        continue;
      }
      _applySingleOp(op);
    }
    return maxOpId;
  }

  void _applySingleOp(WidgetPendingOp op) {
    final target = _ref
        .read(todoProvider)
        .tasks
        .firstWhereOrNull((t) => t.id == op.taskId);
    if (target == null) return;

    switch (op.type) {
      case WidgetPendingOpType.toggleComplete
          when target.isCompleted != op.value:
        _ref
            .read(todoProvider.notifier)
            .setTaskCompleted(op.taskId, completed: op.value);
        _passDidMutate = true;
      case WidgetPendingOpType.toggleImportant
          when target.isImportant != op.value:
        _ref.read(todoProvider.notifier).toggleTaskImportant(op.taskId);
        _passDidMutate = true;
      case WidgetPendingOpType.toggleComplete ||
          WidgetPendingOpType.toggleImportant:
        break;
    }
  }

  Future<void> _handleRefreshRequest() async {
    await _widgetService.clearRefreshRequested();
    if (!_active) return;
    try {
      final synced = await _runBoundedSync(
        _refreshSyncTimeout,
        'widgetRefreshSync',
      );
      _didSync = _didSync || synced;
    } finally {
      if (_active) {
        await _flushAndPushSnapshot(clearRefreshing: true);
      }
    }
  }

  Future<void> _handlePostMutationSync({required bool didMutate}) async {
    if (!didMutate || !_active) return;
    if (!_isBackground) {
      if (!_isAppForeground) {
        _ref
            .read(syncProvider.notifier)
            .scheduleDebouncedSync(delay: const Duration(milliseconds: 400));
      }
      return;
    }

    final activeAccount = _ref.read(accountProvider).activeAccount;
    if (activeAccount is! MicrosoftAccount) return;

    final synced = await _runBoundedSync(
      _bgMutationSyncTimeout,
      'widgetBackgroundSync',
    );
    _didSync = _didSync || synced;
    if (_active) {
      await _flushAndPushSnapshot();
    }
  }

  Future<bool> _runBoundedSync(Duration timeout, String operation) async {
    var timedOut = false;
    final result = await guardAsyncUnit(
      () => _ref
          .read(syncProvider.notifier)
          .syncNow(reason: SyncReason.homeWidget)
          .timeout(
            timeout,
            onTimeout: () {
              timedOut = true;
            },
          ),
      operation: operation,
    );
    return result.isSuccess() && !timedOut;
  }

  Future<void> _flushAndPushSnapshot({bool clearRefreshing = false}) async {
    await _ref.read(todoRepositoryProvider).flushPendingWrites();
    if (!_active) return;
    if (_ref.read(accountProvider).activeAccount?.id == null) {
      await _widgetService.clearWidgetData();
      return;
    }
    await _pushSnapshot(clearRefreshing: clearRefreshing, force: true);
  }

  Future<void> _pushSnapshot({
    bool clearRefreshing = false,
    bool force = false,
  }) {
    final account = _ref.read(accountProvider).activeAccount;
    return _widgetService.syncWithState(
      _ref.read(todoProvider),
      settings: _ref.read(todoSettingsProvider),
      accountId: account?.id,
      strings: _strings,
      ackedOpId: _highestAckedOpId,
      clearRefreshing: clearRefreshing,
      force: force,
    );
  }
}
