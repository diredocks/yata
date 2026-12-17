import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:yata/features/accounts/state/account_provider.dart';
import 'package:yata/shared/data/db/todo_repository.dart';
import 'package:yata/shared/data/preferences.dart';
import 'package:yata/shared/data/session_scope.dart';

part 'session_providers.g.dart';

@Riverpod(keepAlive: true)
SessionScope sessionScope(Ref ref) {
  return SessionScope.resolve(
    ref.watch(sharedPreferencesProvider),
    accountId: ref.watch(accountProvider.select((s) => s.activeAccountId)),
  );
}

@Riverpod(keepAlive: true)
TodoRepository todoRepository(Ref ref) {
  return TodoRepository.forSession(
    ref.watch(todoDatabaseProvider),
    ref.watch(sessionScopeProvider),
  );
}
