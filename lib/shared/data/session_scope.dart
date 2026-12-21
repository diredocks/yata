import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:yata/core/utils.dart';

/// Shared account/session scoping for Drift [TodoRepository] and
/// SharedPreferences-backed stores.
class const SessionScope({
  required final String accountKey,
  required final String scopeKey,
}) {
  static const String _sessionKey = 'yata._db_session_id';
  static const String _accountPrefix = 'yata.acct.';

  static String accountKeyFor(String? accountId) =>
      (accountId == null || accountId.isEmpty) ? 'default' : accountId;

  static String prefsKeyPrefix(String accountId) =>
      '$_accountPrefix$accountId.';

  static SessionScope resolve(SharedPreferences prefs, {String? accountId}) {
    final accountKey = accountKeyFor(accountId);
    var session = prefs.getString(_sessionKey);
    if (session == null || session.isEmpty) {
      session = generateUuidV4();
      unawaited(prefs.setString(_sessionKey, session));
    }
    return SessionScope(
      accountKey: accountKey,
      scopeKey: '$session::$accountKey',
    );
  }
}
