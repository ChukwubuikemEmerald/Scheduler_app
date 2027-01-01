import 'package:flutter_test/flutter_test.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/domain/task_reminder_calculator.dart';

void main() {
  const calculator = TaskReminderCalculator();
  final now = DateTime.utc(2027, 3, 10, 10, 0);
  final dueAt = DateTime.utc(2027, 3, 12, 14, 0);

  Task makeTask({
    int? id = 1,
    DateTime? dueAt,
    TaskPriority priority = TaskPriority.medium,
    TaskReminderMode reminderMode = TaskReminderMode.automatic,
    TaskReminderInterval? manualReminderOffset,
    bool isCompleted = false,
    DateTime? completedAt,
  }) {
    return Task(
      id: id,
      title: 'Test task',
      dueAt: dueAt,
      priority: priority,
      reminderMode: reminderMode,
      manualReminderOffset: manualReminderOffset,
      isCompleted: isCompleted,
      completedAt: completedAt,
      createdAt: now,
      updatedAt: now,
    );
  }

  group('automatic reminder rules', () {
    test('high priority schedules 60m and 30m before due time, both audible', () {
      final reminders = calculator.calculate(
        makeTask(dueAt: dueAt, priority: TaskPriority.high),
        now: now,
      );

      expect(reminders, [
        PlannedTaskReminder(
          reminderKey: 'auto_high_60m',
          offsetMinutes: 60,
          scheduledAt: dueAt.subtract(const Duration(minutes: 60)),
          silent: false,
        ),
        PlannedTaskReminder(
          reminderKey: 'auto_high_30m',
          offsetMinutes: 30,
          scheduledAt: dueAt.subtract(const Duration(minutes: 30)),
          silent: false,
        ),
      ]);
    });

    test('medium priority schedules 30m before due time, silent', () {
      final reminders = calculator.calculate(
        makeTask(dueAt: dueAt, priority: TaskPriority.medium),
        now: now,
      );

      expect(reminders, [
        PlannedTaskReminder(
          reminderKey: 'auto_medium_30m',
          offsetMinutes: 30,
          scheduledAt: dueAt.subtract(const Duration(minutes: 30)),
          silent: true,
        ),
      ]);
    });

    test('low priority schedules 60m before due time, silent', () {
      final reminders = calculator.calculate(
        makeTask(dueAt: dueAt, priority: TaskPriority.low),
        now: now,
      );

      expect(reminders, [
        PlannedTaskReminder(
          reminderKey: 'auto_low_60m',
          offsetMinutes: 60,
          scheduledAt: dueAt.subtract(const Duration(minutes: 60)),
          silent: true,
        ),
      ]);
    });
  });

  group('manual reminder rules', () {
    for (final interval in TaskReminderInterval.values) {
      test(
        'manual ${interval.minutes}m schedules exactly one audible reminder',
        () {
          final reminders = calculator.calculate(
            makeTask(
              dueAt: dueAt,
              priority: TaskPriority.low,
              reminderMode: TaskReminderMode.manual,
              manualReminderOffset: interval,
            ),
            now: now,
          );

          expect(reminders, [
            PlannedTaskReminder(
              reminderKey: 'manual_${interval.minutes}m',
              offsetMinutes: interval.minutes,
              scheduledAt: dueAt.subtract(Duration(minutes: interval.minutes)),
              silent: false,
            ),
          ]);
        },
      );
    }

    test('throws ArgumentError when manual reminder has no interval', () {
      expect(
        () => calculator.calculate(
          makeTask(dueAt: dueAt, reminderMode: TaskReminderMode.manual),
          now: now,
        ),
        throwsArgumentError,
      );
    });
  });

  group('other cases', () {
    test('none reminder mode produces no reminders', () {
      final reminders = calculator.calculate(
        makeTask(
          dueAt: dueAt,
          priority: TaskPriority.high,
          reminderMode: TaskReminderMode.none,
        ),
        now: now,
      );

      expect(reminders, isEmpty);
    });

    test('missing due date produces no reminders for every mode', () {
      for (final mode in TaskReminderMode.values) {
        final reminders = calculator.calculate(
          makeTask(
            dueAt: null,
            reminderMode: mode,
            manualReminderOffset: mode == TaskReminderMode.manual
                ? TaskReminderInterval.thirtyMinutes
                : null,
          ),
          now: now,
        );
        expect(reminders, isEmpty);
      }
    });

    test('excludes reminders whose scheduled time has passed or equals now', () {
      final soonDue = now.add(const Duration(minutes: 45));
      final highReminders = calculator.calculate(
        makeTask(dueAt: soonDue, priority: TaskPriority.high),
        now: now,
      );
      expect(highReminders.map((r) => r.reminderKey), ['auto_high_30m']);

      final exactDue = now.add(const Duration(minutes: 30));
      final exactReminders = calculator.calculate(
        makeTask(dueAt: exactDue, priority: TaskPriority.medium),
        now: now,
      );
      expect(exactReminders, isEmpty);
    });

    test('works for unsaved tasks without an ID', () {
      final reminders = calculator.calculate(
        makeTask(id: null, dueAt: dueAt, priority: TaskPriority.medium),
        now: now,
      );

      expect(reminders, hasLength(1));
      expect(reminders.single.reminderKey, 'auto_medium_30m');
    });

    test('does not implement task completion lifecycle filtering', () {
      final reminders = calculator.calculate(
        makeTask(
          dueAt: dueAt,
          priority: TaskPriority.high,
          isCompleted: true,
          completedAt: now,
        ),
        now: now,
      );

      expect(reminders, hasLength(2));
    });
  });

  group('stable keys and notification IDs', () {
    test('keys stay stable across due date changes and distinct across rules', () {
      final first = calculator.calculate(
        makeTask(dueAt: dueAt, priority: TaskPriority.high),
        now: now,
      );
      final moved = calculator.calculate(
        makeTask(
          dueAt: dueAt.add(const Duration(days: 3)),
          priority: TaskPriority.high,
        ),
        now: now,
      );
      final medium = calculator.calculate(
        makeTask(dueAt: dueAt, priority: TaskPriority.medium),
        now: now,
      );
      final low = calculator.calculate(
        makeTask(dueAt: dueAt, priority: TaskPriority.low),
        now: now,
      );

      expect(
        first.map((r) => r.reminderKey),
        moved.map((r) => r.reminderKey),
      );
      expect(first.map((r) => r.reminderKey), isNot(contains(medium.single.reminderKey)));
      expect(first.map((r) => r.reminderKey), isNot(contains(low.single.reminderKey)));
      expect(medium.single.reminderKey, isNot(low.single.reminderKey));
    });

    test('notification IDs are deterministic, positive 32-bit, and collision-free', () {
      const allKeys = [
        'auto_high_60m',
        'auto_high_30m',
        'auto_medium_30m',
        'auto_low_60m',
        'manual_15m',
        'manual_30m',
        'manual_60m',
        'manual_180m',
        'manual_1440m',
      ];

      final seenIds = <int>{};
      for (final taskId in [1, 2, 42, 1000, TaskReminderCalculator.maxSupportedTaskId]) {
        for (final key in allKeys) {
          final id = calculator.notificationIdFor(
            taskId: taskId,
            reminderKey: key,
          );
          final repeated = calculator.notificationIdFor(
            taskId: taskId,
            reminderKey: key,
          );
          expect(id, repeated);
          expect(id, greaterThan(0));
          expect(id, lessThanOrEqualTo(TaskReminderCalculator.maxNotificationId));
          expect(seenIds.add(id), isTrue, reason: 'Collision for ($taskId, $key)');
        }
      }
    });

    test('rejects invalid task IDs and unknown reminder keys', () {
      expect(
        () => calculator.notificationIdFor(
          taskId: 0,
          reminderKey: 'auto_medium_30m',
        ),
        throwsArgumentError,
      );
      expect(
        () => calculator.notificationIdFor(
          taskId: -5,
          reminderKey: 'auto_medium_30m',
        ),
        throwsArgumentError,
      );
      expect(
        () => calculator.notificationIdFor(
          taskId: TaskReminderCalculator.maxSupportedTaskId + 1,
          reminderKey: 'auto_medium_30m',
        ),
        throwsArgumentError,
      );
      expect(
        () => calculator.notificationIdFor(taskId: 1, reminderKey: 'unknown'),
        throwsArgumentError,
      );
    });
  });
}
