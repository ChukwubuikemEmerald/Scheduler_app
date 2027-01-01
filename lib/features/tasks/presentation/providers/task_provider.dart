import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:student_app_project/core/notifications/notification_provider.dart';
import 'package:student_app_project/features/courses/presentation/providers/course_provider.dart';
import 'package:student_app_project/features/tasks/data/data_sources/task_data_source.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/data/repositories/task_repository_impl.dart';
import 'package:student_app_project/features/tasks/domain/task_query.dart';
import 'package:student_app_project/features/tasks/domain/task_reminder_scheduler.dart';
import 'package:student_app_project/features/tasks/domain/task_reminder_startup_coordinator.dart';
import 'package:student_app_project/features/tasks/domain/task_repository.dart';
import 'package:student_app_project/features/tasks/domain/task_service.dart';
import 'package:student_app_project/features/tasks/domain/task_validator.dart';

final taskRepositoryProvider = FutureProvider<TaskRepository>((ref) async {
  final database = await ref.watch(databaseProvider.future);
  return TaskRepositoryImpl(
    dataSource: TaskDataSourceImpl(database: database),
  );
});

final taskReminderSchedulerProvider =
    FutureProvider<TaskReminderScheduler>((ref) async {
      final repository = await ref.watch(taskRepositoryProvider.future);
      final notificationService = ref.watch(notificationServiceProvider);
      return TaskReminderScheduler(
        repository: repository,
        notificationService: notificationService,
      );
    });

final taskReminderStartupCoordinatorProvider =
    FutureProvider<TaskReminderStartupCoordinator>((ref) async {
      final repository = await ref.watch(taskRepositoryProvider.future);
      final notificationService = ref.watch(notificationServiceProvider);
      final scheduler = await ref.watch(taskReminderSchedulerProvider.future);
      return TaskReminderStartupCoordinator(
        repository: repository,
        notificationService: notificationService,
        scheduler: scheduler,
      );
    });

final notificationStartupProvider =
    FutureProvider<TaskReminderStartupResult>((ref) async {
      final coordinator = await ref.watch(
        taskReminderStartupCoordinatorProvider.future,
      );
      return coordinator.initializeAndReconcile();
    });

final taskServiceProvider = FutureProvider<TaskService>((ref) async {
  final repository = await ref.watch(taskRepositoryProvider.future);
  final courseRepository = await ref.watch(courseRepositoryProvider.future);
  final reminderScheduler = await ref.watch(
    taskReminderSchedulerProvider.future,
  );

  return TaskService(
    repository: repository,
    courseRepository: courseRepository,
    validator: const TaskValidator(),
    reminderScheduler: reminderScheduler,
  );
});

final taskQueryProvider = Provider<TaskQuery>((ref) => TaskQuery());

final taskProvider = AsyncNotifierProvider<TaskNotifier, List<Task>>(
  TaskNotifier.new,
);

final tasksForCourseProvider = FutureProvider.family<List<Task>, int>((
  ref,
  courseId,
) async {
  final service = await ref.watch(taskServiceProvider.future);
  return service.getTasksForCourse(courseId);
});

class TaskNotifier extends AsyncNotifier<List<Task>> {
  @override
  Future<List<Task>> build() async {
    final service = await ref.watch(taskServiceProvider.future);
    return service.getTasks();
  }

  Future<int> createTask(Task task) async {
    final service = await ref.read(taskServiceProvider.future);
    final id = await service.createTask(task);
    _invalidateCourses([task.courseId]);
    await _refresh(service);
    return id;
  }

  Future<void> updateTask(Task task) async {
    final previousCourseId = _courseIdForTask(task.id);
    final service = await ref.read(taskServiceProvider.future);
    await service.updateTask(task);
    _invalidateCourses([previousCourseId, task.courseId]);
    await _refresh(service);
  }

  Future<void> completeTask(int id) async {
    final courseId = _courseIdForTask(id);
    final service = await ref.read(taskServiceProvider.future);
    await service.completeTask(id);
    _invalidateCourses([courseId]);
    await _refresh(service);
  }

  Future<void> reopenTask(int id) async {
    final courseId = _courseIdForTask(id);
    final service = await ref.read(taskServiceProvider.future);
    await service.reopenTask(id);
    _invalidateCourses([courseId]);
    await _refresh(service);
  }

  Future<bool> deleteTask(int id) async {
    final courseId = _courseIdForTask(id);
    final service = await ref.read(taskServiceProvider.future);
    final deleted = await service.deleteTask(id);
    if (deleted) {
      _invalidateCourses([courseId]);
      await _refresh(service);
    }
    return deleted;
  }

  Future<void> refresh() async {
    final service = await ref.read(taskServiceProvider.future);
    await _refresh(service);
  }

  Future<List<Task>> getTasksForCourse(int courseId) async {
    final service = await ref.read(taskServiceProvider.future);
    return service.getTasksForCourse(courseId);
  }

  int? _courseIdForTask(int? id) {
    if (id == null) return null;
    final tasks = state.asData?.value ?? const <Task>[];
    for (final task in tasks) {
      if (task.id == id) return task.courseId;
    }
    return null;
  }

  void _invalidateCourses(Iterable<int?> courseIds) {
    for (final courseId in courseIds.toSet()) {
      if (courseId != null) {
        ref.invalidate(tasksForCourseProvider(courseId));
      }
    }
  }

  Future<void> _refresh(TaskService service) async {
    state = const AsyncLoading<List<Task>>();
    try {
      state = AsyncData(await service.getTasks());
    } catch (error, stackTrace) {
      state = AsyncError(error, stackTrace);
      rethrow;
    }
  }
}
