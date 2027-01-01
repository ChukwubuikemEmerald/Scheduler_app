import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:student_app_project/features/courses/data/data_sources/datasource_interface.dart';
import 'package:student_app_project/features/courses/data/model/course.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/domain/task_repository.dart';
import 'package:student_app_project/features/tasks/domain/task_service.dart';
import 'package:student_app_project/features/tasks/domain/task_validator.dart';

class MockTaskRepository extends Mock implements TaskRepository {}

class MockCourseRepository extends Mock implements CourseRepository {}

class FakeTask extends Fake implements Task {}

void main() {
  setUpAll(() {
    registerFallbackValue(FakeTask());
  });

  final now = DateTime.utc(2026, 12, 26, 12);
  late MockTaskRepository repository;
  late MockCourseRepository courseRepository;
  late TaskService service;

  setUp(() {
    repository = MockTaskRepository();
    courseRepository = MockCourseRepository();
    service = TaskService(
      repository: repository,
      courseRepository: courseRepository,
      validator: const TaskValidator(),
      clock: () => now,
    );
    when(() => courseRepository.getCourses()).thenAnswer(
      (_) async => [Course(id: 7, code: 'CSC101', name: 'Computing')],
    );
  });

  test(
    'trims titles, validates, and allows duplicate task titles on create',
    () async {
      final persisted = <Task>[];
      when(() => repository.insertTask(any())).thenAnswer((invocation) async {
        final task = invocation.positionalArguments.single as Task;
        persisted.add(task);
        return persisted.length;
      });

      final firstId = await service.createTask(
        _task(title: '  Read chapter  ', reminderMode: TaskReminderMode.none),
      );
      final secondId = await service.createTask(
        _task(title: 'Read chapter', reminderMode: TaskReminderMode.none),
      );

      expect(firstId, 1);
      expect(secondId, 2);
      expect(persisted.map((task) => task.title), [
        'Read chapter',
        'Read chapter',
      ]);
      verify(() => repository.insertTask(any())).called(2);
    },
  );

  test('validates creates and updates before persistence', () async {
    final invalid = _task(
      title: 'Invalid course task',
      courseId: 99,
      dueAt: DateTime.utc(2027, 1, 1),
      reminderMode: TaskReminderMode.none,
    );

    await expectLater(
      service.createTask(invalid),
      throwsA(isA<TaskValidationException>()),
    );
    await expectLater(
      service.updateTask(invalidWithId(invalid, 3)),
      throwsA(isA<TaskValidationException>()),
    );

    verifyNever(() => repository.insertTask(any()));
    verifyNever(() => repository.updateTask(any()));
  });

  test(
    'update trims the title and preserves all unrelated task fields',
    () async {
      final original = _task(
        id: 4,
        title: '  Renamed task  ',
        description: 'Keep this description',
        dueAt: DateTime.utc(2027, 2, 3, 9),
        priority: TaskPriority.high,
        courseId: 7,
        reminderMode: TaskReminderMode.manual,
        manualReminderOffset: TaskReminderInterval.threeHours,
      );
      Task? persisted;
      when(() => repository.updateTask(any())).thenAnswer((invocation) async {
        persisted = invocation.positionalArguments.single as Task;
      });

      await service.updateTask(original);

      expect(persisted!.id, 4);
      expect(persisted!.title, 'Renamed task');
      expect(persisted!.description, original.description);
      expect(persisted!.dueAt, original.dueAt);
      expect(persisted!.priority, original.priority);
      expect(persisted!.isCompleted, original.isCompleted);
      expect(persisted!.completedAt, original.completedAt);
      expect(persisted!.courseId, original.courseId);
      expect(persisted!.reminderMode, original.reminderMode);
      expect(persisted!.manualReminderOffset, original.manualReminderOffset);
      expect(persisted!.createdAt, original.createdAt);
      expect(persisted!.updatedAt, now);
      verify(() => repository.updateTask(any())).called(1);
    },
  );

  test('rejects an update without a local ID', () async {
    await expectLater(
      service.updateTask(
        _task(title: 'No ID', reminderMode: TaskReminderMode.none),
      ),
      throwsA(isA<ArgumentError>()),
    );
    verifyNever(() => repository.updateTask(any()));
  });

  test(
    'completing clears reminders and repeated completion is idempotent',
    () async {
      var stored = _task(
        id: 5,
        title: 'Complete me',
        description: 'Retain description',
        dueAt: DateTime.utc(2027, 1, 10),
        priority: TaskPriority.high,
        courseId: 7,
        reminderMode: TaskReminderMode.manual,
        manualReminderOffset: TaskReminderInterval.oneHour,
      );
      when(() => repository.getTaskById(5)).thenAnswer((_) async => stored);
      when(() => repository.updateTask(any())).thenAnswer((invocation) async {
        stored = invocation.positionalArguments.single as Task;
      });

      await service.completeTask(5);
      final firstCompletionAt = stored.completedAt;
      expect(stored.id, 5);
      expect(stored.isCompleted, isTrue);
      expect(stored.completedAt, now);
      expect(stored.reminderMode, TaskReminderMode.none);
      expect(stored.manualReminderOffset, isNull);
      expect(stored.title, 'Complete me');
      expect(stored.description, 'Retain description');
      expect(stored.dueAt, DateTime.utc(2027, 1, 10));
      expect(stored.priority, TaskPriority.high);
      expect(stored.courseId, 7);

      await service.completeTask(5);
      expect(stored.completedAt, firstCompletionAt);
      verify(() => repository.updateTask(any())).called(1);
    },
  );

  test('reopening clears completion but does not restore reminders', () async {
    var stored = _task(
      id: 6,
      title: 'Reopen me',
      description: 'Retain description',
      dueAt: DateTime.utc(2027, 1, 11),
      priority: TaskPriority.medium,
      isCompleted: true,
      completedAt: DateTime.utc(2026, 12, 20),
      courseId: 7,
      reminderMode: TaskReminderMode.none,
    );
    when(() => repository.getTaskById(6)).thenAnswer((_) async => stored);
    when(() => repository.updateTask(any())).thenAnswer((invocation) async {
      stored = invocation.positionalArguments.single as Task;
    });

    await service.reopenTask(6);

    expect(stored.id, 6);
    expect(stored.isCompleted, isFalse);
    expect(stored.completedAt, isNull);
    expect(stored.reminderMode, TaskReminderMode.none);
    expect(stored.manualReminderOffset, isNull);
    expect(stored.title, 'Reopen me');
    expect(stored.description, 'Retain description');
    expect(stored.dueAt, DateTime.utc(2027, 1, 11));
    expect(stored.courseId, 7);

    await service.reopenTask(6);
    verify(() => repository.updateTask(any())).called(1);
  });

  test(
    'retrieves tasks and deletes only through the Task repository',
    () async {
      final task = _task(
        id: 7,
        title: 'Read chapter',
        courseId: 7,
        reminderMode: TaskReminderMode.none,
      );
      when(() => repository.getTaskById(7)).thenAnswer((_) async => task);
      when(() => repository.getTasks()).thenAnswer((_) async => [task]);
      when(() => repository.getTasksForCourse(7))
          .thenAnswer((_) async => [task]);
      when(() => repository.deleteTask(7)).thenAnswer((_) async => true);

      expect(await service.getTaskById(7), task);
      expect(await service.getTasks(), [task]);
      expect(await service.getTasksForCourse(7), [task]);
      expect(await service.deleteTask(7), isTrue);

      verify(() => repository.getTaskById(7)).called(1);
      verify(() => repository.getTasks()).called(1);
      verify(() => repository.getTasksForCourse(7)).called(1);
      verify(() => repository.deleteTask(7)).called(1);
      verifyNever(() => courseRepository.deleteCourse(any()));
    },
  );

  test('reports missing tasks for completion and reopening', () async {
    when(() => repository.getTaskById(999)).thenAnswer((_) async => null);

    await expectLater(service.completeTask(999), throwsA(isA<StateError>()));
    await expectLater(service.reopenTask(999), throwsA(isA<StateError>()));
    verifyNever(() => repository.updateTask(any()));
  });

  test('propagates repository and course lookup failures', () async {
    when(() => repository.insertTask(any()))
        .thenAnswer((_) async => throw StateError('task write failed'));
    await expectLater(
      service.createTask(
        _task(title: 'Valid', reminderMode: TaskReminderMode.none),
      ),
      throwsA(isA<StateError>()),
    );

    when(() => courseRepository.getCourses())
        .thenAnswer((_) async => throw StateError('course lookup failed'));
    await expectLater(
      service.createTask(
        _task(
          title: 'Has course',
          courseId: 7,
          dueAt: DateTime.utc(2027, 1, 1),
          reminderMode: TaskReminderMode.none,
        ),
      ),
      throwsA(isA<StateError>()),
    );
  });
}

Task invalidWithId(Task task, int id) {
  return Task(
    id: id,
    title: task.title,
    description: task.description,
    dueAt: task.dueAt,
    priority: task.priority,
    isCompleted: task.isCompleted,
    completedAt: task.completedAt,
    courseId: task.courseId,
    reminderMode: task.reminderMode,
    manualReminderOffset: task.manualReminderOffset,
    createdAt: task.createdAt,
    updatedAt: task.updatedAt,
  );
}

Task _task({
  int? id,
  required String title,
  String? description,
  DateTime? dueAt,
  TaskPriority priority = TaskPriority.medium,
  bool isCompleted = false,
  DateTime? completedAt,
  int? courseId,
  TaskReminderMode reminderMode = TaskReminderMode.automatic,
  TaskReminderInterval? manualReminderOffset,
}) {
  return Task(
    id: id,
    title: title,
    description: description,
    dueAt: dueAt,
    priority: priority,
    isCompleted: isCompleted,
    completedAt: completedAt,
    courseId: courseId,
    reminderMode: reminderMode,
    manualReminderOffset: manualReminderOffset,
    createdAt: DateTime.utc(2026, 12, 1),
    updatedAt: DateTime.utc(2026, 12, 1),
  );
}
