import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yata/shared/data/db/todo_database.dart';
import 'package:yata/shared/data/db/todo_repository.dart';
import 'package:yata/features/sync/data/sync_outbox.dart';
import 'package:yata/shared/models/task_item.dart';
import 'package:yata/shared/models/todo_list.dart';

void main() {
  group('Relational TodoDatabase & TodoRepository', () {
    late TodoDatabase db;
    late TodoRepository writer;
    late TodoRepository reader;

    setUp(() {
      db = TodoDatabase(NativeDatabase.memory());
      writer = TodoRepository(db, accountKey: 'acct_a', scopeKey: 'writer_a');
      reader = TodoRepository(db, accountKey: 'acct_a', scopeKey: 'reader_a');
    });

    tearDown(() async {
      await db.close();
    });

    test('round-trips all fields of groups, lists, tasks, steps, attachments, outbox, and sync meta', () async {
      final orderInstant = DateTime.utc(2026, 12, 17, 9, 30, 15, 123, 456);
      final updatedInstant = DateTime.utc(2026, 12, 17, 10, 0, 1, 500, 0);
      final localDue = DateTime(2026, 12, 20);
      final localMyDay = DateTime(2026, 12, 17);
      final localPostponed = DateTime(2026, 12, 16);

      final group = ListGroup(
        id: 'grp_1',
        title: 'Work',
        isExpanded: false,
        remoteId: 'rg_1',
        orderDateTime: orderInstant,
        updatedAt: updatedInstant,
      );
      final list = TodoList(
        id: 'list_1',
        title: 'Sprint',
        smartType: SmartListType.tasks,
        groupId: 'grp_1',
        emoji: '🚀',
        themeColor: ListThemeColor.teal,
        themePhoto: ListThemePhoto.beach,
        customBackgroundPath: '/tmp/bg.png',
        sortOption: TaskSortOption.dueDate,
        sortAscending: false,
        showCompleted: false,
        remoteId: 'rl_1',
        orderDateTime: orderInstant,
        updatedAt: updatedInstant,
      );
      final task = TaskItem(
        id: 'task_1',
        listId: 'list_1',
        title: 'Ship relational DB',
        createdAt: orderInstant,
        isCompleted: true,
        isImportant: true,
        isInMyDay: true,
        myDayDate: localMyDay,
        postponedDay: localPostponed,
        dueDate: localDue,
        reminderAt: updatedInstant,
        recurrence: RecurrenceType.weekly,
        rawRecurrence: const {
          'RecurrenceType': 'Custom',
          'IntervalType': 'Weeks',
          'Interval': 2,
          'WeekDays': ['Monday', 'Thursday'],
        },
        note: 'Plain note',
        noteHtml: '<p>Rich note</p>',
        noteContentType: 'HTML',
        noteUpdatedAt: updatedInstant,
        completedAt: updatedInstant,
        steps: [
          TaskStep(
            id: 'step_1',
            title: 'Write schema',
            isCompleted: true,
            remoteId: 'rs_1',
            orderDateTime: orderInstant,
          ),
          const TaskStep(id: 'step_2', title: 'Run tests'),
        ],
        attachments: [
          TaskAttachment(
            id: 'att_1',
            displayName: 'spec.pdf',
            remoteId: 'ra_1',
            entityType: 'file',
            entitySubType: 'exchange-file-attachment',
            webLink: 'https://example.com/spec.pdf',
            contentType: 'application/pdf',
            size: 2048,
            lastModifiedDateTime: updatedInstant,
            localPath: '/tmp/spec.pdf',
            isTransferring: true,
          ),
        ],
        remoteId: 'rt_1',
        remoteParentFolderId: 'rl_1',
        orderDateTime: orderInstant,
        committedOrder: updatedInstant,
        changeKey: 'ck_1',
        updatedAt: updatedInstant,
      );

      writer.outbox.enqueueUpsert(
        entityType: SyncEntityType.task,
        localId: 'task_1',
        parentLocalId: 'list_1',
        parentRemoteId: 'rl_1',
        fields: const {'title', 'note'},
        stepIds: const {'step_1', 'step_2'},
        baseNote: 'Old note',
      );
      writer.outbox.backfillRemoteId(SyncEntityType.task, 'task_1', 'rt_1');

      expect(
        (await writer.persistSyncBatch(
          groups: [group],
          lists: [list],
          fullTasks: [task],
          saveOutbox: true,
        )).isSuccess(),
        isTrue,
      );
      expect(
        (await writer.saveCachedEndpointUrl('https://substrate.example/v1/'))
            .isSuccess(),
        isTrue,
      );
      expect(
        (await writer.saveSyncMetaBatch(
          groupsDeltaLink: 'g_delta',
          updateGroupsDeltaLink: true,
          foldersDeltaLink: 'f_delta',
          updateFoldersDeltaLink: true,
          taskDeltaLinks: const {'rl_1': 't_delta'},
        )).isSuccess(),
        isTrue,
      );

      expect((await reader.preload()).isSuccess(), isTrue);

      expect(reader.readCachedGroups(), [group]);
      expect(reader.readCachedLists(), [list]);
      final loadedTask = reader.readCachedTasks().single;
      expect(loadedTask, task);
      expect(loadedTask.createdAt.isUtc, isTrue);
      expect(loadedTask.createdAt.microsecond, 456);
      expect(loadedTask.dueDate!.isUtc, isFalse);
      expect(loadedTask.myDayDate!.isUtc, isFalse);
      expect(loadedTask.postponedDay!.isUtc, isFalse);

      expect(reader.outbox.ops, hasLength(1));
      final loadedOp = reader.outbox.ops.single;
      expect(loadedOp.entityType, SyncEntityType.task);
      expect(loadedOp.kind, SyncOpKind.upsert);
      expect(loadedOp.localId, 'task_1');
      expect(loadedOp.remoteId, 'rt_1');
      expect(loadedOp.parentLocalId, 'list_1');
      expect(loadedOp.parentRemoteId, 'rl_1');
      expect(loadedOp.fields, {'title', 'note'});
      expect(loadedOp.stepIds, {'step_1', 'step_2'});
      expect(loadedOp.baseNote, 'Old note');

      expect(reader.loadCachedEndpointUrl(), 'https://substrate.example/v1/');
      expect(reader.loadGroupsDeltaLink(), 'g_delta');
      expect(reader.loadFoldersDeltaLink(), 'f_delta');
      expect(reader.loadTaskDeltaLinks(), {'rl_1': 't_delta'});
    });

    test('maintains normalized step and attachment child rows across upserts and deletes', () async {
      final task = TaskItem(
        id: 't_child',
        listId: 'tasks',
        title: 'Task with children',
        createdAt: DateTime.utc(2026, 12, 17),
        steps: const [
          TaskStep(id: 's1', title: 'One'),
          TaskStep(id: 's2', title: 'Two'),
        ],
        attachments: const [TaskAttachment(id: 'a1', displayName: 'one.txt')],
      );
      await writer.saveTasks([task]);

      expect(await db.entityDao.selectSteps('acct_a'), hasLength(2));
      expect(await db.entityDao.selectAttachments('acct_a'), hasLength(1));

      // Edit child collections: remove s1, add s3, remove attachment.
      await writer.persistSyncBatch(
        upsertTasks: [
          task.copyWith(
            steps: const [
              TaskStep(id: 's2', title: 'Two edited', isCompleted: true),
              TaskStep(id: 's3', title: 'Three'),
            ],
            attachments: const [],
          ),
        ],
      );
      final stepRows = await db.entityDao.selectSteps('acct_a');
      expect(stepRows.map((r) => '${r.id}:${r.title}:${r.position}'), [
        's2:Two edited:0',
        's3:Three:1',
      ]);
      expect(await db.entityDao.selectAttachments('acct_a'), isEmpty);

      // Delete parent task -> removes child rows too.
      await writer.deleteTask('t_child');
      expect(await db.entityDao.selectTasks('acct_a'), isEmpty);
      expect(await db.entityDao.selectSteps('acct_a'), isEmpty);
    });

    test('partial AccountSyncState updates preserve sibling columns and allow clearing delta links', () async {
      await writer.saveSyncMetaBatch(
        groupsDeltaLink: 'g1',
        updateGroupsDeltaLink: true,
        foldersDeltaLink: 'f1',
        updateFoldersDeltaLink: true,
      );
      await writer.saveCachedEndpointUrl('https://endpoint.example/v1/');

      await reader.preload();
      expect(reader.loadGroupsDeltaLink(), 'g1');
      expect(reader.loadFoldersDeltaLink(), 'f1');
      expect(reader.loadCachedEndpointUrl(), 'https://endpoint.example/v1/');

      // Update only foldersDeltaLink (and clear groupsDeltaLink) -> endpoint URL preserved.
      await writer.saveSyncMetaBatch(
        groupsDeltaLink: null,
        updateGroupsDeltaLink: true,
        foldersDeltaLink: 'f2',
        updateFoldersDeltaLink: true,
      );
      await reader.preload();
      expect(reader.loadGroupsDeltaLink(), isNull);
      expect(reader.loadFoldersDeltaLink(), 'f2');
      expect(reader.loadCachedEndpointUrl(), 'https://endpoint.example/v1/');
    });

    test('isolates accounts across all 8 tables and deleteAccountRecords leaves other accounts intact', () async {
      final otherWriter = TodoRepository(
        db,
        accountKey: 'acct_b',
        scopeKey: 'writer_b',
      );
      final otherReader = TodoRepository(
        db,
        accountKey: 'acct_b',
        scopeKey: 'reader_b',
      );

      final taskA = TaskItem(
        id: 't_shared',
        listId: 'tasks',
        title: 'Account A',
        createdAt: DateTime.utc(2026, 12, 17),
        steps: const [TaskStep(id: 's_a', title: 'Step A')],
        attachments: const [TaskAttachment(id: 'a_a', displayName: 'a.txt')],
      );
      final taskB = TaskItem(
        id: 't_shared',
        listId: 'tasks',
        title: 'Account B',
        createdAt: DateTime.utc(2026, 12, 17),
        steps: const [TaskStep(id: 's_b', title: 'Step B')],
        attachments: const [TaskAttachment(id: 'a_b', displayName: 'b.txt')],
      );

      writer.outbox.enqueueUpsert(
        entityType: SyncEntityType.task,
        localId: 't_shared',
      );
      otherWriter.outbox.enqueueUpsert(
        entityType: SyncEntityType.task,
        localId: 't_shared',
      );

      await writer.persistSyncBatch(
        groups: const [ListGroup(id: 'g_1', title: 'Group A')],
        lists: const [TodoList(id: 'tasks', title: 'Tasks A')],
        fullTasks: [taskA],
        saveOutbox: true,
      );
      await writer.saveCachedEndpointUrl('https://a.example/');
      await writer.saveSyncMetaBatch(
        groupsDeltaLink: 'ga',
        updateGroupsDeltaLink: true,
        taskDeltaLinks: const {'l1': 'ta'},
      );

      await otherWriter.persistSyncBatch(
        groups: const [ListGroup(id: 'g_1', title: 'Group B')],
        lists: const [TodoList(id: 'tasks', title: 'Tasks B')],
        fullTasks: [taskB],
        saveOutbox: true,
      );
      await otherWriter.saveCachedEndpointUrl('https://b.example/');
      await otherWriter.saveSyncMetaBatch(
        groupsDeltaLink: 'gb',
        updateGroupsDeltaLink: true,
        taskDeltaLinks: const {'l1': 'tb'},
      );

      await writer.deleteAccountRecords();

      expect(await db.entityDao.selectGroups('acct_a'), isEmpty);
      expect(await db.entityDao.selectLists('acct_a'), isEmpty);
      expect(await db.entityDao.selectTasks('acct_a'), isEmpty);
      expect(await db.entityDao.selectSteps('acct_a'), isEmpty);
      expect(await db.entityDao.selectAttachments('acct_a'), isEmpty);
      expect(await db.syncDao.selectOutbox('acct_a'), isEmpty);
      expect(await db.syncDao.selectAccountSyncState('acct_a'), isNull);
      expect(await db.syncDao.selectTaskDeltaLinks('acct_a'), isEmpty);

      await otherReader.preload();
      expect(otherReader.readCachedGroups().single.title, 'Group B');
      expect(otherReader.readCachedLists()!.single.title, 'Tasks B');
      expect(otherReader.readCachedTasks().single, taskB);
      expect(otherReader.outbox.ops, hasLength(1));
      expect(otherReader.loadGroupsDeltaLink(), 'gb');
      expect(otherReader.loadTaskDeltaLinks(), {'l1': 'tb'});
      expect(otherReader.loadCachedEndpointUrl(), 'https://b.example/');
    });

    test('deleteTask followed by a task upsert preserves strict sequential positions without ties', () async {
      final t1 = TaskItem(
        id: 't1',
        listId: 'tasks',
        title: 'First',
        createdAt: DateTime.utc(2026, 12, 17, 1),
      );
      final t2 = TaskItem(
        id: 't2',
        listId: 'tasks',
        title: 'Second',
        createdAt: DateTime.utc(2026, 12, 17, 2),
      );
      final t3 = TaskItem(
        id: 't3',
        listId: 'tasks',
        title: 'Third',
        createdAt: DateTime.utc(2026, 12, 17, 3),
      );

      await writer.saveTasks([t1, t2]);
      await writer.deleteTask('t1');
      await writer.persistSyncBatch(upsertTasks: [t3]);

      final rows = await db.entityDao.selectTasks('acct_a');
      expect(rows.map((r) => '${r.id}:${r.position}'), ['t2:0', 't3:1']);

      await reader.preload();
      expect(reader.readCachedTasks().map((t) => t.id), ['t2', 't3']);
    });
  });
}
