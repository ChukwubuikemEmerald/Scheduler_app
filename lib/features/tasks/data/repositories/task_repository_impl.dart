import 'package:student_app_project/features/tasks/data/data_sources/task_data_source_interface.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/data/models/task_reminder_occurrence.dart';
import 'package:student_app_project/features/tasks/domain/task_repository.dart';

class TaskRepositoryImpl implements TaskRepository {
  final TaskDataSource dataSource;

  const TaskRepositoryImpl({required this.dataSource});

  @override
  Future<int> insertTask(Task task) => dataSource.insertTask(task);

  @override
  Future<Task?> getTaskById(int id) => dataSource.getTaskById(id);

  @override
  Future<List<Task>> getTasks() => dataSource.getTasks();

  @override
  Future<List<Task>> getTasksForCourse(int courseId) =>
      dataSource.getTasksForCourse(courseId);

  @override
  Future<void> updateTask(Task task) => dataSource.updateTask(task);

  @override
  Future<bool> deleteTask(int id) => dataSource.deleteTask(id);

  @override
  Future<List<TaskReminderOccurrence>> createReminderOccurrences(
    List<TaskReminderOccurrence> occurrences,
  ) => dataSource.createReminderOccurrences(occurrences);

  @override
  Future<List<TaskReminderOccurrence>> getReminderOccurrencesForTask(
    int taskId,
  ) => dataSource.getReminderOccurrencesForTask(taskId);

  @override
  Future<List<TaskReminderOccurrence>>
  getPendingAndScheduledReminderOccurrences({int? taskId}) =>
      dataSource.getPendingAndScheduledReminderOccurrences(taskId: taskId);

  @override
  Future<void> updateReminderOccurrenceStatus(
    int id,
    TaskReminderStatus status,
  ) => dataSource.updateReminderOccurrenceStatus(id, status);

  @override
  Future<void> updateReminderOccurrenceSchedule(
    int id, {
    required DateTime scheduledAt,
    required int notificationId,
  }) => dataSource.updateReminderOccurrenceSchedule(
    id,
    scheduledAt: scheduledAt,
    notificationId: notificationId,
  );

  @override
  Future<int> deleteReminderOccurrencesForTask(int taskId) =>
      dataSource.deleteReminderOccurrencesForTask(taskId);

  @override
  Future<bool> deleteTaskAndQueuePendingCancellations(
    int id, {
    required List<int> notificationIds,
    required DateTime queuedAt,
  }) => dataSource.deleteTaskAndQueuePendingCancellations(
    id,
    notificationIds: notificationIds,
    queuedAt: queuedAt,
  );

  @override
  Future<List<int>> getPendingNotificationCancellations() =>
      dataSource.getPendingNotificationCancellations();

  @override
  Future<void> removePendingNotificationCancellation(int notificationId) =>
      dataSource.removePendingNotificationCancellation(notificationId);
}
