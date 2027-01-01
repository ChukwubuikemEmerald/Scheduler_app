import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/domain/task_service.dart';
import 'package:student_app_project/features/tasks/presentation/providers/task_provider.dart';

class MockTaskService extends Mock implements TaskService {}

class FakeTask extends Fake implements Task {}

void main() {
  setUpAll(() => registerFallbackValue(FakeTask()));

  late MockTaskService service;
  final firstTask = _task(id: 1, title: 'First', courseId: 7);
  final secondTask = _task(id: 2, title: 'Second', courseId: 8);

  setUp(() {
    service = MockTaskService();
  });

  ProviderContainer createContainer() => ProviderContainer(
    overrides: [taskServiceProvider.overrideWith((ref) async => service)],
  );

  test('provider exposes loading, loaded, and error states', () async {
    final loading = Completer<List<Task>>();
    when(() => service.getTasks()).thenAnswer((_) => loading.future);
    final container = createContainer();
    addTearDown(container.dispose);
    final subscription = container.listen(taskProvider, (_, _) {});
    addTearDown(subscription.close);

    expect(container.read(taskProvider), isA<AsyncLoading<List<Task>>>());
    loading.complete([firstTask]);
    expect(await container.read(taskProvider.future), [firstTask]);

    when(() => service.getTasks())
        .thenAnswer((_) async => throw StateError('task load failed'));
    await expectLater(
      container.read(taskProvider.notifier).refresh(),
      throwsA(isA<StateError>()),
    );
    expect(container.read(taskProvider).hasError, isTrue);
  });

  test(
    'mutations refresh task state and course lookup delegates to service',
    () async {
      final tasks = <Task>[firstTask];
      when(() => service.getTasks())
          .thenAnswer((_) async => List<Task>.of(tasks));
      when(() => service.createTask(secondTask)).thenAnswer((_) async {
        tasks.add(secondTask);
        return secondTask.id!;
      });
      when(() => service.updateTask(any())).thenAnswer((invocation) async {
        final updated = invocation.positionalArguments.single as Task;
        tasks[tasks.indexWhere((task) => task.id == updated.id)] = updated;
      });
      when(() => service.completeTask(2)).thenAnswer((_) async {
        tasks[1] = _task(
          id: 2,
          title: 'Second',
          courseId: 8,
          isCompleted: true,
          completedAt: DateTime.utc(2026, 12, 26, 12),
        );
      });
      when(() => service.reopenTask(2)).thenAnswer((_) async {
        tasks[1] = secondTask;
      });
      when(() => service.deleteTask(2)).thenAnswer((_) async {
        tasks.removeWhere((task) => task.id == 2);
        return true;
      });
      when(() => service.getTasksForCourse(7))
          .thenAnswer((_) async => [firstTask]);

      final container = createContainer();
      addTearDown(container.dispose);
      await container.read(taskProvider.future);
      final notifier = container.read(taskProvider.notifier);

      expect(await notifier.createTask(secondTask), 2);
      expect(container.read(taskProvider).requireValue, [
        firstTask,
        secondTask,
      ]);

      final updatedSecond = _task(id: 2, title: 'Updated', courseId: 8);
      await notifier.updateTask(updatedSecond);
      expect(container.read(taskProvider).requireValue.last.title, 'Updated');

      await notifier.completeTask(2);
      expect(
        container.read(taskProvider).requireValue.last.isCompleted,
        isTrue,
      );
      await notifier.reopenTask(2);
      expect(
        container.read(taskProvider).requireValue.last.isCompleted,
        isFalse,
      );

      expect(await notifier.getTasksForCourse(7), [firstTask]);
      expect(await container.read(tasksForCourseProvider(7).future), [
        firstTask,
      ]);

      expect(await notifier.deleteTask(2), isTrue);
      expect(container.read(taskProvider).requireValue, [firstTask]);
      verify(() => service.getTasks()).called(6);
      verify(() => service.getTasksForCourse(7)).called(2);
    },
  );
}

Task _task({
  required int id,
  required String title,
  int? courseId,
  bool isCompleted = false,
  DateTime? completedAt,
}) => Task(
  id: id,
  title: title,
  courseId: courseId,
  isCompleted: isCompleted,
  completedAt: completedAt,
  reminderMode: TaskReminderMode.none,
  createdAt: DateTime.utc(2026, 12, 1, id),
);
