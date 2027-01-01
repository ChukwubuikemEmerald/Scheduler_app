import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:student_app_project/core/database/database_helper.dart';
import 'package:student_app_project/core/notifications/notification_service.dart';
import 'package:student_app_project/features/tasks/data/data_sources/task_data_source.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/data/models/task_reminder_occurrence.dart';
import 'package:student_app_project/features/tasks/data/repositories/task_repository_impl.dart';
import 'package:student_app_project/features/tasks/domain/task_reminder_calculator.dart';
import 'package:student_app_project/features/tasks/domain/task_reminder_scheduler.dart';
import 'package:student_app_project/features/tasks/domain/task_repository.dart';

class MockNotificationService extends Mock implements NotificationService {}

class MockTaskRepository extends Mock implements TaskRepository {}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late DatabaseHelper helper;
  late Database database;
  late TaskRepositoryImpl repository;
  late MockNotificationService notificationService;
  late DateTime currentNow;
  late TaskReminderScheduler scheduler;
  late String databaseName;
  const calculator = TaskReminderCalculator();

  setUp(() async {
    databaseName =
        'task_reminder_scheduler_${DateTime.now().microsecondsSinceEpoch}.db';
    await databaseFactory.deleteDatabase(databaseName);
    helper = DatabaseHelper(databaseName: databaseName);
    database = await helper.database;
    repository = TaskRepositoryImpl(
      dataSource: TaskDataSourceImpl(database: database),
    );
    notificationService = MockNotificationService();
    currentNow = DateTime.utc(2027, 4, 1, 9, 0);
    scheduler = TaskReminderScheduler(
      repository: repository,
      notificationService: notificationService,
      clock: () => currentNow,
    );

    when(
      () => notificationService.scheduleNotification(
        id: any(named: 'id'),
        title: any(named: 'title'),
        body: any(named: 'body'),
        scheduledAt: any(named: 'scheduledAt'),
        silent: any(named: 'silent'),
        payload: any(named: 'payload'),
      ),
    ).thenAnswer((_) async {});
    when(
      () => notificationService.cancelNotification(any()),
    ).thenAnswer((_) async {});
  });

  tearDown(() async {
    await helper.close();
    await databaseFactory.deleteDatabase(databaseName);
  });

  Future<Task> insertTask({
    String title = 'Submit assignment',
    DateTime? dueAt,
    TaskPriority priority = TaskPriority.medium,
    TaskReminderMode reminderMode = TaskReminderMode.automatic,
    TaskReminderInterval? manualReminderOffset,
  }) async {
    final task = Task(
      title: title,
      dueAt: dueAt,
      priority: priority,
      reminderMode: reminderMode,
      manualReminderOffset: manualReminderOffset,
      createdAt: currentNow,
      updatedAt: currentNow,
    );
    final id = await repository.insertTask(task);
    return Task(
      id: id,
      title: task.title,
      dueAt: task.dueAt,
      priority: task.priority,
      reminderMode: task.reminderMode,
      manualReminderOffset: task.manualReminderOffset,
      createdAt: task.createdAt,
      updatedAt: task.updatedAt,
    );
  }

  Task copyTask(
    Task task, {
    String? title,
    DateTime? dueAt,
    bool clearDueAt = false,
    TaskPriority? priority,
    TaskReminderMode? reminderMode,
    TaskReminderInterval? manualReminderOffset,
    bool clearManualReminderOffset = false,
  }) {
    return Task(
      id: task.id,
      title: title ?? task.title,
      description: task.description,
      dueAt: clearDueAt ? null : dueAt ?? task.dueAt,
      priority: priority ?? task.priority,
      isCompleted: task.isCompleted,
      completedAt: task.completedAt,
      courseId: task.courseId,
      reminderMode: reminderMode ?? task.reminderMode,
      manualReminderOffset: clearManualReminderOffset
          ? null
          : manualReminderOffset ?? task.manualReminderOffset,
      createdAt: task.createdAt,
      updatedAt: currentNow,
    );
  }

  test('rejects tasks without a persisted ID', () async {
    final unsaved = Task(
      title: 'Unsaved task',
      dueAt: currentNow.add(const Duration(hours: 3)),
      createdAt: currentNow,
      updatedAt: currentNow,
    );

    await expectLater(
      scheduler.reconcileTaskReminders(unsaved),
      throwsArgumentError,
    );
  });

  test('creates and schedules automatic high priority reminders and is idempotent', () async {
    final dueAt = currentNow.add(const Duration(hours: 4));
    final task = await insertTask(dueAt: dueAt, priority: TaskPriority.high);

    final first = await scheduler.reconcileTaskReminders(task);

    expect(first.hasFailures, isFalse);
    expect(first.scheduledKeys, ['auto_high_60m', 'auto_high_30m']);
    expect(first.unchangedKeys, isEmpty);
    expect(first.cancelledKeys, isEmpty);
    expect(first.expiredKeys, isEmpty);

    final stored = await repository.getReminderOccurrencesForTask(task.id!);
    expect(stored, hasLength(2));
    expect(stored.map((o) => o.reminderKey), ['auto_high_60m', 'auto_high_30m']);
    expect(
      stored.every((o) => o.status == TaskReminderStatus.scheduled),
      isTrue,
    );

    final id60 = calculator.notificationIdFor(
      taskId: task.id!,
      reminderKey: 'auto_high_60m',
    );
    final id30 = calculator.notificationIdFor(
      taskId: task.id!,
      reminderKey: 'auto_high_30m',
    );

    verify(
      () => notificationService.scheduleNotification(
        id: id60,
        title: 'Submit assignment',
        body: 'Due in 1 hour',
        scheduledAt: dueAt.subtract(const Duration(minutes: 60)),
        silent: false,
        payload: 'task:${task.id}:auto_high_60m',
      ),
    ).called(1);
    verify(
      () => notificationService.scheduleNotification(
        id: id30,
        title: 'Submit assignment',
        body: 'Due in 30 minutes',
        scheduledAt: dueAt.subtract(const Duration(minutes: 30)),
        silent: false,
        payload: 'task:${task.id}:auto_high_30m',
      ),
    ).called(1);

    // Repeating reconciliation produces no duplicates and no redundant OS calls.
    final second = await scheduler.reconcileTaskReminders(task);
    expect(second.hasFailures, isFalse);
    expect(second.scheduledKeys, isEmpty);
    expect(second.unchangedKeys, ['auto_high_60m', 'auto_high_30m']);
    expect(await repository.getReminderOccurrencesForTask(task.id!), hasLength(2));
    verifyNoMoreInteractions(notificationService);
  });

  test('updates existing occurrence in place when due date changes', () async {
    final originalDue = currentNow.add(const Duration(hours: 3));
    final task = await insertTask(dueAt: originalDue, priority: TaskPriority.medium);
    await scheduler.reconcileTaskReminders(task);

    final originalRow = (await repository.getReminderOccurrencesForTask(task.id!)).single;
    final movedDue = currentNow.add(const Duration(hours: 6));
    final updatedTask = copyTask(task, dueAt: movedDue);

    final result = await scheduler.reconcileTaskReminders(updatedTask);

    expect(result.hasFailures, isFalse);
    expect(result.scheduledKeys, ['auto_medium_30m']);

    final rows = await repository.getReminderOccurrencesForTask(task.id!);
    expect(rows, hasLength(1));
    expect(rows.single.id, originalRow.id);
    expect(rows.single.notificationId, originalRow.notificationId);
    expect(rows.single.scheduledAt, movedDue.subtract(const Duration(minutes: 30)));
    expect(rows.single.status, TaskReminderStatus.scheduled);

    verifyInOrder([
      () => notificationService.scheduleNotification(
        id: originalRow.notificationId,
        title: any(named: 'title'),
        body: any(named: 'body'),
        scheduledAt: originalDue.subtract(const Duration(minutes: 30)),
        silent: true,
        payload: any(named: 'payload'),
      ),
      () => notificationService.cancelNotification(originalRow.notificationId),
      () => notificationService.scheduleNotification(
        id: originalRow.notificationId,
        title: any(named: 'title'),
        body: any(named: 'body'),
        scheduledAt: movedDue.subtract(const Duration(minutes: 30)),
        silent: true,
        payload: any(named: 'payload'),
      ),
    ]);
  });

  test('cancels high priority audible reminders when changed to medium silent', () async {
    final dueAt = currentNow.add(const Duration(hours: 4));
    final task = await insertTask(dueAt: dueAt, priority: TaskPriority.high);
    await scheduler.reconcileTaskReminders(task);

    final id60 = calculator.notificationIdFor(
      taskId: task.id!,
      reminderKey: 'auto_high_60m',
    );
    final id30 = calculator.notificationIdFor(
      taskId: task.id!,
      reminderKey: 'auto_high_30m',
    );
    final mediumId = calculator.notificationIdFor(
      taskId: task.id!,
      reminderKey: 'auto_medium_30m',
    );

    final downgraded = copyTask(task, priority: TaskPriority.medium);
    final result = await scheduler.reconcileTaskReminders(downgraded);

    expect(result.hasFailures, isFalse);
    expect(result.cancelledKeys, ['auto_high_60m', 'auto_high_30m']);
    expect(result.scheduledKeys, ['auto_medium_30m']);

    final byKey = {
      for (final row in await repository.getReminderOccurrencesForTask(task.id!))
        row.reminderKey: row,
    };
    expect(byKey['auto_high_60m']?.status, TaskReminderStatus.cancelled);
    expect(byKey['auto_high_30m']?.status, TaskReminderStatus.cancelled);
    expect(byKey['auto_medium_30m']?.status, TaskReminderStatus.scheduled);

    verify(() => notificationService.cancelNotification(id60)).called(1);
    verify(() => notificationService.cancelNotification(id30)).called(1);
    verify(
      () => notificationService.scheduleNotification(
        id: mediumId,
        title: 'Submit assignment',
        body: 'Due in 30 minutes',
        scheduledAt: dueAt.subtract(const Duration(minutes: 30)),
        silent: true,
        payload: 'task:${task.id}:auto_medium_30m',
      ),
    ).called(1);
  });

  test('reactivates previously cancelled manual reminder without duplicate rows', () async {
    final dueAt = currentNow.add(const Duration(hours: 5));
    final task = await insertTask(
      dueAt: dueAt,
      reminderMode: TaskReminderMode.manual,
      manualReminderOffset: TaskReminderInterval.oneHour,
    );
    await scheduler.reconcileTaskReminders(task);

    await scheduler.reconcileTaskReminders(
      copyTask(task, manualReminderOffset: TaskReminderInterval.thirtyMinutes),
    );
    final restored = await scheduler.reconcileTaskReminders(task);

    expect(restored.hasFailures, isFalse);
    expect(restored.cancelledKeys, ['manual_30m']);
    expect(restored.scheduledKeys, ['manual_60m']);

    final byKey = {
      for (final row in await repository.getReminderOccurrencesForTask(task.id!))
        row.reminderKey: row,
    };
    expect(byKey, hasLength(2));
    expect(byKey['manual_60m']?.status, TaskReminderStatus.scheduled);
    expect(byKey['manual_30m']?.status, TaskReminderStatus.cancelled);
  });

  test('expires past occurrences and cancels future ones when reminders are removed', () async {
    final dueAt = currentNow.add(const Duration(minutes: 75));
    final task = await insertTask(dueAt: dueAt, priority: TaskPriority.high);
    await scheduler.reconcileTaskReminders(task);

    // Advance clock past the 60m reminder (dueAt - 60m = +15m) but before 30m (+45m).
    currentNow = currentNow.add(const Duration(minutes: 20));
    final result = await scheduler.reconcileTaskReminders(
      copyTask(task, reminderMode: TaskReminderMode.none),
    );

    expect(result.hasFailures, isFalse);
    expect(result.expiredKeys, ['auto_high_60m']);
    expect(result.cancelledKeys, ['auto_high_30m']);

    final byKey = {
      for (final row in await repository.getReminderOccurrencesForTask(task.id!))
        row.reminderKey: row,
    };
    expect(byKey['auto_high_60m']?.status, TaskReminderStatus.expired);
    expect(byKey['auto_high_30m']?.status, TaskReminderStatus.cancelled);
  });

  test('expires past active occurrence during reconciliation to prevent late delivery', () async {
    final dueAt = currentNow.add(const Duration(minutes: 75));
    final task = await insertTask(dueAt: dueAt, priority: TaskPriority.high);
    await scheduler.reconcileTaskReminders(task);

    currentNow = currentNow.add(const Duration(minutes: 20));
    final result = await scheduler.reconcileTaskReminders(task);

    expect(result.hasFailures, isFalse);
    expect(result.expiredKeys, ['auto_high_60m']);
    expect(result.unchangedKeys, ['auto_high_30m']);

    final byKey = {
      for (final row in await repository.getReminderOccurrencesForTask(task.id!))
        row.reminderKey: row,
    };
    expect(byKey['auto_high_60m']?.status, TaskReminderStatus.expired);
    expect(byKey['auto_high_30m']?.status, TaskReminderStatus.scheduled);
  });

  test('preserves fired occurrence for same schedule and reschedules if due date moves', () async {
    final originalDue = currentNow.add(const Duration(hours: 3));
    final task = await insertTask(dueAt: originalDue, priority: TaskPriority.medium);
    await scheduler.reconcileTaskReminders(task);
    final row = (await repository.getReminderOccurrencesForTask(task.id!)).single;
    await repository.updateReminderOccurrenceStatus(
      row.id!,
      TaskReminderStatus.fired,
    );

    final unchanged = await scheduler.reconcileTaskReminders(task);
    expect(unchanged.unchangedKeys, ['auto_medium_30m']);
    expect(
      (await repository.getReminderOccurrencesForTask(task.id!)).single.status,
      TaskReminderStatus.fired,
    );

    final newDue = currentNow.add(const Duration(hours: 6));
    final moved = await scheduler.reconcileTaskReminders(
      copyTask(task, dueAt: newDue),
    );
    expect(moved.scheduledKeys, ['auto_medium_30m']);
    final updatedRow = (await repository.getReminderOccurrencesForTask(task.id!)).single;
    expect(updatedRow.status, TaskReminderStatus.scheduled);
    expect(updatedRow.scheduledAt, newDue.subtract(const Duration(minutes: 30)));
  });

  test('isolates OS scheduling failures, keeps row pending, and retries safely', () async {
    final dueAt = currentNow.add(const Duration(hours: 4));
    final task = await insertTask(dueAt: dueAt, priority: TaskPriority.high);
    final id60 = calculator.notificationIdFor(
      taskId: task.id!,
      reminderKey: 'auto_high_60m',
    );
    final id30 = calculator.notificationIdFor(
      taskId: task.id!,
      reminderKey: 'auto_high_30m',
    );

    var failFirst = true;
    when(
      () => notificationService.scheduleNotification(
        id: id60,
        title: any(named: 'title'),
        body: any(named: 'body'),
        scheduledAt: any(named: 'scheduledAt'),
        silent: any(named: 'silent'),
        payload: any(named: 'payload'),
      ),
    ).thenAnswer((_) async {
      if (failFirst) {
        failFirst = false;
        throw Exception('OS scheduler unavailable');
      }
    });

    final first = await scheduler.reconcileTaskReminders(task);
    expect(first.hasFailures, isTrue);
    expect(first.failures.map((f) => f.reminderKey), ['auto_high_60m']);
    expect(first.scheduledKeys, ['auto_high_30m']);

    final afterFailure = {
      for (final row in await repository.getReminderOccurrencesForTask(task.id!))
        row.reminderKey: row,
    };
    expect(afterFailure['auto_high_60m']?.status, TaskReminderStatus.pending);
    expect(afterFailure['auto_high_30m']?.status, TaskReminderStatus.scheduled);

    final retry = await scheduler.reconcileTaskReminders(task);
    expect(retry.hasFailures, isFalse);
    expect(retry.scheduledKeys, ['auto_high_60m']);
    expect(retry.unchangedKeys, ['auto_high_30m']);

    final afterRetry = await repository.getReminderOccurrencesForTask(task.id!);
    expect(afterRetry, hasLength(2));
    expect(
      afterRetry.every((r) => r.status == TaskReminderStatus.scheduled),
      isTrue,
    );
    verify(
      () => notificationService.scheduleNotification(
        id: id30,
        title: any(named: 'title'),
        body: any(named: 'body'),
        scheduledAt: any(named: 'scheduledAt'),
        silent: any(named: 'silent'),
        payload: any(named: 'payload'),
      ),
    ).called(1);
  });

  test('keeps occurrence active when OS cancellation fails and retries cleanly', () async {
    final dueAt = currentNow.add(const Duration(hours: 3));
    final task = await insertTask(dueAt: dueAt, priority: TaskPriority.medium);
    await scheduler.reconcileTaskReminders(task);
    final row = (await repository.getReminderOccurrencesForTask(task.id!)).single;

    var failCancel = true;
    when(() => notificationService.cancelNotification(row.notificationId))
        .thenAnswer((_) async {
          if (failCancel) {
            failCancel = false;
            throw Exception('cancel failed');
          }
        });

    final first = await scheduler.cancelTaskReminders(task.id!);
    expect(first.hasFailures, isTrue);
    expect(first.cancelledKeys, isEmpty);
    expect(
      (await repository.getReminderOccurrencesForTask(task.id!)).single.status,
      TaskReminderStatus.scheduled,
    );

    final retry = await scheduler.cancelTaskReminders(task.id!);
    expect(retry.hasFailures, isFalse);
    expect(retry.cancelledKeys, ['auto_medium_30m']);
    expect(
      (await repository.getReminderOccurrencesForTask(task.id!)).single.status,
      TaskReminderStatus.cancelled,
    );
  });

  test('cancelTaskReminders cancels future, expires past, and leaves fired untouched', () async {
    final dueAt = currentNow.add(const Duration(hours: 4));
    final task = await insertTask(dueAt: dueAt, priority: TaskPriority.high);
    final pastId = calculator.notificationIdFor(
      taskId: task.id!,
      reminderKey: 'manual_180m',
    );
    final firedId = calculator.notificationIdFor(
      taskId: task.id!,
      reminderKey: 'manual_1440m',
    );
    await repository.createReminderOccurrences([
      TaskReminderOccurrence(
        taskId: task.id!,
        reminderKey: 'auto_medium_30m',
        scheduledAt: currentNow.add(const Duration(hours: 2)),
        notificationId: calculator.notificationIdFor(
          taskId: task.id!,
          reminderKey: 'auto_medium_30m',
        ),
        status: TaskReminderStatus.scheduled,
      ),
      TaskReminderOccurrence(
        taskId: task.id!,
        reminderKey: 'manual_180m',
        scheduledAt: currentNow.subtract(const Duration(minutes: 5)),
        notificationId: pastId,
        status: TaskReminderStatus.pending,
      ),
      TaskReminderOccurrence(
        taskId: task.id!,
        reminderKey: 'manual_1440m',
        scheduledAt: currentNow.subtract(const Duration(days: 1)),
        notificationId: firedId,
        status: TaskReminderStatus.fired,
      ),
    ]);

    final result = await scheduler.cancelTaskReminders(task.id!);
    expect(result.hasFailures, isFalse);
    expect(result.cancelledKeys, ['auto_medium_30m']);
    expect(result.expiredKeys, ['manual_180m']);

    final byKey = {
      for (final row in await repository.getReminderOccurrencesForTask(task.id!))
        row.reminderKey: row,
    };
    expect(byKey['auto_medium_30m']?.status, TaskReminderStatus.cancelled);
    expect(byKey['manual_180m']?.status, TaskReminderStatus.expired);
    expect(byKey['manual_1440m']?.status, TaskReminderStatus.fired);
    verifyNever(() => notificationService.cancelNotification(firedId));
  });

  group('separate repository update failure recovery', () {
    late MockTaskRepository mockRepo;
    late TaskReminderScheduler mockScheduler;

    setUp(() {
      mockRepo = MockTaskRepository();
      mockScheduler = TaskReminderScheduler(
        repository: mockRepo,
        notificationService: notificationService,
        clock: () => currentNow,
      );
    });

    test('sets status to pending before updating schedule and does not reschedule on failure', () async {
      final oldDue = currentNow.add(const Duration(hours: 3));
      final newDue = currentNow.add(const Duration(hours: 6));
      final task = Task(
        id: 7,
        title: 'Lab report',
        dueAt: newDue,
        priority: TaskPriority.medium,
        createdAt: currentNow,
        updatedAt: currentNow,
      );
      final notificationId = calculator.notificationIdFor(
        taskId: 7,
        reminderKey: 'auto_medium_30m',
      );
      when(() => mockRepo.getReminderOccurrencesForTask(7)).thenAnswer(
        (_) async => [
          TaskReminderOccurrence(
            id: 11,
            taskId: 7,
            reminderKey: 'auto_medium_30m',
            scheduledAt: oldDue.subtract(const Duration(minutes: 30)),
            notificationId: notificationId,
            status: TaskReminderStatus.scheduled,
          ),
        ],
      );
      when(
        () => mockRepo.updateReminderOccurrenceStatus(
          11,
          TaskReminderStatus.pending,
        ),
      ).thenAnswer((_) async {});
      when(
        () => mockRepo.updateReminderOccurrenceSchedule(
          11,
          scheduledAt: newDue.subtract(const Duration(minutes: 30)),
          notificationId: notificationId,
        ),
      ).thenThrow(StateError('db write failed'));

      final result = await mockScheduler.reconcileTaskReminders(task);
      expect(result.hasFailures, isTrue);
      expect(result.scheduledKeys, isEmpty);

      verifyInOrder([
        () => notificationService.cancelNotification(notificationId),
        () => mockRepo.updateReminderOccurrenceStatus(
          11,
          TaskReminderStatus.pending,
        ),
        () => mockRepo.updateReminderOccurrenceSchedule(
          11,
          scheduledAt: newDue.subtract(const Duration(minutes: 30)),
          notificationId: notificationId,
        ),
      ]);
      verifyNever(
        () => notificationService.scheduleNotification(
          id: any(named: 'id'),
          title: any(named: 'title'),
          body: any(named: 'body'),
          scheduledAt: any(named: 'scheduledAt'),
          silent: any(named: 'silent'),
          payload: any(named: 'payload'),
        ),
      );
      verifyNever(
        () => mockRepo.updateReminderOccurrenceStatus(
          11,
          TaskReminderStatus.scheduled,
        ),
      );
    });

    test('does not schedule OS notification if batch occurrence creation fails', () async {
      final task = Task(
        id: 9,
        title: 'Quiz',
        dueAt: currentNow.add(const Duration(hours: 3)),
        priority: TaskPriority.medium,
        createdAt: currentNow,
        updatedAt: currentNow,
      );
      when(() => mockRepo.getReminderOccurrencesForTask(9))
          .thenAnswer((_) async => const []);
      when(() => mockRepo.createReminderOccurrences(any()))
          .thenThrow(StateError('insert failed'));

      final result = await mockScheduler.reconcileTaskReminders(task);
      expect(result.hasFailures, isTrue);
      expect(result.failures.single.reminderKey, 'auto_medium_30m');
      verifyNever(
        () => notificationService.scheduleNotification(
          id: any(named: 'id'),
          title: any(named: 'title'),
          body: any(named: 'body'),
          scheduledAt: any(named: 'scheduledAt'),
          silent: any(named: 'silent'),
          payload: any(named: 'payload'),
        ),
      );
    });

    test('reports failure when promoting to scheduled fails after OS schedule', () async {
      final dueAt = currentNow.add(const Duration(hours: 3));
      final task = Task(
        id: 10,
        title: 'Reading',
        dueAt: dueAt,
        priority: TaskPriority.medium,
        createdAt: currentNow,
        updatedAt: currentNow,
      );
      final notificationId = calculator.notificationIdFor(
        taskId: 10,
        reminderKey: 'auto_medium_30m',
      );
      when(() => mockRepo.getReminderOccurrencesForTask(10)).thenAnswer(
        (_) async => [
          TaskReminderOccurrence(
            id: 21,
            taskId: 10,
            reminderKey: 'auto_medium_30m',
            scheduledAt: dueAt.subtract(const Duration(minutes: 30)),
            notificationId: notificationId,
            status: TaskReminderStatus.pending,
          ),
        ],
      );
      when(
        () => mockRepo.updateReminderOccurrenceStatus(
          21,
          TaskReminderStatus.scheduled,
        ),
      ).thenThrow(StateError('status update failed'));

      final result = await mockScheduler.reconcileTaskReminders(task);
      expect(result.hasFailures, isTrue);
      expect(result.scheduledKeys, isEmpty);
      verify(
        () => notificationService.scheduleNotification(
          id: notificationId,
          title: 'Reading',
          body: 'Due in 30 minutes',
          scheduledAt: dueAt.subtract(const Duration(minutes: 30)),
          silent: true,
          payload: 'task:10:auto_medium_30m',
        ),
      ).called(1);
    });

    test('cancels old notification ID when replacing a pending row whose ID changed', () async {
      final dueAt = currentNow.add(const Duration(hours: 3));
      final task = Task(
        id: 12,
        title: 'Essay',
        dueAt: dueAt,
        priority: TaskPriority.medium,
        createdAt: currentNow,
        updatedAt: currentNow,
      );
      final canonicalId = calculator.notificationIdFor(
        taskId: 12,
        reminderKey: 'auto_medium_30m',
      );
      const legacyId = 4242;
      when(() => mockRepo.getReminderOccurrencesForTask(12)).thenAnswer(
        (_) async => [
          TaskReminderOccurrence(
            id: 31,
            taskId: 12,
            reminderKey: 'auto_medium_30m',
            scheduledAt: dueAt.subtract(const Duration(minutes: 30)),
            notificationId: legacyId,
            status: TaskReminderStatus.pending,
          ),
        ],
      );
      when(
        () => mockRepo.updateReminderOccurrenceSchedule(
          31,
          scheduledAt: dueAt.subtract(const Duration(minutes: 30)),
          notificationId: canonicalId,
        ),
      ).thenAnswer((_) async {});
      when(
        () => mockRepo.updateReminderOccurrenceStatus(
          31,
          TaskReminderStatus.scheduled,
        ),
      ).thenAnswer((_) async {});

      final result = await mockScheduler.reconcileTaskReminders(task);
      expect(result.hasFailures, isFalse);
      expect(result.scheduledKeys, ['auto_medium_30m']);

      verifyInOrder([
        () => notificationService.cancelNotification(legacyId),
        () => mockRepo.updateReminderOccurrenceSchedule(
          31,
          scheduledAt: dueAt.subtract(const Duration(minutes: 30)),
          notificationId: canonicalId,
        ),
        () => notificationService.scheduleNotification(
          id: canonicalId,
          title: 'Essay',
          body: 'Due in 30 minutes',
          scheduledAt: dueAt.subtract(const Duration(minutes: 30)),
          silent: true,
          payload: 'task:12:auto_medium_30m',
        ),
        () => mockRepo.updateReminderOccurrenceStatus(
          31,
          TaskReminderStatus.scheduled,
        ),
      ]);
    });
  });

  group('OS pending notification recovery and timezone rescheduling', () {
    test('restores scheduled occurrence missing from OS pending IDs without duplicates', () async {
      final dueAt = currentNow.add(const Duration(hours: 4));
      final task = await insertTask(dueAt: dueAt, priority: TaskPriority.high);
      await scheduler.reconcileTaskReminders(task);

      final id60 = calculator.notificationIdFor(
        taskId: task.id!,
        reminderKey: 'auto_high_60m',
      );
      final id30 = calculator.notificationIdFor(
        taskId: task.id!,
        reminderKey: 'auto_high_30m',
      );
      clearInteractions(notificationService);

      // Only the 30m notification still exists in the OS queue; 60m was dropped.
      final result = await scheduler.reconcileTaskReminders(
        task,
        pendingOsNotificationIds: {id30},
      );
      expect(result.hasFailures, isFalse);
      expect(result.scheduledKeys, ['auto_high_60m']);
      expect(result.unchangedKeys, ['auto_high_30m']);

      final rows = await repository.getReminderOccurrencesForTask(task.id!);
      expect(rows, hasLength(2));
      expect(
        rows.every((row) => row.status == TaskReminderStatus.scheduled),
        isTrue,
      );
      verify(
        () => notificationService.scheduleNotification(
          id: id60,
          title: 'Submit assignment',
          body: 'Due in 1 hour',
          scheduledAt: dueAt.subtract(const Duration(minutes: 60)),
          silent: false,
          payload: 'task:${task.id}:auto_high_60m',
        ),
      ).called(1);
      verifyNever(() => notificationService.cancelNotification(id60));
      verifyNever(
        () => notificationService.scheduleNotification(
          id: id30,
          title: any(named: 'title'),
          body: any(named: 'body'),
          scheduledAt: any(named: 'scheduledAt'),
          silent: any(named: 'silent'),
          payload: any(named: 'payload'),
        ),
      );
    });

    test('forceReschedule cancels and reschedules active future rows while preserving fired and expiring past', () async {
      final dueAt = currentNow.add(const Duration(minutes: 75));
      final task = await insertTask(dueAt: dueAt, priority: TaskPriority.high);
      await scheduler.reconcileTaskReminders(task);

      final id60 = calculator.notificationIdFor(
        taskId: task.id!,
        reminderKey: 'auto_high_60m',
      );
      final id30 = calculator.notificationIdFor(
        taskId: task.id!,
        reminderKey: 'auto_high_30m',
      );
      final firedId = calculator.notificationIdFor(
        taskId: task.id!,
        reminderKey: 'manual_1440m',
      );
      await repository.createReminderOccurrences([
        TaskReminderOccurrence(
          taskId: task.id!,
          reminderKey: 'manual_1440m',
          scheduledAt: currentNow.subtract(const Duration(hours: 2)),
          notificationId: firedId,
          status: TaskReminderStatus.fired,
        ),
      ]);
      // Advance past the 60m reminder (+15m) so only 30m (+45m) remains future.
      currentNow = currentNow.add(const Duration(minutes: 20));
      clearInteractions(notificationService);

      final result = await scheduler.reconcileTaskReminders(
        task,
        pendingOsNotificationIds: {id60, id30},
        forceReschedule: true,
      );
      expect(result.hasFailures, isFalse);
      expect(result.expiredKeys, ['auto_high_60m']);
      expect(result.scheduledKeys, ['auto_high_30m']);

      final byKey = {
        for (final row in await repository.getReminderOccurrencesForTask(task.id!))
          row.reminderKey: row,
      };
      expect(byKey['auto_high_60m']?.status, TaskReminderStatus.expired);
      expect(byKey['auto_high_30m']?.status, TaskReminderStatus.scheduled);
      expect(byKey['manual_1440m']?.status, TaskReminderStatus.fired);
      verifyInOrder([
        () => notificationService.cancelNotification(id60),
        () => notificationService.cancelNotification(id30),
        () => notificationService.scheduleNotification(
          id: id30,
          title: 'Submit assignment',
          body: 'Due in 30 minutes',
          scheduledAt: dueAt.subtract(const Duration(minutes: 30)),
          silent: false,
          payload: 'task:${task.id}:auto_high_30m',
        ),
      ]);
      verifyNever(() => notificationService.cancelNotification(firedId));
    });

    test('forceReschedule leaves row pending when OS rescheduling fails', () async {
      final dueAt = currentNow.add(const Duration(hours: 4));
      final task = await insertTask(dueAt: dueAt, priority: TaskPriority.medium);
      await scheduler.reconcileTaskReminders(task);
      final id = calculator.notificationIdFor(
        taskId: task.id!,
        reminderKey: 'auto_medium_30m',
      );
      when(
        () => notificationService.scheduleNotification(
          id: id,
          title: any(named: 'title'),
          body: any(named: 'body'),
          scheduledAt: any(named: 'scheduledAt'),
          silent: any(named: 'silent'),
          payload: any(named: 'payload'),
        ),
      ).thenThrow(Exception('tz reschedule failed'));

      final result = await scheduler.reconcileTaskReminders(
        task,
        pendingOsNotificationIds: {id},
        forceReschedule: true,
      );
      expect(result.hasFailures, isTrue);
      expect(result.scheduledKeys, isEmpty);
      expect(
        (await repository.getReminderOccurrencesForTask(task.id!)).single.status,
        TaskReminderStatus.pending,
      );
    });

    test('forceReschedule preserves fired status even when fired occurrence matches desired reminder', () async {
      final dueAt = currentNow.add(const Duration(hours: 4));
      final task = await insertTask(dueAt: dueAt, priority: TaskPriority.medium);
      await scheduler.reconcileTaskReminders(task);
      final row = (await repository.getReminderOccurrencesForTask(task.id!)).single;
      await repository.updateReminderOccurrenceStatus(
        row.id!,
        TaskReminderStatus.fired,
      );
      clearInteractions(notificationService);

      final result = await scheduler.reconcileTaskReminders(
        task,
        pendingOsNotificationIds: const {},
        forceReschedule: true,
      );
      expect(result.hasFailures, isFalse);
      expect(result.unchangedKeys, ['auto_medium_30m']);
      expect(
        (await repository.getReminderOccurrencesForTask(task.id!)).single.status,
        TaskReminderStatus.fired,
      );
      verifyNever(() => notificationService.cancelNotification(any()));
      verifyNever(
        () => notificationService.scheduleNotification(
          id: any(named: 'id'),
          title: any(named: 'title'),
          body: any(named: 'body'),
          scheduledAt: any(named: 'scheduledAt'),
          silent: any(named: 'silent'),
          payload: any(named: 'payload'),
        ),
      );
    });
  });
}
