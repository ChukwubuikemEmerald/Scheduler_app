import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:student_app_project/features/tasks/data/data_sources/task_data_source_interface.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/data/models/task_reminder_occurrence.dart';
import 'package:student_app_project/features/tasks/data/repositories/task_repository_impl.dart';
import 'package:student_app_project/features/tasks/domain/task_repository.dart';

class MockTaskDataSource extends Mock implements TaskDataSource {}

void main() {
  late MockTaskDataSource dataSource;
  late TaskRepository repository;
  late Task task;
  late TaskReminderOccurrence occurrence;

  setUp(() {
    dataSource = MockTaskDataSource();
    repository = TaskRepositoryImpl(dataSource: dataSource);
    task = Task(
      id: 8,
      title: 'Submit report',
      createdAt: DateTime.utc(2026, 12, 1),
      updatedAt: DateTime.utc(2026, 12, 1),
    );
    occurrence = TaskReminderOccurrence(
      id: 12,
      taskId: 8,
      reminderKey: 'primary',
      scheduledAt: DateTime.utc(2027, 1, 15, 10),
      notificationId: 6001,
    );
  });

  test('delegates Task operations and returns datasource values', () async {
    when(() => dataSource.insertTask(task)).thenAnswer((_) async => 8);
    when(() => dataSource.getTaskById(8)).thenAnswer((_) async => task);
    when(() => dataSource.getTasks()).thenAnswer((_) async => [task]);
    when(() => dataSource.getTasksForCourse(3)).thenAnswer((_) async => [task]);
    when(() => dataSource.updateTask(task)).thenAnswer((_) async {});
    when(() => dataSource.deleteTask(8)).thenAnswer((_) async => true);

    expect(await repository.insertTask(task), 8);
    expect(await repository.getTaskById(8), task);
    expect(await repository.getTasks(), [task]);
    expect(await repository.getTasksForCourse(3), [task]);
    await repository.updateTask(task);
    expect(await repository.deleteTask(8), isTrue);

    verify(() => dataSource.insertTask(task)).called(1);
    verify(() => dataSource.getTaskById(8)).called(1);
    verify(() => dataSource.getTasks()).called(1);
    verify(() => dataSource.getTasksForCourse(3)).called(1);
    verify(() => dataSource.updateTask(task)).called(1);
    verify(() => dataSource.deleteTask(8)).called(1);
  });

  test('delegates reminder operations and returns datasource values', () async {
    final requestedOccurrences = [occurrence];
    when(() => dataSource.createReminderOccurrences(requestedOccurrences))
        .thenAnswer((_) async => [occurrence]);
    when(() => dataSource.getReminderOccurrencesForTask(8))
        .thenAnswer((_) async => [occurrence]);
    when(() => dataSource.getPendingAndScheduledReminderOccurrences(taskId: 8))
        .thenAnswer((_) async => [occurrence]);
    when(
      () => dataSource.updateReminderOccurrenceStatus(
        12,
        TaskReminderStatus.scheduled,
      ),
    ).thenAnswer((_) async {});
    when(
      () => dataSource.updateReminderOccurrenceSchedule(
        12,
        scheduledAt: DateTime.utc(2027, 1, 16, 10),
        notificationId: 6002,
      ),
    ).thenAnswer((_) async {});
    when(() => dataSource.deleteReminderOccurrencesForTask(8))
        .thenAnswer((_) async => 1);

    expect(await repository.createReminderOccurrences(requestedOccurrences), [
      occurrence,
    ]);
    expect(await repository.getReminderOccurrencesForTask(8), [occurrence]);
    expect(
      await repository.getPendingAndScheduledReminderOccurrences(taskId: 8),
      [occurrence],
    );
    await repository.updateReminderOccurrenceStatus(
      12,
      TaskReminderStatus.scheduled,
    );
    await repository.updateReminderOccurrenceSchedule(
      12,
      scheduledAt: DateTime.utc(2027, 1, 16, 10),
      notificationId: 6002,
    );
    expect(await repository.deleteReminderOccurrencesForTask(8), 1);

    verify(() => dataSource.createReminderOccurrences(requestedOccurrences))
        .called(1);
    verify(() => dataSource.getReminderOccurrencesForTask(8)).called(1);
    verify(
      () => dataSource.getPendingAndScheduledReminderOccurrences(taskId: 8),
    ).called(1);
    verify(
      () => dataSource.updateReminderOccurrenceStatus(
        12,
        TaskReminderStatus.scheduled,
      ),
    ).called(1);
    verify(
      () => dataSource.updateReminderOccurrenceSchedule(
        12,
        scheduledAt: DateTime.utc(2027, 1, 16, 10),
        notificationId: 6002,
      ),
    ).called(1);
    verify(() => dataSource.deleteReminderOccurrencesForTask(8)).called(1);
  });

  test('propagates datasource failures', () async {
    when(() => dataSource.insertTask(task))
        .thenAnswer((_) async => throw StateError('write failed'));

    await expectLater(repository.insertTask(task), throwsStateError);
    verify(() => dataSource.insertTask(task)).called(1);
  });
}
