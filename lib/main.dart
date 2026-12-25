import 'dart:async';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:system_font/system_font.dart';

import 'package:yata/features/accounts/data/account_local_storage.dart';
import 'package:yata/features/accounts/state/account_provider.dart';
import 'package:yata/features/settings/state/todo_settings_provider.dart';
import 'package:yata/shared/data/db/todo_repository.dart';
import 'package:yata/l10n/app_localizations.dart';
import 'package:yata/features/accounts/presentation/landing_screen.dart';
import 'package:yata/features/sync/data/background_sync_bridge.dart';
import 'package:yata/app/background_sync_entrypoint.dart';
import 'package:yata/shared/theme/todo_theme.dart';
import 'package:yata/app/main_shell_screen.dart';
import 'package:yata/features/home_widget/state/home_widget_sync.dart';
import 'package:yata/shared/data/preferences.dart';
import 'package:yata/shared/data/db/todo_database.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final systemFontFuture = SystemFontLoader.instance.refresh();
  await const PlatformBackgroundSyncScheduler().registerBackgroundEntrypoint(
    yataBackgroundSyncEntrypoint,
  );
  BackgroundWorkerEventBus.attachUiListener();
  final prefs = await SharedPreferences.getInstance();
  final database = TodoDatabase();
  final accountSnapshot = AccountLocalStorage(prefs).load();
  for (final account in accountSnapshot.accounts) {
    await TodoRepository.forAccount(
      prefs,
      accountId: account.id,
      database: database,
    ).preload();
  }
  await systemFontFuture.timeout(
    const Duration(milliseconds: 500),
    onTimeout: () => false,
  );

  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        todoDatabaseProvider.overrideWithValue(database),
      ],
      child: const YataApp(),
    ),
  );
}

class const YataApp({super.key}) extends ConsumerStatefulWidget {
  @override
  ConsumerState<YataApp> createState() => _YataAppState();
}

class _YataAppState()
    extends ConsumerState<YataApp>
    with WidgetsBindingObserver {
  final SystemFontLoader _systemFonts = SystemFontLoader.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_systemFonts.family == null) unawaited(_syncSystemFont());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_syncSystemFont());
  }

  Future<void> _syncSystemFont() async {
    final changed = await _systemFonts.refresh();
    if (changed && mounted) setState(() {});
  }

  ThemeData _applySystemFont(ThemeData theme) {
    final family = _systemFonts.family;
    if (family == null) return theme;
    return theme.copyWith(
      textTheme: theme.textTheme.apply(
        fontFamily: family,
        fontFamilyFallback: _systemFonts.fontFamilyFallback,
      ),
      primaryTextTheme: theme.primaryTextTheme.apply(
        fontFamily: family,
        fontFamilyFallback: _systemFonts.fontFamilyFallback,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(homeWidgetAutoSyncProvider);
    final activeAccount = ref.watch(
      accountProvider.select((s) => s.activeAccount),
    );
    final themeMode = activeAccount == null
        ? ThemeMode.system
        : ref.watch(todoSettingsProvider.select((s) => s.themeMode));
    final useDynamicColor = activeAccount == null
        ? true
        : ref.watch(todoSettingsProvider.select((s) => s.useDynamicColor));

    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        return MaterialApp(
          onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
          debugShowCheckedModeBanner: false,
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          theme: _applySystemFont(
            TodoTheme.light(
              dynamicColorScheme: useDynamicColor ? lightDynamic : null,
            ),
          ),
          darkTheme: _applySystemFont(
            TodoTheme.dark(
              dynamicColorScheme: useDynamicColor ? darkDynamic : null,
            ),
          ),
          themeMode: themeMode,
          home: activeAccount == null
              ? const LandingScreen()
              : const MainShellScreen(),
        );
      },
    );
  }
}
