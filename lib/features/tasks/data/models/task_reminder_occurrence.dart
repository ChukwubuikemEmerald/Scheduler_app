enum TaskReminderStatus { pending, scheduled, fired, expired, cancelled }

class TaskReminderOccurrence {
  final int? id;
  final int taskId;
  final String reminderKey;
  final DateTime scheduledAt;
  final int notificationId;
  final TaskReminderStatus status;

  const TaskReminderOccurrence({
    this.id,
    required this.taskId,
    required this.reminderKey,
    required this.scheduledAt,
    required this.notificationId,
    this.status = TaskReminderStatus.pending,
  });

  Map<String, dynamic> toMap() => {
    'id': id,
    'taskId': taskId,
    'reminderKey': reminderKey,
    'scheduledAt': scheduledAt.toIso8601String(),
    'notificationId': notificationId,
    'status': status.name,
  };

  factory TaskReminderOccurrence.fromMap(Map<String, dynamic> map) =>
      TaskReminderOccurrence(
        id: map['id'] as int?,
        taskId: map['taskId'] as int,
        reminderKey: map['reminderKey'] as String,
        scheduledAt: DateTime.parse(map['scheduledAt'] as String),
        notificationId: map['notificationId'] as int,
        status: TaskReminderStatus.values.byName(map['status'] as String),
      );
}
