import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/data/models/task_reminder_occurrence.dart';

abstract interface class TaskRepository {
  Future<int> insertTask(Task task);

  Future<Task?> getTaskById(int id);

  Future<List<Task>> getTasks();

  Future<List<Task>> getTasksForCourse(int courseId);

  Future<void> updateTask(Task task);

  Future<bool> deleteTask(int id);

  Future<List<TaskReminderOccurrence>> createReminderOccurrences(
    List<TaskReminderOccurrence> occurrences,
  );

  Future<List<TaskReminderOccurrence>> getReminderOccurrencesForTask(
    int taskId,
  );

  Future<List<TaskReminderOccurrence>>
  getPendingAndScheduledReminderOccurrences({int? taskId});

  Future<void> updateReminderOccurrenceStatus(
    int id,
    TaskReminderStatus status,
  );

  Future<void> updateReminderOccurrenceSchedule(
    int id, {
    required DateTime scheduledAt,
    required int notificationId,
  });

  Future<int> deleteReminderOccurrencesForTask(int taskId);

  Future<bool> deleteTaskAndQueuePendingCancellations(
    int id, {
    required List<int> notificationIds,
    required DateTime queuedAt,
  });

  Future<List<int>> getPendingNotificationCancellations();

  Future<void> removePendingNotificationCancellation(int notificationId);
}
