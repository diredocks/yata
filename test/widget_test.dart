import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yata/features/tasks/state/selected_task_provider.dart';
import 'package:yata/features/tasks/data/task_list_query.dart';
import 'package:yata/main.dart';
import 'package:yata/shared/models/task_item.dart';
import 'package:yata/features/tasks/state/todo_provider.dart';
import 'package:yata/features/settings/state/todo_settings_provider.dart';
import 'package:yata/shared/data/preferences.dart';

void main() {
  testWidgets(
    'Persists newly created lists and tasks across app restarts without mock data',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({
        'yata.accounts': '[{"id":"test","displayName":"Local User","email":"local@yata.app","createdAt":"2026-01-01T00:00:00.000"}]',
        'yata.active_account_id': 'test',
      });
      final prefs = await SharedPreferences.getInstance();

      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: const YataApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Smart lists appear on HomeView with no mock tasks (All is hidden by default like MS To Do)
      expect(find.text('My Day'), findsOneWidget);
      expect(find.text('Important'), findsOneWidget);
      expect(find.text('Planned'), findsOneWidget);
      expect(find.text('All'), findsNothing);
      expect(find.text('Tasks'), findsOneWidget);
      expect(find.text('Review weekly goals'), findsNothing);

      // Tap My Day and verify clean empty state (no prompt box) + date subtitle
      await tester.tap(find.text('My Day'));
      await tester.pumpAndSettle();
      expect(find.text('Focus on your day'), findsNothing);
      expect(
        find.text(DateFormat.MMMMEEEEd().format(DateTime.now())),
        findsOneWidget,
      );

      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Buy milk');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Buy milk'), findsOneWidget);
      // Entry sheet stays open for continuous task entry
      expect(find.byType(TextField), findsOneWidget);

      // Dismiss entry sheet, then open DetailView for the new task
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Buy milk'));
      await tester.pumpAndSettle();
      expect(find.text('Added to My Day'), findsOneWidget);
      expect(find.text('Add step'), findsOneWidget);

      // Rebuild a fresh ProviderScope backed by the same SharedPreferences
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: const YataApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('My Day'));
      await tester.pumpAndSettle();
      expect(find.text('Buy milk'), findsOneWidget);
    },
  );

  testWidgets(
    'Wide layout displays sidebar, detail panel, and different menus per list type',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({
        'yata.accounts': '[{"id":"test","displayName":"Local User","email":"local@yata.app","createdAt":"2026-01-01T00:00:00.000"}]',
        'yata.active_account_id': 'test',
      });
      final prefs = await SharedPreferences.getInstance();

      tester.view.physicalSize = const Size(1024, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: const YataApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Smart list (My Day) menu has Sort & Change theme, no Rename/Delete
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      expect(find.text('Sort by'), findsOneWidget);
      expect(find.text('Change theme'), findsOneWidget);
      expect(find.text('Rename list'), findsNothing);
      expect(find.text('Delete list'), findsNothing);

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Create a custom list via New list
      await tester.tap(find.text('New list'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Groceries');
      await tester.pump();
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();

      // Custom list menu includes Rename, Duplicate, Delete
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      expect(find.text('Rename list'), findsOneWidget);
      expect(find.text('Duplicate list'), findsOneWidget);
      expect(find.text('Delete list'), findsOneWidget);

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Keep the due date relative to "now": the task must land in My Day.
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(YataApp)),
      );
      container
          .read(todoProvider.notifier)
          .addTask(
            title: 'Daily standup',
            recurrence: RecurrenceType.daily,
            dueDate: today,
          );
      await tester.pumpAndSettle();

      expect(find.text('Daily standup'), findsOneWidget);
      await tester.tap(find.text('Daily standup'));
      await tester.pumpAndSettle();
      // Due today automatically adds the task to My Day
      expect(find.text('Added to My Day'), findsOneWidget);
      expect(find.text('Add to My Day'), findsNothing);

      final taskId = container.read(todoProvider).tasks.first.id;
      container.read(todoProvider.notifier).toggleTaskCompleted(taskId);
      await tester.pumpAndSettle();

      final tasks = container.read(todoProvider).tasks;
      expect(tasks.length, 2);
      expect(tasks.where((t) => !t.isCompleted).length, 1);
      expect(tasks.where((t) => t.isCompleted).length, 1);
    },
  );

  testWidgets(
    'Supports task reordering, multi-select actions, group management, and settings persistence',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({
        'yata.accounts': '[{"id":"test","displayName":"Local User","email":"local@yata.app","createdAt":"2026-01-01T00:00:00.000"}]',
        'yata.active_account_id': 'test',
      });
      final prefs = await SharedPreferences.getInstance();

      tester.view.physicalSize = const Size(1024, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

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
      final notifier = container.read(todoProvider.notifier);

      // Add two tasks in My Day and verify reorder mode UI + reorderActiveTasks
      notifier.addTask(title: 'First task');
      notifier.addTask(title: 'Second task');
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reorder'));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.drag_handle), findsNWidgets(2));
      expect(find.byIcon(Icons.check), findsOneWidget);

      final todoState = container.read(todoProvider);
      final active = tasksForList(todoState.tasks, todoState.selectedList);
      notifier.reorderActiveTasks(active, 0, 1);
      await tester.pumpAndSettle();

      final nextState = container.read(todoProvider);
      final reordered = tasksForList(nextState.tasks, nextState.selectedList);
      expect(reordered.first.title, 'First task');

      await tester.tap(find.byIcon(Icons.check));
      await tester.pumpAndSettle();

      // Long-press enters multi-select mode matching TasksActionMode & AnimatableCheckBox.SELECT
      await tester.longPress(find.text('First task'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byType(AppBar), matching: find.text('1')),
        findsOneWidget,
      );
      expect(find.text('My Day'), findsWidgets);
      expect(find.byIcon(Icons.select_all), findsNothing);

      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byType(AppBar), matching: find.text('2')),
        findsOneWidget,
      );
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      expect(find.text('Clear all'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Open Settings via Account Switcher and toggle Completed smart list + persist
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Local User'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();

      expect(find.text('Add new tasks on top'), findsOneWidget);
      expect(find.text('Move starred tasks to top'), findsOneWidget);
      expect(find.text('Smart lists'), findsOneWidget);

      await tester.scrollUntilVisible(find.text('Completed'), 200);
      await tester.tap(find.text('Completed'));
      await tester.pumpAndSettle();

      expect(
        container.read(todoSettingsProvider).showSmartListCompleted,
        isTrue,
      );
    },
  );

  testWidgets(
    'Supports per-list sort banner, step promotion, and Planned buckets',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({
        'yata.accounts': '[{"id":"test","displayName":"Local User","email":"local@yata.app","createdAt":"2026-01-01T00:00:00.000"}]',
        'yata.active_account_id': 'test',
      });
      final prefs = await SharedPreferences.getInstance();

      tester.view.physicalSize = const Size(1024, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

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
      final notifier = container.read(todoProvider.notifier);

      notifier.addTask(title: 'Beta task', dueDate: DateTime.now());
      notifier.addTask(title: 'Alpha task');
      await tester.pumpAndSettle();

      // Sort My Day alphabetically -> sort banner appears
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sort by'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Alphabetically'));
      await tester.pumpAndSettle();

      expect(find.text('Sorted by Alphabetically'), findsOneWidget);

      // Add a step and promote it to a task
      final alphaTask = container
          .read(todoProvider)
          .tasks
          .firstWhere((t) => t.title == 'Alpha task');
      notifier.addStep(alphaTask.id, 'Sub-item');
      container.read(selectedTaskIdProvider.notifier).select(alphaTask.id);
      await tester.pumpAndSettle();

      expect(find.text('Sub-item'), findsOneWidget);
      final stepId = container
          .read(todoProvider)
          .tasks
          .firstWhere((t) => t.id == alphaTask.id)
          .steps
          .first
          .id;
      notifier.promoteStepToTask(alphaTask.id, stepId);
      await tester.pumpAndSettle();

      expect(
        container.read(todoProvider).tasks.any((t) => t.title == 'Sub-item'),
        isTrue,
      );

      // Switch to Planned -> Today bucket header appears
      await tester.tap(find.text('Planned'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Today'), findsWidgets);

      // Switch to a Photo theme in Change theme dialog
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change theme'));
      await tester.pumpAndSettle();
      expect(find.text('Color'), findsOneWidget);
      expect(find.text('Photo'), findsOneWidget);
      await tester.tap(find.text('Photo'));
      await tester.pumpAndSettle();

      // Tap first photo thumbnail inside the AlertDialog
      await tester.tap(find.byKey(const ValueKey('photo_theme_beach')));
      await tester.pumpAndSettle();
      expect(container.read(todoProvider).selectedList.themePhoto, isNotNull);
    },
  );

  testWidgets(
    'Mobile navigation uses Navigator route with predictive back support',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({
        'yata.accounts': '[{"id":"test","displayName":"Local User","email":"local@yata.app","createdAt":"2026-01-01T00:00:00.000"}]',
        'yata.active_account_id': 'test',
      });
      final prefs = await SharedPreferences.getInstance();

      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: const YataApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Verify PredictiveBackPageTransitionsBuilder is configured for Android.
      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(
        app.theme?.pageTransitionsTheme.builders[TargetPlatform.android],
        isA<PredictiveBackPageTransitionsBuilder>(),
      );
      expect(
        app.darkTheme?.pageTransitionsTheme.builders[TargetPlatform.android],
        isA<PredictiveBackPageTransitionsBuilder>(),
      );

      // Tap My Day -> pushes TasksViewScreen onto Navigator stack
      await tester.tap(find.text('My Day'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.arrow_back), findsOneWidget);

      // Add a task, enter multi-select via long press, then back clears selection
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Back test task');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await tester.longPress(find.text('Back test task'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byType(AppBar), matching: find.text('1')),
        findsOneWidget,
      );

      // System back in multi-select mode clears selection without popping route
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byType(AppBar), matching: find.text('1')),
        findsNothing,
      );
      expect(find.text('Back test task'), findsOneWidget);

      // System back in normal mode pops back to HomeViewScreen
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Important'), findsOneWidget);
      expect(find.text('Planned'), findsOneWidget);
    },
  );

  testWidgets(
    'Creating a group via UI opens member picker and persists group',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({
        'yata.accounts': '[{"id":"test","displayName":"Local User","email":"local@yata.app","createdAt":"2026-01-01T00:00:00.000"}]',
        'yata.active_account_id': 'test',
      });
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: const YataApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Create a custom list first so showGroupListsDialog is triggered after group creation
      await tester.tap(find.text('New list'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Shopping');
      await tester.pump();
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(find.text('Shopping'), findsWidgets);

      // Tap the New group icon button in the sidebar
      await tester.tap(find.byIcon(Icons.create_new_folder_outlined));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Personal');
      await tester.pump();
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();

      // Member picker dialog should now be open (not popped prematurely)
      expect(find.text('Add/remove lists'), findsOneWidget);
      await tester.tap(find.text('Shopping').last);
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(find.text('Personal'), findsOneWidget);
    },
  );
}
