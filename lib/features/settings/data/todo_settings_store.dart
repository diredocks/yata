import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/logging/app_logger.dart';
import '../../../core/utils.dart';
import '../../accounts/data/account_local_storage.dart';
import '../state/todo_settings_state.dart';
import 'todo_settings_specs.dart';

final _log = appLogFor('TodoSettingsStore');

/// Owns per-account user preferences in `SharedPreferences` (sync bookkeeping
/// lives in SQLite via `TodoRepository`).
///
/// It also derives the repository cache scope, so one prefs session cannot read
/// data cached by another.
class TodoSettingsStore {
  TodoSettingsStore(this._prefs, {this.accountId});

  static const String _sessionKey = 'yata._db_session_id';

  final SharedPreferences _prefs;
  final String? accountId;

  String get accountKey =>
      (accountId == null || accountId!.isEmpty) ? 'default' : accountId!;

  String get scopeKey {
    var session = _prefs.getString(_sessionKey);
    if (session == null || session.isEmpty) {
      session = generateUuidV4();
      unawaited(_prefs.setString(_sessionKey, session));
    }
    return '$session::$accountKey';
  }

  String _k(String suffix) {
    final id = accountId;
    if (id == null || id.isEmpty) {
      return 'yata.$suffix';
    }
    return '${AccountLocalStorage.accountKeyPrefix(id)}$suffix';
  }

  String get _selectedListIdKey => _k('selected_list_id');
  String get _lastEnteredListIdKey => _k('last_entered_list_id');
  String get _completedExpandedByListKey => _k('completed_expanded_by_list');
  String get _lastMyDayResetKey => _k('last_my_day_reset');
  String get _notificationPermissionPromptedKey =>
      _k('notification_permission_prompted');
  String get _reminderPermissionPromptedKey =>
      _k('reminder_permission_prompted');

  Future<void> _setOrRemoveString(String key, String? value) async {
    if (value == null || value.isEmpty) {
      await _prefs.remove(key);
    } else {
      await _prefs.setString(key, value);
    }
  }

  TodoSettingsState load() {
    var state = const TodoSettingsState();
    for (final spec in todoSettingSpecs) {
      state = spec.loadInto(state, _prefs, _k);
    }
    return state;
  }

  Future<void> saveDiff(TodoSettingsState prev, TodoSettingsState next) {
    final futures = <Future<void>>[
      for (final spec in todoSettingSpecs)
        if (spec.hasChanged(prev, next)) spec.saveState(next, _prefs, _k),
    ];
    if (futures.isEmpty) return Future<void>.value();
    if (futures.length == 1) return futures.single;
    return Future.wait(futures).then((_) {});
  }

  Future<void> persistSetting(PrefsWriter writer) => writer(_prefs, _k);

  String loadSelectedListId() =>
      _prefs.getString(_selectedListIdKey) ?? 'my_day';

  Future<void> saveSelectedListId(String listId) =>
      _prefs.setString(_selectedListIdKey, listId);

  String? loadLastEnteredListId() => _prefs.getString(_lastEnteredListIdKey);

  Future<void> saveLastEnteredListId(String? listId) =>
      _setOrRemoveString(_lastEnteredListIdKey, listId);

  Map<String, bool> loadCompletedExpandedByList() {
    final raw = _prefs.getString(_completedExpandedByListKey);
    if (raw == null) return const {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return {
        for (final entry in decoded.entries)
          if (entry.value is bool) entry.key: entry.value as bool,
      };
    } catch (error) {
      _log.warning('discarding unreadable $_completedExpandedByListKey', error);
      return const {};
    }
  }

  Future<void> saveCompletedExpandedByList(Map<String, bool> value) =>
      _setOrRemoveString(
        _completedExpandedByListKey,
        value.isEmpty ? null : jsonEncode(value),
      );

  String? loadLastMyDayResetDate() => _prefs.getString(_lastMyDayResetKey);

  Future<void> saveLastMyDayResetDate(String dateKey) =>
      _prefs.setString(_lastMyDayResetKey, dateKey);

  bool get notificationPermissionPrompted =>
      _prefs.getBool(_notificationPermissionPromptedKey) ?? false;

  Future<void> saveNotificationPermissionPrompted(bool value) =>
      _prefs.setBool(_notificationPermissionPromptedKey, value);

  bool get reminderPermissionPrompted =>
      _prefs.getBool(_reminderPermissionPromptedKey) ?? false;

  Future<void> saveReminderPermissionPrompted(bool value) =>
      _prefs.setBool(_reminderPermissionPromptedKey, value);
}
