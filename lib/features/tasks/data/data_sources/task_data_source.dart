import 'package:sqflite/sqflite.dart';
import 'package:student_app_project/features/tasks/data/data_sources/task_data_source_interface.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/data/models/task_reminder_occurrence.dart';

class TaskDataSourceImpl implements TaskDataSource {
  final Database database;

  const TaskDataSourceImpl({required this.database});

  @override
  Future<int> insertTask(Task task) {
    final values = task.toMap()..remove('id');
    return database.insert('tasks', values);
  }

  @override
  Future<Task?> getTaskById(int id) async {
    final rows = await database.query(
      'tasks',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : Task.fromMap(rows.single);
  }

  @override
  Future<List<Task>> getTasks() async {
    final rows = await database.query('tasks', orderBy: 'id ASC');
    return rows.map(Task.fromMap).toList();
  }

  @override
  Future<List<Task>> getTasksForCourse(int courseId) async {
    final rows = await database.query(
      'tasks',
      where: 'courseId = ?',
      whereArgs: [courseId],
      orderBy: 'id ASC',
    );
    return rows.map(Task.fromMap).toList();
  }

  @override
  Future<void> updateTask(Task task) async {
    final id = task.id;
    if (id == null) {
      throw ArgumentError('Cannot update a task without an ID.');
    }

    final values = task.toMap()..remove('id');
    final updatedCount = await database.update(
      'tasks',
      values,
      where: 'id = ?',
      whereArgs: [id],
    );
    if (updatedCount == 0) {
      throw StateError('Cannot update task: task not found.');
    }
  }

  @override
  Future<bool> deleteTask(int id) async {
    final deletedCount = await database.delete(
      'tasks',
      where: 'id = ?',
      whereArgs: [id],
    );
    return deletedCount > 0;
  }

  @override
  Future<List<TaskReminderOccurrence>> createReminderOccurrences(
    List<TaskReminderOccurrence> occurrences,
  ) async {
    if (occurrences.isEmpty) return [];

    return database.transaction((transaction) async {
      final created = <TaskReminderOccurrence>[];
      for (final occurrence in occurrences) {
        if (occurrence.id != null) {
          throw ArgumentError(
            'Cannot create a reminder occurrence with an existing ID.',
          );
        }

        final values = occurrence.toMap()..remove('id');
        final id = await transaction.insert(
          'task_reminder_occurrences',
          values,
        );
        created.add(
          TaskReminderOccurrence(
            id: id,
            taskId: occurrence.taskId,
            reminderKey: occurrence.reminderKey,
            scheduledAt: occurrence.scheduledAt,
            notificationId: occurrence.notificationId,
            status: occurrence.status,
          ),
        );
      }
      return created;
    });
  }

  @override
  Future<List<TaskReminderOccurrence>> getReminderOccurrencesForTask(
    int taskId,
  ) async {
    final rows = await database.query(
      'task_reminder_occurrences',
      where: 'taskId = ?',
      whereArgs: [taskId],
      orderBy: 'scheduledAt ASC, id ASC',
    );
    return rows.map(TaskReminderOccurrence.fromMap).toList();
  }

  @override
  Future<List<TaskReminderOccurrence>>
  getPendingAndScheduledReminderOccurrences({int? taskId}) async {
    final rows = await database.query(
      'task_reminder_occurrences',
      where: taskId == null
          ? 'status IN (?, ?)'
          : 'taskId = ? AND status IN (?, ?)',
      whereArgs: taskId == null
          ? [TaskReminderStatus.pending.name, TaskReminderStatus.scheduled.name]
          : [
              taskId,
              TaskReminderStatus.pending.name,
              TaskReminderStatus.scheduled.name,
            ],
      orderBy: 'scheduledAt ASC, id ASC',
    );
    return rows.map(TaskReminderOccurrence.fromMap).toList();
  }

  @override
  Future<void> updateReminderOccurrenceStatus(
    int id,
    TaskReminderStatus status,
  ) async {
    final updatedCount = await database.update(
      'task_reminder_occurrences',
      {'status': status.name},
      where: 'id = ?',
      whereArgs: [id],
    );
    if (updatedCount == 0) {
      throw StateError('Cannot update reminder occurrence: not found.');
    }
  }

  @override
  Future<void> updateReminderOccurrenceSchedule(
    int id, {
    required DateTime scheduledAt,
    required int notificationId,
  }) async {
    final updatedCount = await database.update(
      'task_reminder_occurrences',
      {
        'scheduledAt': scheduledAt.toIso8601String(),
        'notificationId': notificationId,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    if (updatedCount == 0) {
      throw StateError('Cannot update reminder occurrence: not found.');
    }
  }

  @override
  Future<int> deleteReminderOccurrencesForTask(int taskId) {
    return database.delete(
      'task_reminder_occurrences',
      where: 'taskId = ?',
      whereArgs: [taskId],
    );
  }

  @override
  Future<bool> deleteTaskAndQueuePendingCancellations(
    int id, {
    required List<int> notificationIds,
    required DateTime queuedAt,
  }) async {
    return database.transaction((transaction) async {
      final deletedCount = await transaction.delete(
        'tasks',
        where: 'id = ?',
        whereArgs: [id],
      );
      if (deletedCount == 0) return false;

      final timestamp = queuedAt.toIso8601String();
      for (final notificationId in notificationIds) {
        await transaction.insert('pending_notification_cancellations', {
          'notificationId': notificationId,
          'createdAt': timestamp,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      return true;
    });
  }

  @override
  Future<List<int>> getPendingNotificationCancellations() async {
    final rows = await database.query(
      'pending_notification_cancellations',
      columns: ['notificationId'],
      orderBy: 'createdAt ASC, notificationId ASC',
    );
    return rows.map((row) => row['notificationId'] as int).toList();
  }

  @override
  Future<void> removePendingNotificationCancellation(int notificationId) async {
    await database.delete(
      'pending_notification_cancellations',
      where: 'notificationId = ?',
      whereArgs: [notificationId],
    );
  }
}
