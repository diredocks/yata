import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yata/features/tasks/state/todo_provider.dart';
import 'package:yata/features/settings/state/todo_settings_provider.dart';
import 'package:yata/main.dart';
import 'package:yata/shared/models/todo_list.dart';
import 'package:yata/shared/data/preferences.dart';

void main() {
  testWidgets(
    'Status bar icon brightness adapts to list theme colors and detail view',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({
        'yata.accounts': '[{"id":"test","displayName":"Local User","email":"local@yata.app","createdAt":"2026-01-01T00:00:00.000"}]',
        'yata.active_account_id': 'test',
      });
      final prefs = await SharedPreferences.getInstance();

      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      tester.view.padding = const FakeViewPadding(top: 24);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetPadding);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: const YataApp(),
        ),
      );
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(YataApp)),
      );
      container
          .read(todoSettingsProvider.notifier)
          .update((s) => s.copyWith(themeMode: ThemeMode.light));
      container
          .read(todoSettingsProvider.notifier)
          .update((s) => s.copyWith(useDynamicColor: false));
      container.read(todoProvider.notifier).addTask(title: 'Status bar task');
      await tester.pumpAndSettle();

      // HomeViewScreen (light surface) -> dark status bar icons.
      expect(SystemChrome.latestStyle?.statusBarColor, Colors.transparent);
      expect(
        SystemChrome.latestStyle?.statusBarIconBrightness,
        Brightness.dark,
      );

      // Open My Day (default ListThemeColor.blue) -> light status bar icons.
      await tester.tap(find.text('My Day'));
      await tester.pumpAndSettle();
      expect(SystemChrome.latestStyle?.statusBarColor, Colors.transparent);
      expect(
        SystemChrome.latestStyle?.statusBarIconBrightness,
        Brightness.light,
      );

      // Switch to light pastel color (lightBlue) -> dark status bar icons.
      final listId = container.read(todoProvider).selectedListId;
      container
          .read(todoProvider.notifier)
          .changeListTheme(listId, ListThemeColor.lightBlue);
      await tester.pumpAndSettle();
      expect(SystemChrome.latestStyle?.statusBarColor, Colors.transparent);
      expect(
        SystemChrome.latestStyle?.statusBarIconBrightness,
        Brightness.dark,
      );

      // Switch to dark/saturated color (blue) -> light status bar icons.
      container
          .read(todoProvider.notifier)
          .changeListTheme(listId, ListThemeColor.blue);
      await tester.pumpAndSettle();
      expect(SystemChrome.latestStyle?.statusBarColor, Colors.transparent);
      expect(
        SystemChrome.latestStyle?.statusBarIconBrightness,
        Brightness.light,
      );

      // Switch to light pastel color (lightRose) -> dark status bar icons.
      container
          .read(todoProvider.notifier)
          .changeListTheme(listId, ListThemeColor.lightRose);
      await tester.pumpAndSettle();
      expect(
        SystemChrome.latestStyle?.statusBarIconBrightness,
        Brightness.dark,
      );

      // Switch to photo theme -> light status bar icons.
      container
          .read(todoProvider.notifier)
          .changeListTheme(
            listId,
            ListThemeColor.blue,
            themePhoto: ListThemePhoto.beach,
          );
      await tester.pumpAndSettle();
      expect(
        SystemChrome.latestStyle?.statusBarIconBrightness,
        Brightness.light,
      );
      final headerPhotoFinder = find.byKey(
        const ValueKey('header_photo_beach'),
      );
      expect(headerPhotoFinder, findsOneWidget);
      expect(tester.getRect(headerPhotoFinder).top, 0.0);
      final headerScrim = tester.widget<Container>(
        find
            .descendant(of: headerPhotoFinder, matching: find.byType(Container))
            .first,
      );
      expect(headerScrim.color, Colors.black.withValues(alpha: 0.12));

      // Open DetailViewScreen in light mode -> dark status bar icons.
      await tester.tap(find.text('Status bar task'));
      await tester.pumpAndSettle();
      expect(SystemChrome.latestStyle?.statusBarColor, Colors.transparent);
      expect(
        SystemChrome.latestStyle?.statusBarIconBrightness,
        Brightness.dark,
      );

      // Switch to dark mode while on DetailViewScreen -> light status bar icons.
      container
          .read(todoSettingsProvider.notifier)
          .update((s) => s.copyWith(themeMode: ThemeMode.dark));
      await tester.pumpAndSettle();
      expect(
        SystemChrome.latestStyle?.statusBarIconBrightness,
        Brightness.light,
      );
    },
  );
}
