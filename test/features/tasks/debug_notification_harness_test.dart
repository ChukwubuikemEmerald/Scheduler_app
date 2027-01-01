import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:student_app_project/core/database/database_helper.dart';
import 'package:student_app_project/core/notifications/notification_provider.dart';
import 'package:student_app_project/core/notifications/notification_service.dart';
import 'package:student_app_project/features/courses/data/data_sources/datasource_interface.dart';
import 'package:student_app_project/features/courses/presentation/providers/course_provider.dart';
import 'package:student_app_project/features/tasks/data/data_sources/task_data_source.dart';
import 'package:student_app_project/features/tasks/data/models/task_reminder_occurrence.dart';
import 'package:student_app_project/features/tasks/data/repositories/task_repository_impl.dart';
import 'package:student_app_project/features/tasks/domain/task_reminder_scheduler.dart';
import 'package:student_app_project/features/tasks/domain/task_reminder_startup_coordinator.dart';
import 'package:student_app_project/features/tasks/domain/task_service.dart';
import 'package:student_app_project/features/tasks/domain/task_validator.dart';
import 'package:student_app_project/features/tasks/presentation/providers/task_provider.dart';
import 'package:student_app_project/features/tasks/presentation/screens/debug_notification_harness_screen.dart';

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
  late TaskReminderStartupCoordinator coordinator;
  late TaskService taskService;
  late Set<int> osPendingIds;
  late String databaseName;

  setUp(() async {
    databaseName =
        'debug_notification_harness_${DateTime.now().microsecondsSinceEpoch}.db';
    await databaseFactory.deleteDatabase(databaseName);
    helper = DatabaseHelper(databaseName: databaseName);
    database = await helper.database;
    repository = TaskRepositoryImpl(
      dataSource: TaskDataSourceImpl(database: database),
    );
    courseRepository = MockCourseRepository();
    notificationService = MockNotificationService();
    osPendingIds = <int>{};
    scheduler = TaskReminderScheduler(
      repository: repository,
      notificationService: notificationService,
    );
    coordinator = TaskReminderStartupCoordinator(
      repository: repository,
      notificationService: notificationService,
      scheduler: scheduler,
    );
    taskService = TaskService(
      repository: repository,
      courseRepository: courseRepository,
      validator: const TaskValidator(),
      reminderScheduler: scheduler,
    );

    when(() => courseRepository.getCourses()).thenAnswer((_) async => const []);
    when(() => notificationService.isInitialized).thenReturn(true);
    when(() => notificationService.localTimezoneIdentifier).thenReturn('UTC');
    when(() => notificationService.areNotificationsEnabled())
        .thenAnswer((_) async => false);
    when(() => notificationService.requestPermissions())
        .thenAnswer((_) async => true);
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

  Future<void> pumpUntilFound(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
      if (finder.evaluate().isNotEmpty) return;
    }
  }

  Future<void> pumpHarness(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 3200);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWith((ref) async => database),
          notificationServiceProvider.overrideWithValue(notificationService),
          taskRepositoryProvider.overrideWith((ref) async => repository),
          taskReminderSchedulerProvider.overrideWith((ref) async => scheduler),
          taskReminderStartupCoordinatorProvider
              .overrideWith((ref) async => coordinator),
          taskServiceProvider.overrideWith((ref) async => taskService),
        ],
        child: const MaterialApp(home: DebugNotificationHarnessScreen()),
      ),
    );
    await pumpUntilFound(tester, find.text('Initialized: true'));
  }

  testWidgets('displays diagnostics without auto-requesting permission and gates prompt', (
    tester,
  ) async {
    await pumpHarness(tester);

    expect(find.text('Initialized: true'), findsOneWidget);
    expect(find.text('Notifications enabled: false'), findsOneWidget);
    expect(find.text('Local timezone: UTC'), findsOneWidget);
    verifyNever(() => notificationService.requestPermissions());

    // Dismissing dialog does not call requestPermissions().
    await tester.tap(find.text('Request Permission'));
    await tester.pumpAndSettle();
    expect(find.text('Notification Permission'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    verifyNever(() => notificationService.requestPermissions());

    // Confirming dialog invokes requestPermissions().
    await tester.ensureVisible(find.text('Request Permission'));
    await tester.tap(find.text('Request Permission'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await pumpUntilFound(
      tester,
      find.textContaining('Notification permission granted.'),
    );
    verify(() => notificationService.requestPermissions()).called(1);
  });

  testWidgets('schedules and cancels audible and silent direct test notifications', (
    tester,
  ) async {
    await pumpHarness(tester);

    await tester.ensureVisible(find.text('10s'));
    await tester.tap(find.text('10s'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Schedule Audible'));
    await tester.tap(find.text('Schedule Audible'));
    await pumpUntilFound(tester, find.textContaining('Audible test (ID 9001)'));
    expect(osPendingIds, {9001});
    verify(
      () => notificationService.scheduleNotification(
        id: 9001,
        title: 'Audible Test Reminder',
        body: 'Scheduled for 10s delay (ID 9001).',
        scheduledAt: any(named: 'scheduledAt'),
        silent: false,
        payload: 'debug:audible',
      ),
    ).called(1);

    await tester.ensureVisible(find.text('Schedule Silent'));
    await tester.tap(find.text('Schedule Silent'));
    await pumpUntilFound(tester, find.textContaining('Silent test (ID 9002)'));
    expect(osPendingIds, {9001, 9002});
    verify(
      () => notificationService.scheduleNotification(
        id: 9002,
        title: 'Silent Test Reminder',
        body: 'Scheduled for 10s delay (ID 9002).',
        scheduledAt: any(named: 'scheduledAt'),
        silent: true,
        payload: 'debug:silent',
      ),
    ).called(1);

    await tester.ensureVisible(find.text('Cancel Audible (9001)'));
    await tester.tap(find.text('Cancel Audible (9001)'));
    await pumpUntilFound(
      tester,
      find.textContaining('Cancelled audible test notification'),
    );
    await tester.ensureVisible(find.text('Cancel Silent (9002)'));
    await tester.tap(find.text('Cancel Silent (9002)'));
    await pumpUntilFound(
      tester,
      find.textContaining('Cancelled silent test notification'),
    );
    expect(osPendingIds, isEmpty);
  });

  testWidgets('exercises real TaskService and TaskReminderScheduler end-to-end', (
    tester,
  ) async {
    await pumpHarness(tester);

    await tester.ensureVisible(find.text('Create & Schedule Task'));
    await tester.pump();
    await tester.tap(find.text('Create & Schedule Task'));
    await pumpUntilFound(tester, find.textContaining('Created real task #'));

    final tasks = (await tester.runAsync(() => repository.getTasks()))!;
    expect(tasks, hasLength(1));
    final taskId = tasks.single.id!;
    final occurrences = (await tester.runAsync(
      () => repository.getReminderOccurrencesForTask(taskId),
    ))!;
    expect(occurrences, hasLength(1));
    expect(occurrences.single.reminderKey, 'manual_15m');
    expect(occurrences.single.status, TaskReminderStatus.scheduled);
    expect(osPendingIds, {occurrences.single.notificationId});

    await tester.ensureVisible(find.text('Reconcile Task'));
    await tester.pump();
    await tester.tap(find.text('Reconcile Task'));
    await pumpUntilFound(tester, find.textContaining('unchanged=[manual_15m]'));
    expect(find.textContaining('unchanged=[manual_15m]'), findsOneWidget);

    await tester.ensureVisible(find.text('Complete Task'));
    await tester.pump();
    await tester.tap(find.text('Complete Task'));
    await pumpUntilFound(tester, find.textContaining('Completed task #'));
    expect(osPendingIds, isEmpty);
    final afterComplete = (await tester.runAsync(
      () => repository.getReminderOccurrencesForTask(taskId),
    ))!;
    expect(afterComplete.single.status, TaskReminderStatus.cancelled);

    await tester.ensureVisible(find.text('Delete Task'));
    await tester.pump();
    await tester.tap(find.text('Delete Task'));
    await pumpUntilFound(tester, find.textContaining('Deleted task #'));
    expect(await tester.runAsync(() => repository.getTasks()), isEmpty);
    expect(
      await tester.runAsync(
        () => repository.getReminderOccurrencesForTask(taskId),
      ),
      isEmpty,
    );
  });
}
