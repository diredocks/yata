import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:result_dart/result_dart.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'auth/browser_launcher.dart';
import 'auth/microsoft_auth_service.dart';
import 'auth/msa_webview_launcher.dart';
import '../../../core/error/app_error.dart';
import '../../../core/utils.dart';
import 'account_local_storage.dart';
import '../../../shared/data/attachments/attachment_storage.dart';
import '../../../shared/data/preferences.dart';
import '../../tasks/state/todo_provider.dart';
import '../../../shared/data/db/todo_repository.dart';
import '../../../shared/models/account.dart';
import '../../sync/microsoft/microsoft_todo_api.dart';

part 'account_provider.freezed.dart';
part 'account_provider.g.dart';

typedef ExternalUrlLauncher = Future<bool> Function(String url);

@Riverpod(keepAlive: true)
AccountLocalStorage accountLocalStorage(Ref ref) {
  return AccountLocalStorage(ref.watch(sharedPreferencesProvider));
}

@Riverpod(keepAlive: true)
AuthTokenStorage authTokenStorage(Ref ref) {
  return AuthTokenStorage(ref.watch(sharedPreferencesProvider));
}

@Riverpod(keepAlive: true)
MicrosoftAuthClient microsoftAuthClient(Ref ref) {
  return HttpMicrosoftAuthClient();
}

@Riverpod(keepAlive: true)
MsaInteractiveSignInClient msaInteractiveSignIn(Ref ref) {
  return PlatformMsaInteractiveSignInClient();
}

@Riverpod(keepAlive: true)
ExternalUrlLauncher externalUrlLauncher(Ref ref) => launchExternalUrl;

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

@freezed
abstract class AccountState with _$AccountState {
  const AccountState._();

  const factory AccountState({
    required List<Account> accounts,
    required String? activeAccountId,
  }) = _AccountState;

  Account? get activeAccount {
    if (activeAccountId == null) return null;
    for (final account in accounts) {
      if (account.id == activeAccountId) return account;
    }
    return accounts.isNotEmpty ? accounts.first : null;
  }
}

@Riverpod(keepAlive: true)
class AccountNotifier extends _$AccountNotifier {
  @override
  AccountState build() {
    final snapshot = ref.watch(accountLocalStorageProvider).load();
    return AccountState(
      accounts: snapshot.accounts,
      activeAccountId: snapshot.activeAccountId,
    );
  }

  /// Creates a new local account with isolated storage and makes it active.
  Future<LocalAccount> signInLocal(
    String rawInput, {
    required String fallbackName,
    required String fallbackEmail,
  }) async {
    final storage = ref.read(accountLocalStorageProvider);
    final parsed = Account.parseLoginInput(
      rawInput,
      fallbackName: fallbackName,
      fallbackEmail: fallbackEmail,
    );
    final account = LocalAccount(
      id: generateLocalId('acct'),
      displayName: parsed.displayName,
      email: parsed.email,
    );

    final nextAccounts = [...state.accounts, account];
    state = AccountState(accounts: nextAccounts, activeAccountId: account.id);
    await storage.saveAccounts(nextAccounts);
    if (!ref.mounted) return account;
    await storage.saveActiveAccountId(account.id);
    return account;
  }

  /// Signs into a Microsoft account (reusing existing account if same Microsoft user ID).
  Future<MicrosoftAccount> signInMicrosoft(MicrosoftSignInResult result) async {
    final storage = ref.read(accountLocalStorageProvider);
    final tokenStorage = ref.read(authTokenStorageProvider);
    final existingIndex = state.accounts.indexWhere(
      (a) => a is MicrosoftAccount && a.microsoftUserId == result.profile.id,
    );

    late final MicrosoftAccount account;
    late final List<Account> nextAccounts;

    if (existingIndex >= 0) {
      final existing = state.accounts[existingIndex] as MicrosoftAccount;
      account = existing.copyWith(
        displayName: result.profile.displayName,
        email: result.profile.email,
        avatarBase64: result.profile.avatarBase64 ?? existing.avatarBase64,
        syncError: null,
      );
      nextAccounts = [...state.accounts]..[existingIndex] = account;
    } else {
      account = MicrosoftAccount(
        id: generateLocalId('acct'),
        displayName: result.profile.displayName,
        email: result.profile.email,
        microsoftUserId: result.profile.id,
        avatarBase64: result.profile.avatarBase64,
      );
      nextAccounts = [...state.accounts, account];
    }

    await tokenStorage.saveTokens(account.id, result.tokens);
    if (!ref.mounted) return account;
    state = AccountState(accounts: nextAccounts, activeAccountId: account.id);
    await storage.saveAccounts(nextAccounts);
    if (!ref.mounted) return account;
    await storage.saveActiveAccountId(account.id);
    return account;
  }

  Future<void> updateSyncStatus(
    String accountId, {
    DateTime? lastSyncedAt,
    String? syncError,
    bool clearSyncError = false,
  }) async {
    final idx = state.accounts.indexWhere((a) => a.id == accountId);
    if (idx < 0) return;
    final target = state.accounts[idx];
    if (target is! MicrosoftAccount) return;

    final updated = target.copyWith(
      lastSyncedAt: (lastSyncedAt ?? target.lastSyncedAt)?.toUtc(),
      syncError: clearSyncError ? null : (syncError ?? target.syncError),
    );
    final nextAccounts = [...state.accounts]..[idx] = updated;
    state = state.copyWith(accounts: nextAccounts);
    await ref.read(accountLocalStorageProvider).saveAccounts(nextAccounts);
  }

  Future<void> updateMicrosoftProfile(
    String accountId, {
    String? displayName,
    String? email,
    String? avatarBase64,
  }) async {
    final idx = state.accounts.indexWhere((a) => a.id == accountId);
    if (idx < 0) return;
    final target = state.accounts[idx];
    if (target is! MicrosoftAccount) return;

    final updated = target.copyWith(
      displayName: displayName ?? target.displayName,
      email: email ?? target.email,
      avatarBase64: avatarBase64 ?? target.avatarBase64,
    );
    final nextAccounts = [...state.accounts]..[idx] = updated;
    state = state.copyWith(accounts: nextAccounts);
    await ref.read(accountLocalStorageProvider).saveAccounts(nextAccounts);
  }

  TodoRepository _repositoryFor(String accountId) => TodoRepository.forAccount(
    ref.read(sharedPreferencesProvider),
    accountId: accountId,
    database: ref.read(todoDatabaseProvider),
  );

  Future<void> switchAccount(String accountId) async {
    if (state.activeAccountId == accountId) return;
    if (!state.accounts.any((a) => a.id == accountId)) return;

    final storage = ref.read(accountLocalStorageProvider);
    await _repositoryFor(accountId).preload();
    if (!ref.mounted) return;
    state = state.copyWith(activeAccountId: accountId);
    await storage.saveActiveAccountId(accountId);
  }

  Future<void> signOut(String accountId) async {
    final storage = ref.read(accountLocalStorageProvider);
    final attachmentStorage = ref.read(attachmentStorageProvider);
    await ref.read(authTokenStorageProvider).clearTokens(accountId);
    if (!ref.mounted) return;
    await storage.deleteAccountData(accountId);
    if (!ref.mounted) return;
    await _repositoryFor(accountId).deleteAccountRecords();
    if (!ref.mounted) return;
    final remaining = state.accounts.where((a) => a.id != accountId).toList();
    final nextActiveId = state.activeAccountId == accountId
        ? (remaining.isNotEmpty ? remaining.first.id : null)
        : state.activeAccountId;

    state = AccountState(accounts: remaining, activeAccountId: nextActiveId);
    await storage.saveAccounts(remaining);
    if (!ref.mounted) return;
    await storage.saveActiveAccountId(nextActiveId);
    if (!ref.mounted) return;
    await attachmentStorage.deleteAccountAttachments(accountId);
  }
}
