import 'package:flutter_test/flutter_test.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';

void main() {
  final createdAt = DateTime.utc(2026, 12, 1, 10, 30);
  final updatedAt = DateTime.utc(2026, 12, 2, 11, 45);

  test('serializes and deserializes task fields and enum values', () {
    final task = Task(
      id: 7,
      title: 'Submit assignment',
      description: 'Upload the final report',
      dueAt: DateTime.utc(2026, 12, 10, 17),
      priority: TaskPriority.high,
      isCompleted: true,
      completedAt: DateTime.utc(2026, 12, 9, 16),
      courseId: 3,
      reminderMode: TaskReminderMode.manual,
      manualReminderOffset: TaskReminderInterval.threeHours,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );

    final map = task.toMap();

    expect(map['priority'], 'high');
    expect(map['isCompleted'], 1);
    expect(map['reminderMode'], 'manual');
    expect(map['manualReminderOffset'], 180);
    expect(map['dueAt'], '2026-12-10T17:00:00.000Z');

    final decoded = Task.fromMap(map);
    expect(decoded.id, 7);
    expect(decoded.title, task.title);
    expect(decoded.description, task.description);
    expect(decoded.dueAt, task.dueAt);
    expect(decoded.priority, TaskPriority.high);
    expect(decoded.isCompleted, isTrue);
    expect(decoded.completedAt, task.completedAt);
    expect(decoded.courseId, 3);
    expect(decoded.reminderMode, TaskReminderMode.manual);
    expect(decoded.manualReminderOffset, TaskReminderInterval.threeHours);
    expect(decoded.createdAt, createdAt);
    expect(decoded.updatedAt, updatedAt);
  });

  test('supports optional values and default priority and reminder mode', () {
    final task = Task(
      title: 'Read chapter',
      createdAt: createdAt,
      updatedAt: updatedAt,
    );

    final map = task.toMap();
    expect(map['description'], isNull);
    expect(map['dueAt'], isNull);
    expect(map['completedAt'], isNull);
    expect(map['courseId'], isNull);
    expect(map['manualReminderOffset'], isNull);
    expect(map['priority'], 'medium');
    expect(map['isCompleted'], 0);
    expect(map['reminderMode'], 'automatic');

    final decoded = Task.fromMap(map);
    expect(decoded.description, isNull);
    expect(decoded.dueAt, isNull);
    expect(decoded.completedAt, isNull);
    expect(decoded.courseId, isNull);
    expect(decoded.manualReminderOffset, isNull);
    expect(decoded.isCompleted, isFalse);
  });

  test('round-trips every priority and reminder mode', () {
    for (final priority in TaskPriority.values) {
      for (final reminderMode in TaskReminderMode.values) {
        final task = Task(
          title: 'Enum conversion',
          priority: priority,
          reminderMode: reminderMode,
          manualReminderOffset: reminderMode == TaskReminderMode.manual
              ? TaskReminderInterval.fifteenMinutes
              : null,
          createdAt: createdAt,
          updatedAt: updatedAt,
        );
        final decoded = Task.fromMap(task.toMap());

        expect(decoded.priority, priority);
        expect(decoded.reminderMode, reminderMode);
      }
    }
  });

  test('maps supported manual reminder intervals to minute values', () {
    expect(TaskReminderInterval.values.map((interval) => interval.minutes), [
      15,
      30,
      60,
      180,
      1440,
    ]);

    for (final interval in TaskReminderInterval.values) {
      expect(TaskReminderInterval.fromMinutes(interval.minutes), interval);
    }

    expect(() => TaskReminderInterval.fromMinutes(45), throwsArgumentError);
  });
}
