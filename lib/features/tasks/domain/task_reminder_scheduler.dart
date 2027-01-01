import 'package:student_app_project/core/notifications/notification_service.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/data/models/task_reminder_occurrence.dart';
import 'package:student_app_project/features/tasks/domain/task_reminder_calculator.dart';
import 'package:student_app_project/features/tasks/domain/task_repository.dart';

/// Describes a failure encountered while reconciling a single reminder
/// occurrence.
class TaskReminderFailure {
  final String reminderKey;
  final int? notificationId;
  final Object error;
  final StackTrace stackTrace;

  const TaskReminderFailure({
    required this.reminderKey,
    this.notificationId,
    required this.error,
    required this.stackTrace,
  });

  @override
  String toString() =>
      'TaskReminderFailure(reminderKey: $reminderKey, '
      'notificationId: $notificationId, error: $error)';
}

/// Summary returned by [TaskReminderScheduler] operations.
class TaskReminderReconciliationResult {
  final List<String> scheduledKeys;
  final List<String> unchangedKeys;
  final List<String> cancelledKeys;
  final List<String> expiredKeys;
  final List<TaskReminderFailure> failures;

  const TaskReminderReconciliationResult({
    this.scheduledKeys = const [],
    this.unchangedKeys = const [],
    this.cancelledKeys = const [],
    this.expiredKeys = const [],
    this.failures = const [],
  });

  bool get hasFailures => failures.isNotEmpty;
}

/// Reconciles persisted [TaskReminderOccurrence] rows and OS-scheduled local
/// notifications for a task.
///
/// Uses [TaskRepository] for all persistence and [NotificationService] as the
/// sole owner of OS notification scheduling and cancellation.
class TaskReminderScheduler {
  final TaskRepository repository;
  final NotificationService notificationService;
  final TaskReminderCalculator calculator;
  final DateTime Function() _clock;

  const TaskReminderScheduler({
    required this.repository,
    required this.notificationService,
    this.calculator = const TaskReminderCalculator(),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Reconciles desired reminders for [task] against persisted occurrences and
  /// OS notifications.
  ///
  /// When [pendingOsNotificationIds] is provided, occurrences marked
  /// `scheduled` whose notification ID is absent from the OS pending queue are
  /// rescheduled without creating duplicates.
  ///
  /// When [forceReschedule] is `true` (for example after a device timezone
  /// change), active future `scheduled` occurrences are cancelled and
  /// rescheduled against the updated local timezone. Terminal occurrences
  /// (`fired`, `expired`, `cancelled`) with unchanged schedules are preserved.
  ///
  /// Running this repeatedly with unchanged inputs is idempotent. Partial
  /// failures are isolated per occurrence and returned in
  /// [TaskReminderReconciliationResult.failures] without corrupting persisted
  /// statuses.
  Future<TaskReminderReconciliationResult> reconcileTaskReminders(
    Task task, {
    Set<int>? pendingOsNotificationIds,
    bool forceReschedule = false,
  }) async {
    final taskId = task.id;
    if (taskId == null) {
      throw ArgumentError('Cannot reconcile reminders for a task without ID.');
    }

    final now = _clock();
    final desiredReminders = calculator.calculate(task, now: now);
    final desiredByKey = {
      for (final reminder in desiredReminders) reminder.reminderKey: reminder,
    };

    final existingOccurrences = await repository.getReminderOccurrencesForTask(
      taskId,
    );
    final existingByKey = {
      for (final occurrence in existingOccurrences)
        occurrence.reminderKey: occurrence,
    };

    final scheduledKeys = <String>[];
    final unchangedKeys = <String>[];
    final cancelledKeys = <String>[];
    final expiredKeys = <String>[];
    final failures = <TaskReminderFailure>[];

    // 1. Cancel or expire obsolete active occurrences before creating or
    //    rescheduling replacements.
    for (final existing in existingOccurrences) {
      if (desiredByKey.containsKey(existing.reminderKey)) continue;
      if (!_isActive(existing.status)) continue;

      await _cancelOrExpireOccurrence(
        existing,
        now: now,
        cancelledKeys: cancelledKeys,
        expiredKeys: expiredKeys,
        failures: failures,
      );
    }

    // 2. Reconcile desired reminders that already have persisted occurrences.
    final toCreate = <_PendingCreation>[];
    for (final desired in desiredReminders) {
      final notificationId = calculator.notificationIdFor(
        taskId: taskId,
        reminderKey: desired.reminderKey,
      );
      final existing = existingByKey[desired.reminderKey];

      if (existing == null) {
        toCreate.add(
          _PendingCreation(
            planned: desired,
            occurrence: TaskReminderOccurrence(
              taskId: taskId,
              reminderKey: desired.reminderKey,
              scheduledAt: desired.scheduledAt,
              notificationId: notificationId,
              status: TaskReminderStatus.pending,
            ),
          ),
        );
        continue;
      }

      await _reconcileExistingOccurrence(
        task: task,
        existing: existing,
        desired: desired,
        notificationId: notificationId,
        pendingOsNotificationIds: pendingOsNotificationIds,
        forceReschedule: forceReschedule,
        scheduledKeys: scheduledKeys,
        unchangedKeys: unchangedKeys,
        failures: failures,
      );
    }

    // 3. Batch-insert new desired occurrences as pending, then schedule each
    //    with the OS and promote to scheduled only after OS success.
    if (toCreate.isNotEmpty) {
      final createdOccurrences = await _createOccurrencesSafely(
        toCreate,
        failures: failures,
      );
      for (var i = 0; i < createdOccurrences.length; i++) {
        final created = createdOccurrences[i];
        final planned = toCreate[i].planned;
        await _scheduleAndMarkScheduled(
          task: task,
          occurrenceId: created.id!,
          desired: planned,
          notificationId: created.notificationId,
          scheduledKeys: scheduledKeys,
          failures: failures,
        );
      }
    }

    return TaskReminderReconciliationResult(
      scheduledKeys: List.unmodifiable(scheduledKeys),
      unchangedKeys: List.unmodifiable(unchangedKeys),
      cancelledKeys: List.unmodifiable(cancelledKeys),
      expiredKeys: List.unmodifiable(expiredKeys),
      failures: List.unmodifiable(failures),
    );
  }

  /// Cancels or expires all `pending` and `scheduled` occurrences for [taskId].
  Future<TaskReminderReconciliationResult> cancelTaskReminders(
    int taskId,
  ) async {
    final now = _clock();
    final existingOccurrences = await repository.getReminderOccurrencesForTask(
      taskId,
    );

    final cancelledKeys = <String>[];
    final expiredKeys = <String>[];
    final failures = <TaskReminderFailure>[];

    for (final existing in existingOccurrences) {
      if (!_isActive(existing.status)) continue;

      await _cancelOrExpireOccurrence(
        existing,
        now: now,
        cancelledKeys: cancelledKeys,
        expiredKeys: expiredKeys,
        failures: failures,
      );
    }

    return TaskReminderReconciliationResult(
      cancelledKeys: List.unmodifiable(cancelledKeys),
      expiredKeys: List.unmodifiable(expiredKeys),
      failures: List.unmodifiable(failures),
    );
  }

  /// Attempts to cancel each OS notification in [notificationIds] without
  /// modifying persisted occurrence statuses.
  ///
  /// Returns the notification IDs whose OS cancellation failed so callers (such
  /// as task deletion) can durably queue them for later retry.
  Future<List<int>> cancelNotificationIds(List<int> notificationIds) async {
    final failedIds = <int>[];
    for (final notificationId in notificationIds) {
      try {
        await notificationService.cancelNotification(notificationId);
      } catch (_) {
        failedIds.add(notificationId);
      }
    }
    return List.unmodifiable(failedIds);
  }

  /// Retries OS cancellation for notification IDs persisted in the durable
  /// `pending_notification_cancellations` outbox and removes each ID only after
  /// OS cancellation succeeds.
  Future<TaskReminderReconciliationResult>
  drainPendingNotificationCancellations() async {
    final pendingIds = await repository.getPendingNotificationCancellations();
    final cancelledKeys = <String>[];
    final failures = <TaskReminderFailure>[];

    for (final notificationId in pendingIds) {
      final key = 'pending_cancel_$notificationId';
      try {
        await notificationService.cancelNotification(notificationId);
        await repository.removePendingNotificationCancellation(notificationId);
        cancelledKeys.add(key);
      } catch (error, stackTrace) {
        failures.add(
          TaskReminderFailure(
            reminderKey: key,
            notificationId: notificationId,
            error: error,
            stackTrace: stackTrace,
          ),
        );
      }
    }

    return TaskReminderReconciliationResult(
      cancelledKeys: List.unmodifiable(cancelledKeys),
      failures: List.unmodifiable(failures),
    );
  }

  Future<void> _cancelOrExpireOccurrence(
    TaskReminderOccurrence occurrence, {
    required DateTime now,
    required List<String> cancelledKeys,
    required List<String> expiredKeys,
    required List<TaskReminderFailure> failures,
  }) async {
    final occurrenceId = occurrence.id;
    if (occurrenceId == null) {
      failures.add(
        TaskReminderFailure(
          reminderKey: occurrence.reminderKey,
          notificationId: occurrence.notificationId,
          error: StateError(
            'Cannot update reminder occurrence without a persisted ID.',
          ),
          stackTrace: StackTrace.current,
        ),
      );
      return;
    }

    final targetStatus = occurrence.scheduledAt.isAfter(now)
        ? TaskReminderStatus.cancelled
        : TaskReminderStatus.expired;

    try {
      // Cancel the OS notification before persisting the terminal status so
      // an obsolete or expired reminder cannot deliver late.
      await notificationService.cancelNotification(occurrence.notificationId);
      await repository.updateReminderOccurrenceStatus(
        occurrenceId,
        targetStatus,
      );
      if (targetStatus == TaskReminderStatus.cancelled) {
        cancelledKeys.add(occurrence.reminderKey);
      } else {
        expiredKeys.add(occurrence.reminderKey);
      }
    } catch (error, stackTrace) {
      failures.add(
        TaskReminderFailure(
          reminderKey: occurrence.reminderKey,
          notificationId: occurrence.notificationId,
          error: error,
          stackTrace: stackTrace,
        ),
      );
    }
  }

  Future<void> _reconcileExistingOccurrence({
    required Task task,
    required TaskReminderOccurrence existing,
    required PlannedTaskReminder desired,
    required int notificationId,
    required Set<int>? pendingOsNotificationIds,
    required bool forceReschedule,
    required List<String> scheduledKeys,
    required List<String> unchangedKeys,
    required List<TaskReminderFailure> failures,
  }) async {
    final occurrenceId = existing.id;
    if (occurrenceId == null) {
      failures.add(
        TaskReminderFailure(
          reminderKey: existing.reminderKey,
          notificationId: notificationId,
          error: StateError(
            'Cannot reconcile reminder occurrence without a persisted ID.',
          ),
          stackTrace: StackTrace.current,
        ),
      );
      return;
    }

    final scheduleChanged =
        !existing.scheduledAt.isAtSameMomentAs(desired.scheduledAt) ||
        existing.notificationId != notificationId;
    final missingFromOs =
        existing.status == TaskReminderStatus.scheduled &&
        pendingOsNotificationIds != null &&
        !pendingOsNotificationIds.contains(existing.notificationId);
    final rescheduleForTimezone =
        existing.status == TaskReminderStatus.scheduled && forceReschedule;

    if (existing.status == TaskReminderStatus.fired && !scheduleChanged) {
      unchangedKeys.add(existing.reminderKey);
      return;
    }

    if (existing.status == TaskReminderStatus.scheduled &&
        !scheduleChanged &&
        !missingFromOs &&
        !rescheduleForTimezone) {
      unchangedKeys.add(existing.reminderKey);
      return;
    }

    try {
      // Cancel the previous OS notification before mutating the persisted
      // record when replacing an already-scheduled reminder, changing its
      // notification ID, or rescheduling for a timezone change.
      final shouldCancelExisting =
          rescheduleForTimezone ||
          (scheduleChanged &&
              (existing.status == TaskReminderStatus.scheduled ||
                  existing.notificationId != notificationId));
      if (shouldCancelExisting) {
        await notificationService.cancelNotification(existing.notificationId);
      }

      // Transition to pending BEFORE updating schedule because status and
      // schedule updates are separate repository operations. If the schedule
      // update fails, the row honestly remains pending rather than scheduled
      // with stale data.
      if (existing.status != TaskReminderStatus.pending) {
        await repository.updateReminderOccurrenceStatus(
          occurrenceId,
          TaskReminderStatus.pending,
        );
      }

      if (scheduleChanged) {
        await repository.updateReminderOccurrenceSchedule(
          occurrenceId,
          scheduledAt: desired.scheduledAt,
          notificationId: notificationId,
        );
      }
    } catch (error, stackTrace) {
      failures.add(
        TaskReminderFailure(
          reminderKey: desired.reminderKey,
          notificationId: notificationId,
          error: error,
          stackTrace: stackTrace,
        ),
      );
      return;
    }

    await _scheduleAndMarkScheduled(
      task: task,
      occurrenceId: occurrenceId,
      desired: desired,
      notificationId: notificationId,
      scheduledKeys: scheduledKeys,
      failures: failures,
    );
  }

  Future<List<TaskReminderOccurrence>> _createOccurrencesSafely(
    List<_PendingCreation> toCreate, {
    required List<TaskReminderFailure> failures,
  }) async {
    try {
      final created = await repository.createReminderOccurrences(
        toCreate.map((item) => item.occurrence).toList(),
      );
      if (created.length != toCreate.length) {
        throw StateError(
          'Expected ${toCreate.length} created reminder occurrences, '
          'but repository returned ${created.length}.',
        );
      }
      for (final occurrence in created) {
        if (occurrence.id == null) {
          throw StateError(
            'Created reminder occurrence is missing a persisted ID.',
          );
        }
      }
      return created;
    } catch (error, stackTrace) {
      for (final item in toCreate) {
        failures.add(
          TaskReminderFailure(
            reminderKey: item.planned.reminderKey,
            notificationId: item.occurrence.notificationId,
            error: error,
            stackTrace: stackTrace,
          ),
        );
      }
      return const [];
    }
  }

  Future<void> _scheduleAndMarkScheduled({
    required Task task,
    required int occurrenceId,
    required PlannedTaskReminder desired,
    required int notificationId,
    required List<String> scheduledKeys,
    required List<TaskReminderFailure> failures,
  }) async {
    try {
      await notificationService.scheduleNotification(
        id: notificationId,
        title: task.title,
        body: _formatBody(desired.offsetMinutes),
        scheduledAt: desired.scheduledAt,
        silent: desired.silent,
        payload: 'task:${task.id}:${desired.reminderKey}',
      );
      await repository.updateReminderOccurrenceStatus(
        occurrenceId,
        TaskReminderStatus.scheduled,
      );
      scheduledKeys.add(desired.reminderKey);
    } catch (error, stackTrace) {
      // Leave the occurrence in pending status so a subsequent retry safely
      // schedules it and promotes it to scheduled.
      failures.add(
        TaskReminderFailure(
          reminderKey: desired.reminderKey,
          notificationId: notificationId,
          error: error,
          stackTrace: stackTrace,
        ),
      );
    }
  }

  static bool _isActive(TaskReminderStatus status) =>
      status == TaskReminderStatus.pending ||
      status == TaskReminderStatus.scheduled;

  static String _formatBody(int offsetMinutes) {
    return switch (offsetMinutes) {
      60 => 'Due in 1 hour',
      180 => 'Due in 3 hours',
      1440 => 'Due in 1 day',
      _ => 'Due in $offsetMinutes minutes',
    };
  }
}

class _PendingCreation {
  final PlannedTaskReminder planned;
  final TaskReminderOccurrence occurrence;

  const _PendingCreation({required this.planned, required this.occurrence});
}
