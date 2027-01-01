import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:student_app_project/core/notifications/notification_provider.dart';
import 'package:student_app_project/core/notifications/notification_service.dart';
import 'package:student_app_project/core/theme/app_theme.dart';
import 'package:student_app_project/features/courses/data/model/course.dart';
import 'package:student_app_project/features/courses/presentation/providers/course_provider.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/domain/task_query.dart';
import 'package:student_app_project/features/tasks/domain/task_service.dart';
import 'package:student_app_project/features/tasks/presentation/providers/task_provider.dart';
import 'package:student_app_project/features/tasks/presentation/screens/task_form_screen.dart';
import 'package:student_app_project/features/tasks/presentation/screens/tasks_screen.dart';

class MockTaskService extends Mock implements TaskService {}

class MockNotificationService extends Mock implements NotificationService {}

class FakeTask extends Fake implements Task {}

class _StubCourseNotifier extends CourseNotifier {
  final List<Course> courses;
  _StubCourseNotifier(this.courses);

  @override
  Future<List<Course>> build() async => courses;
}

void main() {
  setUpAll(() {
    registerFallbackValue(FakeTask());
  });

  late MockTaskService mockTaskService;
  late MockNotificationService mockNotificationService;
  late List<Course> courses;

  final fixedNow = DateTime(2027, 1, 10, 12, 0);

  setUp(() {
    mockTaskService = MockTaskService();
    mockNotificationService = MockNotificationService();
    courses = [
      Course(id: 1, code: 'CSC101', name: 'Intro to CS'),
      Course(id: 2, code: 'MTH201', name: 'Linear Algebra'),
    ];

    when(() => mockNotificationService.isInitialized).thenReturn(true);
    when(
      () => mockNotificationService.areNotificationsEnabled(),
    ).thenAnswer((_) async => true);
    when(
      () => mockNotificationService.requestPermissions(),
    ).thenAnswer((_) async => true);
  });

  Widget buildTestApp({
    String initialLocation = '/tasks',
    TaskQuery? taskQuery,
  }) {
    final router = GoRouter(
      initialLocation: initialLocation,
      routes: [
        GoRoute(path: '/tasks', builder: (_, _) => const TasksScreen()),
        GoRoute(path: '/add-task', builder: (_, _) => const TaskFormScreen()),
        GoRoute(
          path: '/edit-task',
          builder: (_, state) => TaskFormScreen(task: state.extra as Task),
        ),
      ],
    );

    return ProviderScope(
      overrides: [
        taskServiceProvider.overrideWith((ref) async => mockTaskService),
        courseProvider.overrideWith(() => _StubCourseNotifier(courses)),
        notificationServiceProvider.overrideWithValue(mockNotificationService),
        if (taskQuery != null) taskQueryProvider.overrideWithValue(taskQuery),
      ],
      child: MaterialApp.router(
        theme: AppTheme.light,
        routerConfig: router,
      ),
    );
  }

  testWidgets('TasksScreen shows loading, error with retry, and empty state', (
    tester,
  ) async {
    final loading = Completer<List<Task>>();
    when(() => mockTaskService.getTasks()).thenAnswer((_) => loading.future);

    await tester.pumpWidget(buildTestApp());
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    loading.completeError(StateError('db error'));
    await tester.pumpAndSettle();
    expect(find.text('Unable to load tasks'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    when(() => mockTaskService.getTasks()).thenAnswer((_) async => []);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('No tasks yet'), findsOneWidget);
  });

  testWidgets('TasksScreen supports search, category, overdue, and course filters', (
    tester,
  ) async {
    final tasks = [
      Task(
        id: 1,
        title: 'Overdue Lab',
        dueAt: DateTime(2027, 1, 9, 10, 0),
        priority: TaskPriority.high,
        courseId: 1,
      ),
      Task(
        id: 2,
        title: 'Upcoming Homework',
        dueAt: DateTime(2027, 1, 12, 15, 0),
        priority: TaskPriority.medium,
        courseId: 2,
      ),
      Task(
        id: 3,
        title: 'Finished Reading',
        isCompleted: true,
        completedAt: DateTime(2027, 1, 8, 9, 0),
        priority: TaskPriority.low,
        courseId: 1,
      ),
    ];
    when(() => mockTaskService.getTasks()).thenAnswer((_) async => tasks);

    await tester.pumpWidget(
      buildTestApp(taskQuery: TaskQuery(clock: () => fixedNow)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Overdue Lab'), findsOneWidget);
    expect(find.text('Upcoming Homework'), findsOneWidget);
    expect(find.text('Finished Reading'), findsOneWidget);
    expect(find.text('CSC101'), findsNWidgets(2));
    expect(find.text('MTH201'), findsOneWidget);

    // Filter by Active
    await tester.tap(find.text('Active'));
    await tester.pumpAndSettle();
    expect(find.text('Finished Reading'), findsNothing);
    expect(find.text('Overdue Lab'), findsOneWidget);

    // Filter by Completed
    await tester.tap(find.text('Completed'));
    await tester.pumpAndSettle();
    expect(find.text('Finished Reading'), findsOneWidget);
    expect(find.text('Overdue Lab'), findsNothing);

    // Filter by Overdue
    await tester.tap(find.text('Overdue'));
    await tester.pumpAndSettle();
    expect(find.text('Overdue Lab'), findsOneWidget);
    expect(find.text('Upcoming Homework'), findsNothing);

    // Reset and search
    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Homework');
    await tester.pumpAndSettle();
    expect(find.text('Upcoming Homework'), findsOneWidget);
    expect(find.text('Overdue Lab'), findsNothing);

    // Course filter
    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Course'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('MTH201 — Linear Algebra'));
    await tester.pumpAndSettle();
    expect(find.text('Upcoming Homework'), findsOneWidget);
    expect(find.text('Overdue Lab'), findsNothing);
  });

  testWidgets('TasksScreen completes, reopens, and deletes tasks with confirmation', (
    tester,
  ) async {
    final tasks = <Task>[
      Task(
        id: 1,
        title: 'Submit Essay',
        priority: TaskPriority.medium,
        courseId: 1,
      ),
    ];
    when(() => mockTaskService.getTasks())
        .thenAnswer((_) async => List<Task>.of(tasks));
    when(() => mockTaskService.completeTask(1)).thenAnswer((_) async {
      tasks[0] = Task(
        id: 1,
        title: 'Submit Essay',
        isCompleted: true,
        completedAt: fixedNow,
        priority: TaskPriority.medium,
        courseId: 1,
      );
    });
    when(() => mockTaskService.reopenTask(1)).thenAnswer((_) async {
      tasks[0] = Task(
        id: 1,
        title: 'Submit Essay',
        isCompleted: false,
        priority: TaskPriority.medium,
        courseId: 1,
      );
    });
    when(() => mockTaskService.deleteTask(1)).thenAnswer((_) async {
      tasks.clear();
      return true;
    });

    await tester.pumpWidget(buildTestApp());
    await tester.pumpAndSettle();

    // Complete via checkbox
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    verify(() => mockTaskService.completeTask(1)).called(1);

    // Reopen via checkbox
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    verify(() => mockTaskService.reopenTask(1)).called(1);

    // Delete via popup menu + confirmation dialog
    await tester.tap(find.byTooltip('Task actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete task?'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();
    verify(() => mockTaskService.deleteTask(1)).called(1);
    expect(find.text('No tasks yet'), findsOneWidget);
  });

  testWidgets('TaskFormScreen creates and edits a task', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final tasks = <Task>[];
    when(() => mockTaskService.getTasks())
        .thenAnswer((_) async => List<Task>.of(tasks));
    when(() => mockTaskService.createTask(any())).thenAnswer((invocation) async {
      final created = invocation.positionalArguments.single as Task;
      tasks.add(
        Task(
          id: 10,
          title: created.title,
          description: created.description,
          priority: created.priority,
        ),
      );
      return 10;
    });
    when(() => mockTaskService.updateTask(any())).thenAnswer((invocation) async {
      final updated = invocation.positionalArguments.single as Task;
      tasks[0] = updated;
    });

    await tester.pumpWidget(buildTestApp());
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Add task'));
    await tester.pumpAndSettle();

    // Validation requires title
    await tester.tap(find.text('Create Task'));
    await tester.pumpAndSettle();
    expect(find.text('Title is required.'), findsOneWidget);

    // Reminders are disabled without a due date
    expect(
      find.text('Set a due date and time to enable reminders.'),
      findsOneWidget,
    );

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Title'),
      'Read Chapter 4',
    );
    await tester.tap(find.text('High'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create Task'));
    await tester.pumpAndSettle();

    verify(() => mockTaskService.createTask(any())).called(1);
    expect(find.text('Read Chapter 4'), findsOneWidget);

    // Edit the created task
    await tester.tap(find.byTooltip('Task actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();

    expect(find.text('Edit Task'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Title'),
      'Read Chapter 5',
    );
    await tester.tap(find.text('Save Changes'));
    await tester.pumpAndSettle();

    verify(() => mockTaskService.updateTask(any())).called(1);
    expect(find.text('Read Chapter 5'), findsOneWidget);
  });

  testWidgets(
    'TaskFormScreen explains notification permission and shows warning banner when denied',
    (tester) async {
      when(
        () => mockNotificationService.areNotificationsEnabled(),
      ).thenAnswer((_) async => false);
      when(
        () => mockNotificationService.requestPermissions(),
      ).thenAnswer((_) async => false);

      final existingWithDueDate = Task(
        id: 5,
        title: 'Exam Prep',
        dueAt: DateTime(2027, 1, 20, 9, 0),
        reminderMode: TaskReminderMode.none,
      );

      when(() => mockTaskService.getTasks())
          .thenAnswer((_) async => [existingWithDueDate]);

      final router = GoRouter(
        initialLocation: '/edit-task',
        routes: [
          GoRoute(
            path: '/edit-task',
            builder: (_, _) => TaskFormScreen(task: existingWithDueDate),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            taskServiceProvider.overrideWith((ref) async => mockTaskService),
            courseProvider.overrideWith(() => _StubCourseNotifier(courses)),
            notificationServiceProvider.overrideWithValue(
              mockNotificationService,
            ),
          ],
          child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      // Permission was not requested on startup/open
      verifyNever(() => mockNotificationService.requestPermissions());

      // Selecting Auto reminder shows rationale dialog
      await tester.tap(find.text('Auto'));
      await tester.pumpAndSettle();
      expect(find.text('Enable reminder notifications?'), findsOneWidget);

      await tester.tap(find.text('Allow'));
      await tester.pumpAndSettle();

      verify(() => mockNotificationService.requestPermissions()).called(1);
      await tester.scrollUntilVisible(
        find.text('Notifications are disabled'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Notifications are disabled'), findsOneWidget);
      expect(
        find.text(
          'Reminders will not fire until notifications are allowed in your device settings.',
        ),
        findsOneWidget,
      );
    },
  );
}
