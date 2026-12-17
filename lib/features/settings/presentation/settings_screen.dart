import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yata/features/accounts/presentation/manage_accounts_screen.dart';
import 'package:yata/features/accounts/state/account_provider.dart';
import 'package:yata/features/notifications/state/notification_service.dart';
import 'package:yata/features/settings/presentation/settings_sections.dart';
import 'package:yata/features/settings/presentation/widgets/settings_account_header.dart';
import 'package:yata/features/settings/state/todo_settings_provider.dart';
import 'package:yata/features/sync/state/sync_provider.dart';
import 'package:yata/l10n/app_localizations.dart';
import 'package:yata/shared/ui/app_toast.dart';
import 'package:yata/shared/ui/widgets/confirm_dialog.dart';

export 'package:yata/features/settings/presentation/settings_sections.dart'
    show appPackageInfoProvider;

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen>
    with WidgetsBindingObserver {
  NotificationPermissionStatus _permissionStatus =
      const NotificationPermissionStatus();
  bool _checkedInitialPrompt = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refreshPermissionStatus(allowInitialPrompt: true));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshPermissionStatus(allowInitialPrompt: false));
    }
  }

  Future<void> _refreshPermissionStatus({
    required bool allowInitialPrompt,
  }) async {
    final service = ref.read(notificationServiceProvider);
    final status = await service.getPermissionStatus();
    if (!mounted) return;
    setState(() => _permissionStatus = status);

    if (allowInitialPrompt && !_checkedInitialPrompt) {
      _checkedInitialPrompt = true;
      final settings = ref.read(todoSettingsStoreProvider);
      if (!status.notificationsEnabled &&
          !settings.notificationPermissionPrompted) {
        await settings.saveNotificationPermissionPrompted(true);
        if (mounted) {
          await _showNotificationPermissionDialog();
        }
      }
    }
  }

  Future<void> _showNotificationPermissionDialog() async {
    final l10n = AppLocalizations.of(context);
    final openSettings = await showConfirmDialog(
      context: context,
      title: l10n.notificationPermissionDisabledTitle,
      content: l10n.notificationPermissionRequiredRationale,
      confirmLabel: l10n.settings,
      cancelLabel: l10n.cancel,
    );
    if (openSettings && mounted) {
      await _requestOrOpenNotificationSettings();
    }
  }

  Future<void> _requestOrOpenNotificationSettings() async {
    final service = ref.read(notificationServiceProvider);
    final granted = await service.requestPermissions();
    await _refreshPermissionStatus(allowInitialPrompt: false);
    if (!granted || !_permissionStatus.notificationsEnabled) {
      await service.openNotificationSettings();
    }
  }

  Future<void> _confirmSignOut(String accountId) async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await showConfirmDialog(
      context: context,
      title: l10n.signOut,
      content: l10n.signOutWarning,
      confirmLabel: l10n.yesSignOut,
      cancelLabel: l10n.cancel,
      destructive: true,
    );

    if (!confirmed || !mounted) return;
    await ref.read(accountProvider.notifier).signOut(accountId);
    if (!mounted) return;
    if (ref.read(accountProvider).accounts.isEmpty) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  Future<void> _ensureNotificationPermission() async {
    final granted = await ref
        .read(notificationServiceProvider)
        .requestPermissions();
    if (!granted && mounted) {
      showAppToast(
        context,
        AppLocalizations.of(context).notificationPermissionDenied,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final settingsState = ref.watch(todoSettingsProvider);
    final syncState = ref.watch(syncProvider);
    final activeAccount = ref.watch(
      accountProvider.select((s) => s.activeAccount),
    );
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.settings),
        backgroundColor: theme.appBarTheme.backgroundColor,
        surfaceTintColor: Colors.transparent,
        elevation: 4,
        scrolledUnderElevation: 4,
        shadowColor: Colors.black.withValues(alpha: 0.25),
      ),
      body: ListView(
        children: [
          if (activeAccount != null)
            SettingsAccountHeader(
              account: activeAccount,
              syncState: syncState,
              onSyncNow: () => ref.read(syncProvider.notifier).refresh(),
              onManageAccounts: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ManageAccountsScreen(),
                ),
              ),
              onSignOut: () => _confirmSignOut(activeAccount.id),
            ),
          ...buildGeneralSettingsTiles(
            context: context,
            ref: ref,
            state: settingsState,
          ),
          const Divider(),
          ...buildSmartListsSettingsTiles(
            context: context,
            ref: ref,
            state: settingsState,
          ),
          const Divider(),
          ...buildNotificationsSettingsTiles(
            context: context,
            ref: ref,
            state: settingsState,
            permissionStatus: _permissionStatus,
            onRequestOrOpenSettings: _requestOrOpenNotificationSettings,
            onEnsurePermission: _ensureNotificationPermission,
          ),
          const Divider(),
          SettingsSectionHeader(title: l10n.aboutSection),
          const SettingsAppVersionTile(),
        ],
      ),
    );
  }
}
