import 'package:student_app_project/features/courses/data/data_sources/datasource_interface.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/domain/task_reminder_scheduler.dart';
import 'package:student_app_project/features/tasks/domain/task_repository.dart';
import 'package:student_app_project/features/tasks/domain/task_validator.dart';

class TaskService {
  final TaskRepository repository;
  final CourseRepository courseRepository;
  final TaskValidator validator;
  final TaskReminderScheduler? reminderScheduler;
  final DateTime Function() _clock;

  const TaskService({
    required this.repository,
    required this.courseRepository,
    required this.validator,
    this.reminderScheduler,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  Future<int> createTask(Task task) async {
    final normalized = _copyTask(task, title: task.title.trim());
    await _validate(normalized);
    final id = await repository.insertTask(normalized);
    final saved = _copyTask(normalized, id: id);
    if (saved.isCompleted) {
      await _cancelSafely(id);
    } else {
      await _reconcileSafely(saved);
    }
    return id;
  }

  Future<void> updateTask(Task task) async {
    if (task.id == null) {
      throw ArgumentError('Cannot update a task without an ID.');
    }

    final normalized = _copyTask(
      task,
      title: task.title.trim(),
      updatedAt: _clock(),
    );
    await _validate(normalized);
    await repository.updateTask(normalized);
    if (normalized.isCompleted) {
      await _cancelSafely(normalized.id!);
    } else {
      await _reconcileSafely(normalized);
    }
  }

  Future<Task?> getTaskById(int id) => repository.getTaskById(id);

  Future<List<Task>> getTasks() => repository.getTasks();

  Future<List<Task>> getTasksForCourse(int courseId) =>
      repository.getTasksForCourse(courseId);

  Future<void> completeTask(int id) async {
    final task = await _getTaskOrThrow(id);
    if (task.isCompleted &&
        task.completedAt != null &&
        task.reminderMode == TaskReminderMode.none &&
        task.manualReminderOffset == null) {
      await _cancelSafely(id);
      return;
    }

    final now = _clock();
    final completed = _copyTask(
      task,
      isCompleted: true,
      completedAt: task.completedAt ?? now,
      reminderMode: TaskReminderMode.none,
      clearManualReminderOffset: true,
      updatedAt: now,
    );
    await _validate(completed);
    await repository.updateTask(completed);
    await _cancelSafely(id);
  }

  Future<void> reopenTask(int id) async {
    final task = await _getTaskOrThrow(id);
    if (!task.isCompleted && task.completedAt == null) return;

    final reopened = _copyTask(
      task,
      isCompleted: false,
      clearCompletedAt: true,
      reminderMode: TaskReminderMode.none,
      clearManualReminderOffset: true,
      updatedAt: _clock(),
    );
    await _validate(reopened);
    await repository.updateTask(reopened);
    await _cancelSafely(id);
  }

  Future<bool> deleteTask(int id) async {
    final scheduler = reminderScheduler;
    if (scheduler == null) {
      return repository.deleteTask(id);
    }

    final activeOccurrences = await repository
        .getPendingAndScheduledReminderOccurrences(taskId: id);
    if (activeOccurrences.isEmpty) {
      return repository.deleteTask(id);
    }

    final notificationIds = activeOccurrences
        .map((occurrence) => occurrence.notificationId)
        .toList();
    final failedNotificationIds = await scheduler.cancelNotificationIds(
      notificationIds,
    );
    if (failedNotificationIds.isEmpty) {
      return repository.deleteTask(id);
    }

    return repository.deleteTaskAndQueuePendingCancellations(
      id,
      notificationIds: failedNotificationIds,
      queuedAt: _clock(),
    );
  }

  Future<void> _reconcileSafely(Task task) async {
    final scheduler = reminderScheduler;
    if (scheduler == null) return;
    try {
      await scheduler.reconcileTaskReminders(task);
    } catch (_) {
      // Reminder scheduling failures must never turn a successful task write
      // into a failed task operation.
    }
  }

  Future<void> _cancelSafely(int taskId) async {
    final scheduler = reminderScheduler;
    if (scheduler == null) return;
    try {
      await scheduler.cancelTaskReminders(taskId);
    } catch (_) {
      // Reminder cancellation failures must never turn a successful task write
      // into a failed task operation.
    }
  }

  Future<Task> _getTaskOrThrow(int id) async {
    final task = await repository.getTaskById(id);
    if (task == null) {
      throw StateError('Task not found.');
    }
    return task;
  }

  Future<void> _validate(Task task) async {
    final courseId = task.courseId;
    final existingCourseIds = courseId == null
        ? const <int>{}
        : {
            for (final course in await courseRepository.getCourses())
              if (course.id != null) course.id!,
          };
    final errors = validator.validate(
      task,
      existingCourseIds: existingCourseIds,
    );
    if (errors.isNotEmpty) {
      throw TaskValidationException(errors);
    }
  }

  Task _copyTask(
    Task task, {
    int? id,
    String? title,
    bool? isCompleted,
    DateTime? completedAt,
    bool clearCompletedAt = false,
    TaskReminderMode? reminderMode,
    bool clearManualReminderOffset = false,
    DateTime? updatedAt,
  }) {
    return Task(
      id: id ?? task.id,
      title: title ?? task.title,
      description: task.description,
      dueAt: task.dueAt,
      priority: task.priority,
      isCompleted: isCompleted ?? task.isCompleted,
      completedAt: clearCompletedAt ? null : completedAt ?? task.completedAt,
      courseId: task.courseId,
      reminderMode: reminderMode ?? task.reminderMode,
      manualReminderOffset: clearManualReminderOffset
          ? null
          : task.manualReminderOffset,
      createdAt: task.createdAt,
      updatedAt: updatedAt ?? task.updatedAt,
    );
  }
}
