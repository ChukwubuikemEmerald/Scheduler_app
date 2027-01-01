import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:student_app_project/app/app.dart';
import 'package:student_app_project/core/database/database_helper.dart';
import 'package:student_app_project/core/notifications/notification_provider.dart';
import 'package:student_app_project/core/notifications/notification_service.dart';
import 'package:student_app_project/features/courses/presentation/providers/course_provider.dart';
import 'package:student_app_project/features/tasks/data/data_sources/task_data_source.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/data/models/task_reminder_occurrence.dart';
import 'package:student_app_project/features/tasks/data/repositories/task_repository_impl.dart';
import 'package:student_app_project/features/tasks/domain/task_reminder_calculator.dart';
import 'package:student_app_project/features/tasks/domain/task_reminder_scheduler.dart';
import 'package:student_app_project/features/tasks/domain/task_reminder_startup_coordinator.dart';
import 'package:student_app_project/features/tasks/presentation/providers/task_provider.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

class MockNotificationService extends Mock implements NotificationService {}

class MockFlutterLocalNotificationsPlugin extends Mock
    implements FlutterLocalNotificationsPlugin {}

class MockTaskReminderStartupCoordinator extends Mock
    implements TaskReminderStartupCoordinator {}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tz_data.initializeTimeZones();
    registerFallbackValue(const InitializationSettings());
    registerFallbackValue(const NotificationDetails());
    registerFallbackValue(tz.TZDateTime.utc(2027, 1, 1));
    registerFallbackValue(AndroidScheduleMode.inexactAllowWhileIdle);
  });

  late DatabaseHelper helper;
  late Database database;
  late TaskRepositoryImpl repository;
  late MockNotificationService notificationService;
  late TaskReminderScheduler scheduler;
  late TaskReminderStartupCoordinator coordinator;
  late DateTime currentNow;
  late String databaseName;
  late bool isInitialized;
  late Set<int> osPendingIds;
  const calculator = TaskReminderCalculator();

  setUp(() async {
    databaseName =
        'task_reminder_startup_${DateTime.now().microsecondsSinceEpoch}.db';
    await databaseFactory.deleteDatabase(databaseName);
    helper = DatabaseHelper(databaseName: databaseName);
    database = await helper.database;
    repository = TaskRepositoryImpl(
      dataSource: TaskDataSourceImpl(database: database),
    );
    notificationService = MockNotificationService();
    isInitialized = false;
    osPendingIds = <int>{};
    currentNow = DateTime.utc(2027, 4, 1, 9, 0);
    scheduler = TaskReminderScheduler(
      repository: repository,
      notificationService: notificationService,
      clock: () => currentNow,
    );
    coordinator = TaskReminderStartupCoordinator(
      repository: repository,
      notificationService: notificationService,
      scheduler: scheduler,
    );

    when(() => notificationService.isInitialized)
        .thenAnswer((_) => isInitialized);
    when(() => notificationService.initialize()).thenAnswer((_) async {
      isInitialized = true;
      return true;
    });
    when(() => notificationService.refreshLocalTimezone())
        .thenAnswer((_) async => false);
    when(() => notificationService.getPendingNotificationIds())
        .thenAnswer((_) async => Set<int>.of(osPendingIds));
    when(
      () => notificationService.scheduleNotification(
        id: any(named: 'id'),
        title: any(named: 'title'),
        body: any(named: 'body'),
        scheduledAt: any(named: 'scheduledAt'),
        silent: any(named: 'silent'),
        payload: any(named: 'payload'),
      ),
    ).thenAnswer((invocation) async {
      osPendingIds.add(invocation.namedArguments[#id] as int);
    });
    when(() => notificationService.cancelNotification(any())).thenAnswer((
      invocation,
    ) async {
      osPendingIds.remove(invocation.positionalArguments.single as int);
    });
  });

  tearDown(() async {
    await helper.close();
    await databaseFactory.deleteDatabase(databaseName);
  });

  test('initializes timezones and plugin before scheduling without permission prompt', () async {
    final events = <String>[];
    final plugin = MockFlutterLocalNotificationsPlugin();
    when(
      () => plugin.initialize(settings: any(named: 'settings')),
    ).thenAnswer((_) async {
      events.add('plugin.initialize');
      return true;
    });
    when(
      () => plugin.pendingNotificationRequests(),
    ).thenAnswer((_) async {
      events.add('plugin.pendingNotificationRequests');
      return const [];
    });
    when(
      () => plugin.zonedSchedule(
        id: any(named: 'id'),
        title: any(named: 'title'),
        body: any(named: 'body'),
        scheduledDate: any(named: 'scheduledDate'),
        notificationDetails: any(named: 'notificationDetails'),
        androidScheduleMode: any(named: 'androidScheduleMode'),
        payload: any(named: 'payload'),
      ),
    ).thenAnswer((_) async {
      events.add('plugin.zonedSchedule');
    });

    final realNotificationService = NotificationService(
      plugin: plugin,
      initializeTimeZones: () {
        events.add('tz.initializeTimeZones');
        tz_data.initializeTimeZones();
      },
      getLocalTimezoneIdentifier: () async {
        events.add('tz.getLocalTimezone');
        return 'UTC';
      },
    );
    final realCoordinator = TaskReminderStartupCoordinator(
      repository: repository,
      notificationService: realNotificationService,
      scheduler: TaskReminderScheduler(
        repository: repository,
        notificationService: realNotificationService,
        clock: () => currentNow,
      ),
    );
    await repository.insertTask(
      Task(
        title: 'Upcoming task',
        dueAt: currentNow.add(const Duration(hours: 3)),
        priority: TaskPriority.medium,
        createdAt: currentNow,
        updatedAt: currentNow,
      ),
    );

    final result = await realCoordinator.initializeAndReconcile();
    expect(result.hasFailures, isFalse);
    expect(result.initialized, isTrue);
    expect(result.reconciledTaskCount, 1);
    expect(events, [
      'tz.initializeTimeZones',
      'tz.getLocalTimezone',
      'plugin.initialize',
      'plugin.pendingNotificationRequests',
      'plugin.zonedSchedule',
    ]);
    verifyNever(
      () => plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >(),
    );
    verifyNever(
      () => plugin.resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin
      >(),
    );
  });

  test('reconciles pending tasks, recovers failed schedules/cancels, and is idempotent', () async {
    final pendingTaskId = await repository.insertTask(
      Task(
        title: 'Pending task',
        dueAt: currentNow.add(const Duration(hours: 4)),
        priority: TaskPriority.medium,
        createdAt: currentNow,
        updatedAt: currentNow,
      ),
    );
    final completedTaskId = await repository.insertTask(
      Task(
        title: 'Completed with stale reminder',
        dueAt: currentNow.add(const Duration(hours: 4)),
        priority: TaskPriority.medium,
        isCompleted: true,
        completedAt: currentNow.subtract(const Duration(minutes: 10)),
        reminderMode: TaskReminderMode.none,
        createdAt: currentNow,
        updatedAt: currentNow,
      ),
    );
    final pendingNotificationId = calculator.notificationIdFor(
      taskId: pendingTaskId,
      reminderKey: 'auto_medium_30m',
    );
    final staleCompletedId = calculator.notificationIdFor(
      taskId: completedTaskId,
      reminderKey: 'auto_medium_30m',
    );
    await repository.createReminderOccurrences([
      TaskReminderOccurrence(
        taskId: pendingTaskId,
        reminderKey: 'auto_medium_30m',
        scheduledAt: currentNow.add(const Duration(hours: 3, minutes: 30)),
        notificationId: pendingNotificationId,
        status: TaskReminderStatus.pending,
      ),
      TaskReminderOccurrence(
        taskId: completedTaskId,
        reminderKey: 'auto_medium_30m',
        scheduledAt: currentNow.add(const Duration(hours: 3, minutes: 30)),
        notificationId: staleCompletedId,
        status: TaskReminderStatus.scheduled,
      ),
    ]);
    await repository.insertTask(
      Task(
        title: 'Deleted source',
        createdAt: currentNow,
        updatedAt: currentNow,
      ),
    ).then(
      (deletedId) => repository.deleteTaskAndQueuePendingCancellations(
        deletedId,
        notificationIds: const [777777],
        queuedAt: currentNow,
      ),
    );

    final first = await coordinator.initializeAndReconcile();
    expect(first.hasFailures, isFalse);
    expect(first.drainedCancellationCount, 1);
    expect(first.reconciledTaskCount, 2);
    expect(await repository.getPendingNotificationCancellations(), isEmpty);
    expect(
      (await repository.getReminderOccurrencesForTask(pendingTaskId))
          .single
          .status,
      TaskReminderStatus.scheduled,
    );
    expect(
      (await repository.getReminderOccurrencesForTask(completedTaskId))
          .single
          .status,
      TaskReminderStatus.cancelled,
    );
    verify(() => notificationService.cancelNotification(777777)).called(1);
    verify(
      () => notificationService.cancelNotification(staleCompletedId),
    ).called(1);
    verify(
      () => notificationService.scheduleNotification(
        id: pendingNotificationId,
        title: 'Pending task',
        body: 'Due in 30 minutes',
        scheduledAt: any(named: 'scheduledAt'),
        silent: true,
        payload: 'task:$pendingTaskId:auto_medium_30m',
      ),
    ).called(1);
    verifyNever(() => notificationService.requestPermissions());

    // Repeated startup reconciliation causes no duplicates or redundant OS calls.
    final second = await coordinator.initializeAndReconcile();
    expect(second.hasFailures, isFalse);
    expect(second.drainedCancellationCount, 0);
    expect(
      await repository.getReminderOccurrencesForTask(pendingTaskId),
      hasLength(1),
    );
    verifyNever(
      () => notificationService.scheduleNotification(
        id: pendingNotificationId,
        title: any(named: 'title'),
        body: any(named: 'body'),
        scheduledAt: any(named: 'scheduledAt'),
        silent: any(named: 'silent'),
        payload: any(named: 'payload'),
      ),
    );
  });

  test('stops safely when initialization fails so a later startup can retry', () async {
    var failInit = true;
    when(() => notificationService.initialize()).thenAnswer((_) async {
      if (failInit) {
        failInit = false;
        return false;
      }
      return true;
    });
    final taskId = await repository.insertTask(
      Task(
        title: 'Retry me',
        dueAt: currentNow.add(const Duration(hours: 3)),
        priority: TaskPriority.medium,
        createdAt: currentNow,
        updatedAt: currentNow,
      ),
    );

    final failedRun = await coordinator.initializeAndReconcile();
    expect(failedRun.initialized, isFalse);
    expect(failedRun.hasFailures, isTrue);
    expect(await repository.getReminderOccurrencesForTask(taskId), isEmpty);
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

    final retryRun = await coordinator.initializeAndReconcile();
    expect(retryRun.initialized, isTrue);
    expect(retryRun.hasFailures, isFalse);
    expect(
      (await repository.getReminderOccurrencesForTask(taskId)).single.status,
      TaskReminderStatus.scheduled,
    );
  });

  test('keeps failed queued cancellation in outbox until a subsequent startup succeeds', () async {
    final deletedId = await repository.insertTask(
      Task(title: 'Gone', createdAt: currentNow, updatedAt: currentNow),
    );
    await repository.deleteTaskAndQueuePendingCancellations(
      deletedId,
      notificationIds: const [888888],
      queuedAt: currentNow,
    );

    var failCancel = true;
    when(() => notificationService.cancelNotification(888888))
        .thenAnswer((_) async {
          if (failCancel) {
            failCancel = false;
            throw Exception('still failing');
          }
        });

    final first = await coordinator.initializeAndReconcile();
    expect(first.hasFailures, isTrue);
    expect(first.drainedCancellationCount, 0);
    expect(await repository.getPendingNotificationCancellations(), [888888]);

    final second = await coordinator.initializeAndReconcile();
    expect(second.hasFailures, isFalse);
    expect(second.drainedCancellationCount, 1);
    expect(await repository.getPendingNotificationCancellations(), isEmpty);
  });

  test('Riverpod providers share a single NotificationService and run startup once', () async {
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWith((ref) async => database),
        notificationServiceProvider.overrideWithValue(notificationService),
      ],
    );
    addTearDown(container.dispose);

    final serviceFromProvider = await container.read(taskServiceProvider.future);
    final schedulerFromProvider = await container.read(
      taskReminderSchedulerProvider.future,
    );
    expect(
      identical(
        serviceFromProvider.reminderScheduler,
        schedulerFromProvider,
      ),
      isTrue,
    );
    expect(
      identical(
        schedulerFromProvider.notificationService,
        container.read(notificationServiceProvider),
      ),
      isTrue,
    );

    final startupResult = await container.read(
      notificationStartupProvider.future,
    );
    expect(startupResult.initialized, isTrue);
    expect(startupResult.hasFailures, isFalse);
    verify(() => notificationService.initialize()).called(1);
    verifyNever(() => notificationService.requestPermissions());
  });

  test('startup detects missing OS notification for scheduled row and restores it', () async {
    final taskId = await repository.insertTask(
      Task(
        title: 'Dropped by OS',
        dueAt: currentNow.add(const Duration(hours: 4)),
        priority: TaskPriority.medium,
        createdAt: currentNow,
        updatedAt: currentNow,
      ),
    );
    final notificationId = calculator.notificationIdFor(
      taskId: taskId,
      reminderKey: 'auto_medium_30m',
    );
    await repository.createReminderOccurrences([
      TaskReminderOccurrence(
        taskId: taskId,
        reminderKey: 'auto_medium_30m',
        scheduledAt: currentNow.add(const Duration(hours: 3, minutes: 30)),
        notificationId: notificationId,
        status: TaskReminderStatus.scheduled,
      ),
    ]);
    // osPendingIds is intentionally empty to simulate OS clearing alarms.

    final result = await coordinator.initializeAndReconcile();
    expect(result.hasFailures, isFalse);
    expect(osPendingIds, {notificationId});
    verify(
      () => notificationService.scheduleNotification(
        id: notificationId,
        title: 'Dropped by OS',
        body: 'Due in 30 minutes',
        scheduledAt: any(named: 'scheduledAt'),
        silent: true,
        payload: 'task:$taskId:auto_medium_30m',
      ),
    ).called(1);
  });

  test('reconcileOnResume refreshes timezone and reschedules only when timezone changed', () async {
    final taskId = await repository.insertTask(
      Task(
        title: 'Resume task',
        dueAt: currentNow.add(const Duration(hours: 4)),
        priority: TaskPriority.medium,
        createdAt: currentNow,
        updatedAt: currentNow,
      ),
    );
    final notificationId = calculator.notificationIdFor(
      taskId: taskId,
      reminderKey: 'auto_medium_30m',
    );

    await coordinator.initializeAndReconcile();
    clearInteractions(notificationService);

    // Same timezone on resume: no cancel/reschedule needed.
    when(() => notificationService.refreshLocalTimezone())
        .thenAnswer((_) async => false);
    final unchanged = await coordinator.reconcileOnResume();
    expect(unchanged.hasFailures, isFalse);
    expect(unchanged.timezoneChanged, isFalse);
    verify(() => notificationService.refreshLocalTimezone()).called(1);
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

    // Changed timezone on resume: cancel and reschedule active future reminders.
    when(() => notificationService.refreshLocalTimezone())
        .thenAnswer((_) async => true);
    final changed = await coordinator.reconcileOnResume();
    expect(changed.hasFailures, isFalse);
    expect(changed.timezoneChanged, isTrue);
    verifyInOrder([
      () => notificationService.refreshLocalTimezone(),
      () => notificationService.getPendingNotificationIds(),
      () => notificationService.cancelNotification(notificationId),
      () => notificationService.scheduleNotification(
        id: notificationId,
        title: 'Resume task',
        body: 'Due in 30 minutes',
        scheduledAt: any(named: 'scheduledAt'),
        silent: true,
        payload: 'task:$taskId:auto_medium_30m',
      ),
    ]);
    verifyNever(() => notificationService.requestPermissions());
  });

  test('reconcileOnResume recovers when initial startup failed', () async {
    var failInit = true;
    when(() => notificationService.initialize()).thenAnswer((_) async {
      if (failInit) {
        failInit = false;
        return false;
      }
      isInitialized = true;
      return true;
    });
    final taskId = await repository.insertTask(
      Task(
        title: 'Recover on resume',
        dueAt: currentNow.add(const Duration(hours: 4)),
        priority: TaskPriority.medium,
        createdAt: currentNow,
        updatedAt: currentNow,
      ),
    );

    final failed = await coordinator.initializeAndReconcile();
    expect(failed.initialized, isFalse);
    expect(await repository.getReminderOccurrencesForTask(taskId), isEmpty);

    final resumed = await coordinator.reconcileOnResume();
    expect(resumed.initialized, isTrue);
    expect(resumed.hasFailures, isFalse);
    expect(
      (await repository.getReminderOccurrencesForTask(taskId)).single.status,
      TaskReminderStatus.scheduled,
    );
  });

  test('serializes overlapping startup and resume reconciliation runs', () async {
    final initCompleter = Completer<bool>();
    var initCalls = 0;
    when(() => notificationService.initialize()).thenAnswer((_) {
      initCalls++;
      return initCompleter.future.then((value) {
        isInitialized = value;
        return value;
      });
    });
    await repository.insertTask(
      Task(
        title: 'Concurrent task',
        dueAt: currentNow.add(const Duration(hours: 4)),
        priority: TaskPriority.medium,
        createdAt: currentNow,
        updatedAt: currentNow,
      ),
    );

    final first = coordinator.initializeAndReconcile();
    final second = coordinator.reconcileOnResume();
    initCompleter.complete(true);

    final results = await Future.wait([first, second]);
    expect(results[0].hasFailures, isFalse);
    expect(results[1].hasFailures, isFalse);
    expect(initCalls, 1);
    expect(await repository.getReminderOccurrencesForTask(1), hasLength(1));
  });

  test('captures pending OS lookup and timezone refresh failures cleanly', () async {
    await repository.insertTask(
      Task(
        title: 'Resilient task',
        dueAt: currentNow.add(const Duration(hours: 4)),
        priority: TaskPriority.medium,
        createdAt: currentNow,
        updatedAt: currentNow,
      ),
    );
    await coordinator.initializeAndReconcile();

    when(() => notificationService.refreshLocalTimezone())
        .thenThrow(StateError('tz lookup failed'));
    when(() => notificationService.getPendingNotificationIds())
        .thenThrow(StateError('pending query failed'));

    final result = await coordinator.reconcileOnResume();
    expect(result.initialized, isTrue);
    expect(result.hasFailures, isTrue);
    expect(
      result.failures.map((f) => f.reminderKey),
      containsAll(['timezone_refresh', 'pending_os_notifications']),
    );
    expect(result.reconciledTaskCount, 1);
  });

  testWidgets('MyApp triggers startup once and reconciles when resumed', (
    tester,
  ) async {
    final mockCoordinator = MockTaskReminderStartupCoordinator();
    when(() => mockCoordinator.initializeAndReconcile()).thenAnswer(
      (_) async => const TaskReminderStartupResult(initialized: true),
    );
    when(() => mockCoordinator.reconcileOnResume()).thenAnswer(
      (_) async => const TaskReminderStartupResult(initialized: true),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          taskReminderStartupCoordinatorProvider.overrideWith(
            (ref) async => mockCoordinator,
          ),
        ],
        child: const MyApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    verify(() => mockCoordinator.initializeAndReconcile()).called(1);
    verifyNever(() => mockCoordinator.reconcileOnResume());

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    verify(() => mockCoordinator.reconcileOnResume()).called(1);
  });
}
