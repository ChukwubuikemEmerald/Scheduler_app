import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:student_app_project/core/database/database_helper.dart';
import 'package:student_app_project/features/tasks/data/data_sources/task_data_source.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/data/models/task_reminder_occurrence.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late DatabaseHelper helper;
  late Database database;
  late TaskDataSourceImpl dataSource;
  late String databaseName;
  late int courseId;

  setUp(() async {
    databaseName =
        'task_data_source_${DateTime.now().microsecondsSinceEpoch}.db';
    await databaseFactory.deleteDatabase(databaseName);
    helper = DatabaseHelper(databaseName: databaseName);
    database = await helper.database;
    dataSource = TaskDataSourceImpl(database: database);
    courseId = await database.insert('courses', {
      'sync_id': 'course-$databaseName',
      'code': 'CSC101',
      'name': 'Computing',
    });
  });

  tearDown(() async {
    await helper.close();
    await databaseFactory.deleteDatabase(databaseName);
  });

  test(
    'persists Task CRUD and course-filtered lists while preserving IDs',
    () async {
      final associatedTask = _task(
        title: 'Submit report',
        courseId: courseId,
        description: 'Initial description',
        dueAt: DateTime.utc(2027, 1, 15, 17),
        priority: TaskPriority.high,
        reminderMode: TaskReminderMode.manual,
        manualReminderOffset: TaskReminderInterval.threeHours,
      );
      final unassociatedTask = _task(title: 'Read chapter');

      final associatedId = await dataSource.insertTask(associatedTask);
      final unassociatedId = await dataSource.insertTask(unassociatedTask);

      expect(
        (await dataSource.getTaskById(associatedId))?.title,
        'Submit report',
      );
      expect(await dataSource.getTaskById(-1), isNull);
      expect((await dataSource.getTasks()).map((task) => task.id), [
        associatedId,
        unassociatedId,
      ]);
      expect(
        (await dataSource.getTasksForCourse(courseId)).map((task) => task.id),
        [associatedId],
      );
      expect(await dataSource.getTasksForCourse(-1), isEmpty);

      final updatedTask = _task(
        id: associatedId,
        title: 'Submit revised report',
        courseId: courseId,
        isCompleted: true,
        completedAt: DateTime.utc(2027, 1, 14, 15),
      );
      await dataSource.updateTask(updatedTask);

      final stored = (await dataSource.getTaskById(associatedId))!;
      expect(stored.id, associatedId);
      expect(stored.title, 'Submit revised report');
      expect(stored.description, isNull);
      expect(stored.dueAt, isNull);
      expect(stored.priority, TaskPriority.medium);
      expect(stored.isCompleted, isTrue);
      expect(stored.completedAt, DateTime.utc(2027, 1, 14, 15));
      expect(stored.reminderMode, TaskReminderMode.automatic);
      expect(stored.manualReminderOffset, isNull);

      final occurrence = _occurrence(
        taskId: associatedId,
        reminderKey: 'first',
        notificationId: 5001,
      );
      await dataSource.createReminderOccurrences([occurrence]);

      expect(await dataSource.deleteTask(associatedId), isTrue);
      expect(await dataSource.getTaskById(associatedId), isNull);
      expect(
        await dataSource.getReminderOccurrencesForTask(associatedId),
        isEmpty,
      );
      expect(await dataSource.deleteTask(associatedId), isFalse);
      expect(await dataSource.getTaskById(unassociatedId), isNotNull);
    },
  );

  test('rejects updates without an ID or for a missing task', () async {
    await expectLater(
      dataSource.updateTask(_task(title: 'No local ID')),
      throwsA(isA<ArgumentError>()),
    );
    await expectLater(
      dataSource.updateTask(_task(id: 999, title: 'Missing task')),
      throwsA(isA<StateError>()),
    );
  });

  test(
    'creates and retrieves multiple reminder occurrences for one task',
    () async {
      final taskId = await dataSource.insertTask(
        _task(title: 'High priority task'),
      );
      final occurrences = [
        _occurrence(
          taskId: taskId,
          reminderKey: 'high-primary',
          notificationId: 5101,
          scheduledAt: DateTime.utc(2027, 1, 14, 17),
        ),
        _occurrence(
          taskId: taskId,
          reminderKey: 'high-secondary',
          notificationId: 5102,
          scheduledAt: DateTime.utc(2027, 1, 15, 9),
        ),
      ];

      final created = await dataSource.createReminderOccurrences(occurrences);
      final retrieved = await dataSource.getReminderOccurrencesForTask(taskId);

      expect(created, hasLength(2));
      expect(created.every((occurrence) => occurrence.id != null), isTrue);
      expect(retrieved.map((occurrence) => occurrence.reminderKey), [
        'high-primary',
        'high-secondary',
      ]);
      expect(retrieved.map((occurrence) => occurrence.notificationId), [
        5101,
        5102,
      ]);
      expect(retrieved.first.scheduledAt, DateTime.utc(2027, 1, 14, 17));
      expect(
        retrieved.every((item) => item.status == TaskReminderStatus.pending),
        isTrue,
      );
      expect(await dataSource.createReminderOccurrences([]), isEmpty);
    },
  );

  test('duplicate occurrence creation fails atomically', () async {
    final taskId = await dataSource.insertTask(_task(title: 'Unique reminder'));
    final duplicateOccurrences = [
      _occurrence(
        taskId: taskId,
        reminderKey: 'same-key',
        notificationId: 5201,
      ),
      _occurrence(
        taskId: taskId,
        reminderKey: 'same-key',
        notificationId: 5202,
      ),
    ];

    await expectLater(
      dataSource.createReminderOccurrences(duplicateOccurrences),
      throwsA(isA<DatabaseException>()),
    );
    expect(await dataSource.getReminderOccurrencesForTask(taskId), isEmpty);
  });

  test(
    'updates occurrence status and schedule and retrieves active items',
    () async {
      final taskId = await dataSource.insertTask(
        _task(title: 'Reminder lifecycle'),
      );
      final created = await dataSource.createReminderOccurrences([
        _occurrence(
          taskId: taskId,
          reminderKey: 'pending',
          notificationId: 5301,
        ),
        _occurrence(
          taskId: taskId,
          reminderKey: 'scheduled',
          notificationId: 5302,
        ),
        _occurrence(taskId: taskId, reminderKey: 'fired', notificationId: 5303),
      ]);

      await dataSource.updateReminderOccurrenceStatus(
        created[1].id!,
        TaskReminderStatus.scheduled,
      );
      await dataSource.updateReminderOccurrenceStatus(
        created[2].id!,
        TaskReminderStatus.fired,
      );
      final newScheduledAt = DateTime.utc(2027, 1, 20, 8, 30);
      await dataSource.updateReminderOccurrenceSchedule(
        created[1].id!,
        scheduledAt: newScheduledAt,
        notificationId: 5399,
      );

      final active = await dataSource
          .getPendingAndScheduledReminderOccurrences();
      expect(active.map((item) => item.reminderKey), ['pending', 'scheduled']);
      final scheduled = active.singleWhere((item) => item.id == created[1].id);
      expect(scheduled.scheduledAt, newScheduledAt);
      expect(scheduled.notificationId, 5399);
      expect(
        await dataSource.getPendingAndScheduledReminderOccurrences(
          taskId: taskId,
        ),
        hasLength(2),
      );

      await expectLater(
        dataSource.updateReminderOccurrenceStatus(
          999,
          TaskReminderStatus.fired,
        ),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        dataSource.updateReminderOccurrenceSchedule(
          999,
          scheduledAt: newScheduledAt,
          notificationId: 5400,
        ),
        throwsA(isA<StateError>()),
      );
    },
  );

  test('deletes occurrences for a task explicitly', () async {
    final taskId = await dataSource.insertTask(
      _task(title: 'Delete occurrences'),
    );
    await dataSource.createReminderOccurrences([
      _occurrence(taskId: taskId, reminderKey: 'one', notificationId: 5501),
      _occurrence(taskId: taskId, reminderKey: 'two', notificationId: 5502),
    ]);

    expect(await dataSource.deleteReminderOccurrencesForTask(taskId), 2);
    expect(await dataSource.getReminderOccurrencesForTask(taskId), isEmpty);
    expect(await dataSource.deleteReminderOccurrencesForTask(taskId), 0);
  });

  test(
    'atomically deletes task and queues pending notification cancellations',
    () async {
      final taskId = await dataSource.insertTask(
        _task(title: 'Delete with pending cancels'),
      );
      await dataSource.createReminderOccurrences([
        _occurrence(taskId: taskId, reminderKey: 'one', notificationId: 6101),
        _occurrence(taskId: taskId, reminderKey: 'two', notificationId: 6102),
      ]);
      final queuedAt = DateTime.utc(2027, 4, 1, 10, 0);

      expect(
        await dataSource.deleteTaskAndQueuePendingCancellations(
          999,
          notificationIds: const [6999],
          queuedAt: queuedAt,
        ),
        isFalse,
      );
      expect(await dataSource.getPendingNotificationCancellations(), isEmpty);

      expect(
        await dataSource.deleteTaskAndQueuePendingCancellations(
          taskId,
          notificationIds: const [6102, 6101, 6102],
          queuedAt: queuedAt,
        ),
        isTrue,
      );
      expect(await dataSource.getTaskById(taskId), isNull);
      expect(await dataSource.getReminderOccurrencesForTask(taskId), isEmpty);
      expect(await dataSource.getPendingNotificationCancellations(), [
        6101,
        6102,
      ]);

      await dataSource.removePendingNotificationCancellation(6101);
      expect(await dataSource.getPendingNotificationCancellations(), [6102]);
      await dataSource.removePendingNotificationCancellation(6101);
      expect(await dataSource.getPendingNotificationCancellations(), [6102]);
    },
  );
}

Task _task({
  int? id,
  required String title,
  String? description,
  DateTime? dueAt,
  int? courseId,
  TaskPriority priority = TaskPriority.medium,
  bool isCompleted = false,
  DateTime? completedAt,
  TaskReminderMode reminderMode = TaskReminderMode.automatic,
  TaskReminderInterval? manualReminderOffset,
}) {
  return Task(
    id: id,
    title: title,
    description: description,
    dueAt: dueAt,
    courseId: courseId,
    priority: priority,
    isCompleted: isCompleted,
    completedAt: completedAt,
    reminderMode: reminderMode,
    manualReminderOffset: manualReminderOffset,
    createdAt: DateTime.utc(2026, 12, 1),
    updatedAt: DateTime.utc(2026, 12, 1),
  );
}

TaskReminderOccurrence _occurrence({
  int? id,
  required int taskId,
  required String reminderKey,
  required int notificationId,
  DateTime? scheduledAt,
  TaskReminderStatus status = TaskReminderStatus.pending,
}) {
  return TaskReminderOccurrence(
    id: id,
    taskId: taskId,
    reminderKey: reminderKey,
    scheduledAt: scheduledAt ?? DateTime.utc(2027, 1, 15, 10),
    notificationId: notificationId,
    status: status,
  );
}
