import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yata/data/preferences.dart';
import 'package:yata/data/state/todo_derived_providers.dart';
import 'package:yata/data/state/todo_provider.dart';
import 'package:yata/data/state/todo_settings_provider.dart';
import 'package:yata/data/tasks/task_list_query.dart';
import 'package:yata/l10n/app_localizations.dart';
import 'package:yata/models/default_lists.dart';
import 'package:yata/models/task_item.dart';
import 'package:yata/models/todo_list.dart';
import 'package:yata/tasksview/my_day_suggestions.dart';
import 'package:yata/tasksview/tasks_view_bars.dart';
import 'package:yata/tasksview/tasks_view_screen.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('task_list_query pure functions', () {
    final lists = defaultSmartLists();
    final plannedList = lists.firstWhere(
      (l) => l.smartType == SmartListType.planned,
    );
    final importantList = lists.firstWhere(
      (l) => l.smartType == SmartListType.important,
    );
    final completedList = lists.firstWhere(
      (l) => l.smartType == SmartListType.completed,
    );
    // 2026-11-25 is a Wednesday. With WeekStart.monday, weekEndInclusive is Sunday 2026-11-29.
    final nowLocal = DateTime(2026, 11, 25, 14, 0);

    final overdueTask = TaskItem(
      id: 'overdue',
      listId: 'tasks',
      title: 'Overdue',
      dueDate: DateTime(2026, 11, 24),
      createdAt: DateTime(2026, 11, 20),
    );
    final todayTask = TaskItem(
      id: 'today',
      listId: 'tasks',
      title: 'Today',
      dueDate: DateTime(2026, 11, 25),
      createdAt: DateTime(2026, 11, 20),
    );
    final tomorrowTask = TaskItem(
      id: 'tomorrow',
      listId: 'tasks',
      title: 'Tomorrow',
      dueDate: DateTime(2026, 11, 26),
      createdAt: DateTime(2026, 11, 20),
    );
    final thisWeekTask = TaskItem(
      id: 'this_week',
      listId: 'tasks',
      title: 'This Week',
      dueDate: DateTime(2026, 11, 29),
      createdAt: DateTime(2026, 11, 20),
    );
    final laterTask = TaskItem(
      id: 'later',
      listId: 'tasks',
      title: 'Later',
      dueDate: DateTime(2026, 11, 30),
      createdAt: DateTime(2026, 11, 20),
    );
    final reminderTodayUtc = TaskItem(
      id: 'rem_today',
      listId: 'tasks',
      title: 'Reminder Today UTC',
      reminderAt: DateTime(2026, 11, 25, 9, 30).toUtc(),
      createdAt: DateTime(2026, 11, 20),
    );
    final completedImportant = TaskItem(
      id: 'comp_imp',
      listId: 'tasks',
      title: 'Completed Important',
      isImportant: true,
      isCompleted: true,
      completedAt: DateTime(2026, 11, 25, 10),
      createdAt: DateTime(2026, 11, 20),
    );
    final allTasks = [
      overdueTask,
      todayTask,
      tomorrowTask,
      thisWeekTask,
      laterTask,
      reminderTodayUtc,
      completedImportant,
    ];

    test('tasksForList filters Planned buckets relative to explicit now', () {
      List<String> idsFor(PlannedDueDateFilter filter, {DateTime? now}) {
        return tasksForList(
          allTasks,
          plannedList,
          plannedDueDateFilter: filter,
          startOfWeek: WeekStart.monday,
          now: now ?? nowLocal,
        ).map((t) => t.id).toList();
      }

      expect(idsFor(PlannedDueDateFilter.overdue), ['overdue']);
      expect(idsFor(PlannedDueDateFilter.today), ['today', 'rem_today']);
      expect(idsFor(PlannedDueDateFilter.tomorrow), ['tomorrow']);
      expect(idsFor(PlannedDueDateFilter.thisWeek), [
        'today',
        'tomorrow',
        'this_week',
        'rem_today',
      ]);
      expect(idsFor(PlannedDueDateFilter.later), ['later']);
      // Passing UTC now converts to local calendar day before filtering.
      expect(idsFor(PlannedDueDateFilter.today, now: nowLocal.toUtc()), [
        'today',
        'rem_today',
      ]);
    });

    test('activeCountForList returns 0 for completed list and honors planned filter', () {
      expect(
        activeCountForList(allTasks, completedList, now: nowLocal),
        0,
      );
      expect(
        activeCountForList(
          allTasks,
          plannedList,
          plannedDueDateFilter: PlannedDueDateFilter.today,
          startOfWeek: WeekStart.monday,
          now: nowLocal,
        ),
        2,
      );
    });

    test('isSmartListVisible handles autoHideEmptySmartLists and important showCompleted', () {
      expect(
        isSmartListVisible(
          [completedImportant],
          importantList.copyWith(showCompleted: false),
          settings: const TodoSettingsState(autoHideEmptySmartLists: true),
          now: nowLocal,
        ),
        isFalse,
      );
      expect(
        isSmartListVisible(
          [completedImportant],
          importantList.copyWith(showCompleted: true),
          settings: const TodoSettingsState(autoHideEmptySmartLists: true),
          now: nowLocal,
        ),
        isTrue,
      );
      expect(
        isSmartListVisible(
          [completedImportant],
          completedList,
          settings: const TodoSettingsState(
            showSmartListCompleted: true,
            autoHideEmptySmartLists: true,
          ),
          now: nowLocal,
        ),
        isTrue,
      );
    });
  });

  group('currentLocalDateProvider date rollover', () {
    test(
      'recomputes derived providers on date rollover without mutating domain state',
      () async {
        final prefs = await SharedPreferences.getInstance();
        var currentDay = DateTime(2026, 11, 25);
        final container = ProviderContainer.test(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            currentLocalDateProvider.overrideWith((_) => currentDay),
          ],
        );

        final todoNotifier = container.read(todoProvider.notifier);
        todoNotifier.selectList('planned');
        container
            .read(todoSettingsProvider.notifier)
            .update(
              (s) => s.copyWith(
                plannedDueDateFilter: PlannedDueDateFilter.today,
                autoHideEmptySmartLists: true,
              ),
            );

        final tomorrowTask = TaskItem(
          id: 'due_tmr',
          listId: 'tasks',
          title: 'Due Tomorrow',
          dueDate: DateTime(2026, 11, 26),
          createdAt: DateTime(2026, 11, 25, 10),
        );
        todoNotifier.mutateEntities(
          tasks: [tomorrowTask],
          touchedTaskIds: const {'due_tmr'},
        );

        var todoBuilds = 0;
        var settingsBuilds = 0;
        var dateChanges = 0;
        container.listen(todoProvider, (_, _) => todoBuilds += 1);
        container.listen(todoSettingsProvider, (_, _) => settingsBuilds += 1);
        container.listen(currentLocalDateProvider, (_, _) => dateChanges += 1);

        expect(
          container
              .read(selectedListTasksProvider)
              .active
              .map((t) => t.id)
              .toList(),
          isEmpty,
        );
        final beforeSidebar = container.read(homeSidebarDataProvider);
        expect(
          beforeSidebar.smartLists.any(
            (l) => l.smartType == SmartListType.planned,
          ),
          isFalse,
        );
        expect(
          container.read(myDaySuggestionsProvider).single.type,
          SuggestionBucketType.upcoming,
        );

        // Same-day invalidation keeps the identical DateTime and causes 0 notifications.
        container.invalidate(currentLocalDateProvider);
        await container.pump();
        expect(dateChanges, 0);

        // Next-day invalidation recomputes all date-dependent derived providers.
        currentDay = DateTime(2026, 11, 26);
        container.invalidate(currentLocalDateProvider);
        await container.pump();

        expect(dateChanges, 1);
        expect(container.read(currentLocalDateProvider), DateTime(2026, 11, 26));
        expect(
          container
              .read(selectedListTasksProvider)
              .active
              .map((t) => t.id)
              .toList(),
          ['due_tmr'],
        );
        final afterSidebar = container.read(homeSidebarDataProvider);
        expect(
          afterSidebar.smartLists.any(
            (l) => l.smartType == SmartListType.planned,
          ),
          isTrue,
        );
        expect(afterSidebar.activeCounts['planned'], 1);
        expect(
          container.read(myDaySuggestionsProvider).single.type,
          SuggestionBucketType.today,
        );
        expect(todoBuilds, 0);
        expect(settingsBuilds, 0);
      },
    );

    testWidgets('cancels its scheduled midnight timer on dispose', (
      tester,
    ) async {
      final container = ProviderContainer.test();
      final today = container.read(currentLocalDateProvider);
      final now = DateTime.now();
      expect(today, DateTime(now.year, now.month, now.day));

      container.dispose();
      await tester.pump();
    });
  });

  group('TasksViewScreen Planned buckets across midnight', () {
    testWidgets(
      'updates Planned bucket header from Tomorrow to Today on date refresh',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'yata.accounts':
              '[{"id":"test","displayName":"Local User","email":"local@yata.app","createdAt":"2026-01-01T00:00:00.000"}]',
          'yata.active_account_id': 'test',
        });
        final prefs = await SharedPreferences.getInstance();
        var currentDay = DateTime(2026, 11, 25);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
              currentLocalDateProvider.overrideWith((_) => currentDay),
            ],
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: TasksViewScreen(onOpenTask: (_) {}),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(TasksViewScreen)),
        );
        final todoNotifier = container.read(todoProvider.notifier);
        todoNotifier.selectList('planned');
        todoNotifier.mutateEntities(
          tasks: [
            TaskItem(
              id: 't_planned',
              listId: 'tasks',
              title: 'Cross-midnight task',
              dueDate: DateTime(2026, 11, 26),
              createdAt: DateTime(2026, 11, 25, 10),
            ),
          ],
          touchedTaskIds: const {'t_planned'},
        );
        await tester.pumpAndSettle();

        expect(
          find.widgetWithText(TasksBucketPill, 'Tomorrow'),
          findsOneWidget,
        );
        expect(find.widgetWithText(TasksBucketPill, 'Today'), findsNothing);

        currentDay = DateTime(2026, 11, 26);
        container.invalidate(currentLocalDateProvider);
        await tester.pumpAndSettle();

        expect(find.widgetWithText(TasksBucketPill, 'Today'), findsOneWidget);
        expect(find.widgetWithText(TasksBucketPill, 'Tomorrow'), findsNothing);
      },
    );
  });
}
