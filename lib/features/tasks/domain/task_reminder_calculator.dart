import 'package:student_app_project/features/tasks/data/models/task.dart';

/// Pure planned reminder derived from a [Task]'s due date and reminder policy.
class PlannedTaskReminder {
  final String reminderKey;
  final int offsetMinutes;
  final DateTime scheduledAt;
  final bool silent;

  const PlannedTaskReminder({
    required this.reminderKey,
    required this.offsetMinutes,
    required this.scheduledAt,
    required this.silent,
  });

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is PlannedTaskReminder &&
            other.reminderKey == reminderKey &&
            other.offsetMinutes == offsetMinutes &&
            other.scheduledAt.isAtSameMomentAs(scheduledAt) &&
            other.silent == silent);
  }

  @override
  int get hashCode => Object.hash(
    reminderKey,
    offsetMinutes,
    scheduledAt.toUtc().microsecondsSinceEpoch,
    silent,
  );

  @override
  String toString() =>
      'PlannedTaskReminder(reminderKey: $reminderKey, '
      'offsetMinutes: $offsetMinutes, scheduledAt: $scheduledAt, '
      'silent: $silent)';
}

/// Calculates desired reminders, stable reminder keys, and collision-free
/// notification IDs for tasks.
///
/// This class intentionally contains no persistence, OS scheduling, or task
/// completion lifecycle logic.
class TaskReminderCalculator {
  /// Base offset added to task reminder notification IDs so they stay well
  /// clear of low ad-hoc IDs and always remain positive.
  static const int notificationIdBase = 1000000;

  /// Fixed number of notification ID slots reserved per task ID.
  ///
  /// Slots 0..8 are currently assigned; slots 9..15 remain reserved for future
  /// task reminder types without changing existing IDs.
  static const int slotsPerTask = 16;

  /// Largest positive 32-bit signed integer supported by Android/iOS plugins.
  static const int maxNotificationId = 0x7fffffff;

  /// Largest task ID that maps into [maxNotificationId] without overflow.
  static const int maxSupportedTaskId =
      (maxNotificationId - notificationIdBase - (slotsPerTask - 1)) ~/
      slotsPerTask;

  static const Map<String, int> _slotByReminderKey = {
    'auto_high_60m': 0,
    'auto_high_30m': 1,
    'auto_medium_30m': 2,
    'auto_low_60m': 3,
    'manual_15m': 4,
    'manual_30m': 5,
    'manual_60m': 6,
    'manual_180m': 7,
    'manual_1440m': 8,
  };

  const TaskReminderCalculator();

  /// Computes the future reminders that should exist for [task] at [now].
  ///
  /// Reminders whose calculated timestamp is at or before [now] are excluded.
  /// Task completion is intentionally ignored here because lifecycle handling
  /// belongs to Stage 4C.
  List<PlannedTaskReminder> calculate(Task task, {required DateTime now}) {
    final dueAt = task.dueAt;
    if (dueAt == null || task.reminderMode == TaskReminderMode.none) {
      return const [];
    }

    final candidates = switch (task.reminderMode) {
      TaskReminderMode.automatic => _automaticCandidates(dueAt, task.priority),
      TaskReminderMode.manual => _manualCandidates(
        dueAt,
        task.manualReminderOffset,
      ),
      TaskReminderMode.none => const <PlannedTaskReminder>[],
    };

    final futureReminders =
        candidates.where((reminder) => reminder.scheduledAt.isAfter(now)).toList()
          ..sort((a, b) {
            final timeComparison = a.scheduledAt.compareTo(b.scheduledAt);
            if (timeComparison != 0) return timeComparison;
            return b.offsetMinutes.compareTo(a.offsetMinutes);
          });

    return List.unmodifiable(futureReminders);
  }

  /// Stable key for an automatic reminder rule.
  ///
  /// Encoding priority ensures that changing priority (for example from high
  /// 30m audible to medium 30m silent) produces a distinct key so the obsolete
  /// notification is cancelled and replaced rather than kept with stale sound
  /// settings.
  static String reminderKeyForAutomatic({
    required TaskPriority priority,
    required int offsetMinutes,
  }) => 'auto_${priority.name}_${offsetMinutes}m';

  /// Stable key for a manual reminder interval.
  static String reminderKeyForManual(TaskReminderInterval interval) =>
      'manual_${interval.minutes}m';

  /// Deterministically maps `(taskId, reminderKey)` to a unique positive 32-bit
  /// notification ID.
  int notificationIdFor({required int taskId, required String reminderKey}) {
    if (taskId < 1 || taskId > maxSupportedTaskId) {
      throw ArgumentError.value(
        taskId,
        'taskId',
        'Task ID must be between 1 and $maxSupportedTaskId.',
      );
    }

    final slot = _slotByReminderKey[reminderKey];
    if (slot == null) {
      throw ArgumentError.value(
        reminderKey,
        'reminderKey',
        'Unsupported task reminder key.',
      );
    }

    return notificationIdBase + (taskId * slotsPerTask) + slot;
  }

  List<PlannedTaskReminder> _automaticCandidates(
    DateTime dueAt,
    TaskPriority priority,
  ) {
    return switch (priority) {
      TaskPriority.high => [
        _plannedAutomatic(dueAt, priority, offsetMinutes: 60, silent: false),
        _plannedAutomatic(dueAt, priority, offsetMinutes: 30, silent: false),
      ],
      TaskPriority.medium => [
        _plannedAutomatic(dueAt, priority, offsetMinutes: 30, silent: true),
      ],
      TaskPriority.low => [
        _plannedAutomatic(dueAt, priority, offsetMinutes: 60, silent: true),
      ],
    };
  }

  List<PlannedTaskReminder> _manualCandidates(
    DateTime dueAt,
    TaskReminderInterval? interval,
  ) {
    if (interval == null) {
      throw ArgumentError.value(
        interval,
        'manualReminderOffset',
        'Manual reminders require a supported reminder interval.',
      );
    }

    // The current Task model has no per-task audible/silent flag for manual
    // reminders, so manual reminders default to audible (silent: false).
    return [
      PlannedTaskReminder(
        reminderKey: reminderKeyForManual(interval),
        offsetMinutes: interval.minutes,
        scheduledAt: dueAt.subtract(Duration(minutes: interval.minutes)),
        silent: false,
      ),
    ];
  }

  PlannedTaskReminder _plannedAutomatic(
    DateTime dueAt,
    TaskPriority priority, {
    required int offsetMinutes,
    required bool silent,
  }) {
    return PlannedTaskReminder(
      reminderKey: reminderKeyForAutomatic(
        priority: priority,
        offsetMinutes: offsetMinutes,
      ),
      offsetMinutes: offsetMinutes,
      scheduledAt: dueAt.subtract(Duration(minutes: offsetMinutes)),
      silent: silent,
    );
  }
}
