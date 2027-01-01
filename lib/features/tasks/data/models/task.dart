enum TaskPriority { low, medium, high }

enum TaskReminderMode { automatic, manual, none }

enum TaskReminderInterval {
  fifteenMinutes(15),
  thirtyMinutes(30),
  oneHour(60),
  threeHours(180),
  oneDay(1440);

  const TaskReminderInterval(this.minutes);

  final int minutes;

  static TaskReminderInterval fromMinutes(int minutes) {
    return values.firstWhere(
      (interval) => interval.minutes == minutes,
      orElse: () => throw ArgumentError.value(
        minutes,
        'minutes',
        'Unsupported manual reminder interval.',
      ),
    );
  }
}

class Task {
  final int? id;
  final String title;
  final String? description;
  final DateTime? dueAt;
  final TaskPriority priority;
  final bool isCompleted;
  final DateTime? completedAt;
  final int? courseId;
  final TaskReminderMode reminderMode;
  final TaskReminderInterval? manualReminderOffset;
  final DateTime createdAt;
  final DateTime updatedAt;

  Task({
    this.id,
    required this.title,
    this.description,
    this.dueAt,
    this.priority = TaskPriority.medium,
    this.isCompleted = false,
    this.completedAt,
    this.courseId,
    this.reminderMode = TaskReminderMode.automatic,
    this.manualReminderOffset,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? createdAt ?? DateTime.now();

  Map<String, dynamic> toMap() => {
    'id': id,
    'title': title,
    'description': description,
    'dueAt': dueAt?.toIso8601String(),
    'priority': priority.name,
    'isCompleted': isCompleted ? 1 : 0,
    'completedAt': completedAt?.toIso8601String(),
    'courseId': courseId,
    'reminderMode': reminderMode.name,
    'manualReminderOffset': manualReminderOffset?.minutes,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory Task.fromMap(Map<String, dynamic> map) => Task(
    id: map['id'] as int?,
    title: map['title'] as String,
    description: map['description'] as String?,
    dueAt: map['dueAt'] == null ? null : DateTime.parse(map['dueAt'] as String),
    priority: TaskPriority.values.byName(map['priority'] as String),
    isCompleted: (map['isCompleted'] as num) != 0,
    completedAt: map['completedAt'] == null
        ? null
        : DateTime.parse(map['completedAt'] as String),
    courseId: map['courseId'] as int?,
    reminderMode: TaskReminderMode.values.byName(map['reminderMode'] as String),
    manualReminderOffset: map['manualReminderOffset'] == null
        ? null
        : TaskReminderInterval.fromMinutes(
            (map['manualReminderOffset'] as num).toInt(),
          ),
    createdAt: DateTime.parse(map['createdAt'] as String),
    updatedAt: DateTime.parse(map['updatedAt'] as String),
  );
}
