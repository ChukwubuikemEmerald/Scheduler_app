import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:student_app_project/core/database/database_helper.dart';
import 'package:student_app_project/core/notifications/notification_service.dart';
import 'package:student_app_project/features/courses/data/data_sources/datasource_interface.dart';
import 'package:student_app_project/features/tasks/data/data_sources/task_data_source.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/data/models/task_reminder_occurrence.dart';
import 'package:student_app_project/features/tasks/data/repositories/task_repository_impl.dart';
import 'package:student_app_project/features/tasks/domain/task_reminder_calculator.dart';
import 'package:student_app_project/features/tasks/domain/task_reminder_scheduler.dart';
import 'package:student_app_project/features/tasks/domain/task_service.dart';
import 'package:student_app_project/features/tasks/domain/task_validator.dart';

class MockNotificationService extends Mock implements NotificationService {}

class MockCourseRepository extends Mock implements CourseRepository {}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late DatabaseHelper helper;
  late Database database;
  late TaskRepositoryImpl repository;
  late MockCourseRepository courseRepository;
  late MockNotificationService notificationService;
  late TaskReminderScheduler scheduler;
  late TaskService service;
  late DateTime currentNow;
  late String databaseName;
  const calculator = TaskReminderCalculator();

  setUp(() async {
    databaseName =
        'task_service_lifecycle_${DateTime.now().microsecondsSinceEpoch}.db';
    await databaseFactory.deleteDatabase(databaseName);
    helper = DatabaseHelper(databaseName: databaseName);
    database = await helper.database;
    repository = TaskRepositoryImpl(
      dataSource: TaskDataSourceImpl(database: database),
    );
    courseRepository = MockCourseRepository();
    notificationService = MockNotificationService();
    currentNow = DateTime.utc(2027, 4, 1, 9, 0);
    scheduler = TaskReminderScheduler(
      repository: repository,
      notificationService: notificationService,
      clock: () => currentNow,
    );
    service = TaskService(
      repository: repository,
      courseRepository: courseRepository,
      validator: const TaskValidator(),
      reminderScheduler: scheduler,
      clock: () => currentNow,
    );

    when(() => courseRepository.getCourses()).thenAnswer((_) async => const []);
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

  Task copyTask(
    Task task, {
    DateTime? dueAt,
    TaskPriority? priority,
    TaskReminderMode? reminderMode,
    TaskReminderInterval? manualReminderOffset,
    bool clearManualReminderOffset = false,
  }) {
    return Task(
      id: task.id,
      title: task.title,
      description: task.description,
      dueAt: dueAt ?? task.dueAt,
      priority: priority ?? task.priority,
      isCompleted: task.isCompleted,
      completedAt: task.completedAt,
      courseId: task.courseId,
      reminderMode: reminderMode ?? task.reminderMode,
      manualReminderOffset: clearManualReminderOffset
          ? null
          : manualReminderOffset ?? task.manualReminderOffset,
      createdAt: task.createdAt,
      updatedAt: task.updatedAt,
    );
  }

  test('create schedules reminders only when a due date is present', () async {
    final withoutDueId = await service.createTask(
      Task(
        title: 'No due date',
        reminderMode: TaskReminderMode.none,
        createdAt: currentNow,
        updatedAt: currentNow,
      ),
    );
    expect(
      await repository.getReminderOccurrencesForTask(withoutDueId),
      isEmpty,
    );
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

    final dueAt = currentNow.add(const Duration(hours: 4));
    final withDueId = await service.createTask(
      Task(
        title: 'Has due date',
        dueAt: dueAt,
        priority: TaskPriority.high,
        createdAt: currentNow,
        updatedAt: currentNow,
      ),
    );
    final rows = await repository.getReminderOccurrencesForTask(withDueId);
    expect(rows.map((r) => r.reminderKey), ['auto_high_60m', 'auto_high_30m']);
    expect(rows.every((r) => r.status == TaskReminderStatus.scheduled), isTrue);
  });

  test('update reconciles due date, priority, and reminder config changes', () async {
    final initialDue = currentNow.add(const Duration(hours: 4));
    final id = await service.createTask(
      Task(
        title: 'Study exam',
        dueAt: initialDue,
        priority: TaskPriority.high,
        createdAt: currentNow,
        updatedAt: currentNow,
      ),
    );
    final created = (await service.getTaskById(id))!;

    // Update due date and priority (high -> medium silent).
    final movedDue = currentNow.add(const Duration(hours: 6));
    await service.updateTask(
      copyTask(created, dueAt: movedDue, priority: TaskPriority.medium),
    );
    var byKey = {
      for (final row in await repository.getReminderOccurrencesForTask(id))
        row.reminderKey: row,
    };
    expect(byKey['auto_high_60m']?.status, TaskReminderStatus.cancelled);
    expect(byKey['auto_high_30m']?.status, TaskReminderStatus.cancelled);
    expect(byKey['auto_medium_30m']?.status, TaskReminderStatus.scheduled);
    expect(
      byKey['auto_medium_30m']?.scheduledAt,
      movedDue.subtract(const Duration(minutes: 30)),
    );

    // Update reminder mode to manual 180m (audible).
    final updated = (await service.getTaskById(id))!;
    await service.updateTask(
      copyTask(
        updated,
        reminderMode: TaskReminderMode.manual,
        manualReminderOffset: TaskReminderInterval.threeHours,
      ),
    );
    byKey = {
      for (final row in await repository.getReminderOccurrencesForTask(id))
        row.reminderKey: row,
    };
    expect(byKey['auto_medium_30m']?.status, TaskReminderStatus.cancelled);
    expect(byKey['manual_180m']?.status, TaskReminderStatus.scheduled);
  });

  test('complete cancels active reminders and leaves task completed', () async {
    final dueAt = currentNow.add(const Duration(hours: 4));
    final id = await service.createTask(
      Task(
        title: 'Finish lab',
        dueAt: dueAt,
        priority: TaskPriority.medium,
        createdAt: currentNow,
        updatedAt: currentNow,
      ),
    );
    final notificationId = calculator.notificationIdFor(
      taskId: id,
      reminderKey: 'auto_medium_30m',
    );

    await service.completeTask(id);

    final stored = (await service.getTaskById(id))!;
    expect(stored.isCompleted, isTrue);
    expect(stored.reminderMode, TaskReminderMode.none);
    expect(
      (await repository.getReminderOccurrencesForTask(id)).single.status,
      TaskReminderStatus.cancelled,
    );
    verify(() => notificationService.cancelNotification(notificationId)).called(1);
  });

  test('reopen after complete keeps reminderMode none and schedules nothing', () async {
    final dueAt = currentNow.add(const Duration(hours: 4));
    final id = await service.createTask(
      Task(
        title: 'Complete then reopen',
        dueAt: dueAt,
        priority: TaskPriority.high,
        reminderMode: TaskReminderMode.manual,
        manualReminderOffset: TaskReminderInterval.oneHour,
        createdAt: currentNow,
        updatedAt: currentNow,
      ),
    );
    await service.completeTask(id);
    clearInteractions(notificationService);

    await service.reopenTask(id);

    final stored = (await service.getTaskById(id))!;
    expect(stored.isCompleted, isFalse);
    expect(stored.completedAt, isNull);
    expect(stored.reminderMode, TaskReminderMode.none);
    expect(stored.manualReminderOffset, isNull);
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

  test('reopen clears legacy reminder config and cancels outstanding notifications', () async {
    final dueAt = currentNow.add(const Duration(hours: 4));
    final id = await repository.insertTask(
      Task(
        title: 'Legacy completed task',
        dueAt: dueAt,
        priority: TaskPriority.high,
        isCompleted: true,
        completedAt: currentNow.subtract(const Duration(hours: 1)),
        reminderMode: TaskReminderMode.manual,
        manualReminderOffset: TaskReminderInterval.oneHour,
        createdAt: currentNow,
        updatedAt: currentNow,
      ),
    );
    final staleNotificationId = calculator.notificationIdFor(
      taskId: id,
      reminderKey: 'manual_60m',
    );
    await repository.createReminderOccurrences([
      TaskReminderOccurrence(
        taskId: id,
        reminderKey: 'manual_60m',
        scheduledAt: dueAt.subtract(const Duration(minutes: 60)),
        notificationId: staleNotificationId,
        status: TaskReminderStatus.scheduled,
      ),
    ]);

    await service.reopenTask(id);

    final stored = (await service.getTaskById(id))!;
    expect(stored.isCompleted, isFalse);
    expect(stored.completedAt, isNull);
    expect(stored.reminderMode, TaskReminderMode.none);
    expect(stored.manualReminderOffset, isNull);
    final rows = await repository.getReminderOccurrencesForTask(id);
    expect(rows.single.status, TaskReminderStatus.cancelled);
    verify(
      () => notificationService.cancelNotification(staleNotificationId),
    ).called(1);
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

  test('delete cancels OS notifications before cascading removal', () async {
    final dueAt = currentNow.add(const Duration(hours: 4));
    final id = await service.createTask(
      Task(
        title: 'Delete me',
        dueAt: dueAt,
        priority: TaskPriority.medium,
        createdAt: currentNow,
        updatedAt: currentNow,
      ),
    );
    final notificationId = calculator.notificationIdFor(
      taskId: id,
      reminderKey: 'auto_medium_30m',
    );

    expect(await service.deleteTask(id), isTrue);
    expect(await service.getTaskById(id), isNull);
    expect(await repository.getReminderOccurrencesForTask(id), isEmpty);
    expect(await repository.getPendingNotificationCancellations(), isEmpty);
    verify(() => notificationService.cancelNotification(notificationId)).called(1);
  });

  test('notification scheduling failures do not fail create or update', () async {
    when(
      () => notificationService.scheduleNotification(
        id: any(named: 'id'),
        title: any(named: 'title'),
        body: any(named: 'body'),
        scheduledAt: any(named: 'scheduledAt'),
        silent: any(named: 'silent'),
        payload: any(named: 'payload'),
      ),
    ).thenThrow(Exception('OS down'));

    final dueAt = currentNow.add(const Duration(hours: 3));
    final id = await service.createTask(
      Task(
        title: 'Saved despite failure',
        dueAt: dueAt,
        priority: TaskPriority.medium,
        createdAt: currentNow,
        updatedAt: currentNow,
      ),
    );
    expect((await service.getTaskById(id))?.title, 'Saved despite failure');
    expect(
      (await repository.getReminderOccurrencesForTask(id)).single.status,
      TaskReminderStatus.pending,
    );

    final created = (await service.getTaskById(id))!;
    await service.updateTask(
      copyTask(created, dueAt: currentNow.add(const Duration(hours: 5))),
    );
    expect(
      (await service.getTaskById(id))?.dueAt,
      currentNow.add(const Duration(hours: 5)),
    );
    expect(
      (await repository.getReminderOccurrencesForTask(id)).single.status,
      TaskReminderStatus.pending,
    );
  });

  test('notification cancellation failure does not fail complete', () async {
    final id = await service.createTask(
      Task(
        title: 'Complete despite cancel failure',
        dueAt: currentNow.add(const Duration(hours: 3)),
        priority: TaskPriority.medium,
        createdAt: currentNow,
        updatedAt: currentNow,
      ),
    );
    when(() => notificationService.cancelNotification(any()))
        .thenThrow(Exception('cancel unavailable'));

    await service.completeTask(id);
    expect((await service.getTaskById(id))?.isCompleted, isTrue);
    expect(
      (await repository.getReminderOccurrencesForTask(id)).single.status,
      TaskReminderStatus.scheduled,
    );
  });

  test('failed delete cancellation queues IDs atomically and recovers on retry', () async {
    final id = await service.createTask(
      Task(
        title: 'Delete with cancel failure',
        dueAt: currentNow.add(const Duration(hours: 4)),
        priority: TaskPriority.high,
        createdAt: currentNow,
        updatedAt: currentNow,
      ),
    );
    final id60 = calculator.notificationIdFor(
      taskId: id,
      reminderKey: 'auto_high_60m',
    );
    final id30 = calculator.notificationIdFor(
      taskId: id,
      reminderKey: 'auto_high_30m',
    );

    var failId60 = true;
    when(() => notificationService.cancelNotification(id60)).thenAnswer((_) async {
      if (failId60) {
        failId60 = false;
        throw Exception('cancel failed for 60m');
      }
    });

    expect(await service.deleteTask(id), isTrue);
    expect(await service.getTaskById(id), isNull);
    expect(await repository.getReminderOccurrencesForTask(id), isEmpty);
    expect(await repository.getPendingNotificationCancellations(), [id60]);
    verify(() => notificationService.cancelNotification(id30)).called(1);

    final drain = await scheduler.drainPendingNotificationCancellations();
    expect(drain.hasFailures, isFalse);
    expect(drain.cancelledKeys, ['pending_cancel_$id60']);
    expect(await repository.getPendingNotificationCancellations(), isEmpty);
  });
}
