import 'package:student_app_project/core/notifications/notification_service.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/domain/task_reminder_scheduler.dart';
import 'package:student_app_project/features/tasks/domain/task_repository.dart';

/// Summary of a startup or resume notification reconciliation run.
class TaskReminderStartupResult {
  final bool initialized;
  final bool timezoneChanged;
  final int drainedCancellationCount;
  final int reconciledTaskCount;
  final List<TaskReminderFailure> failures;
  final Object? initializationError;

  const TaskReminderStartupResult({
    required this.initialized,
    this.timezoneChanged = false,
    this.drainedCancellationCount = 0,
    this.reconciledTaskCount = 0,
    this.failures = const [],
    this.initializationError,
  });

  bool get hasFailures =>
      !initialized || initializationError != null || failures.isNotEmpty;
}

/// Coordinates startup initialization and app-resume reconciliation of
/// [NotificationService] (including timezone refresh without requesting
/// permissions), draining failed delete cancellations, and reconciling
/// persisted task reminders against OS pending notifications.
class TaskReminderStartupCoordinator {
  final TaskRepository repository;
  final NotificationService notificationService;
  final TaskReminderScheduler scheduler;

  Future<TaskReminderStartupResult>? _inFlight;

  TaskReminderStartupCoordinator({
    required this.repository,
    required this.notificationService,
    required this.scheduler,
  });

  /// Initializes notifications and timezones, drains queued cancellations,
  /// checks pending OS notifications, and reconciles all persisted tasks.
  ///
  /// Intentionally never invokes [NotificationService.requestPermissions].
  /// Overlapping calls share the same in-flight run to prevent duplicate
  /// scheduling or insert races.
  Future<TaskReminderStartupResult> initializeAndReconcile() =>
      _runSerialized(isResume: false);

  /// Refreshes the local timezone (if already initialized), drains queued
  /// cancellations, checks pending OS notifications, and reconciles all
  /// persisted tasks when the app returns to the foreground.
  ///
  /// If notifications are not yet initialized, initialization is attempted
  /// first so a previously failed startup can recover on resume.
  Future<TaskReminderStartupResult> reconcileOnResume() =>
      _runSerialized(isResume: true);

  Future<TaskReminderStartupResult> _runSerialized({required bool isResume}) {
    final active = _inFlight;
    if (active != null) return active;

    final run = _executeAndClear(isResume: isResume);
    _inFlight = run;
    return run;
  }

  Future<TaskReminderStartupResult> _executeAndClear({
    required bool isResume,
  }) async {
    try {
      return await _execute(isResume: isResume);
    } finally {
      _inFlight = null;
    }
  }

  Future<TaskReminderStartupResult> _execute({required bool isResume}) async {
    var timezoneChanged = false;
    final failures = <TaskReminderFailure>[];

    if (isResume && notificationService.isInitialized) {
      try {
        timezoneChanged = await notificationService.refreshLocalTimezone();
      } catch (error, stackTrace) {
        failures.add(
          TaskReminderFailure(
            reminderKey: 'timezone_refresh',
            error: error,
            stackTrace: stackTrace,
          ),
        );
      }
    } else {
      final bool initialized;
      try {
        initialized = await notificationService.initialize();
      } catch (error) {
        return TaskReminderStartupResult(
          initialized: false,
          initializationError: error,
        );
      }

      if (!initialized) {
        return const TaskReminderStartupResult(initialized: false);
      }
    }

    var drainedCancellationCount = 0;
    try {
      final drainResult =
          await scheduler.drainPendingNotificationCancellations();
      drainedCancellationCount = drainResult.cancelledKeys.length;
      failures.addAll(drainResult.failures);
    } catch (error, stackTrace) {
      failures.add(
        TaskReminderFailure(
          reminderKey: 'drain_pending_cancellations',
          error: error,
          stackTrace: stackTrace,
        ),
      );
    }

    Set<int>? pendingOsNotificationIds;
    try {
      pendingOsNotificationIds =
          await notificationService.getPendingNotificationIds();
    } catch (error, stackTrace) {
      failures.add(
        TaskReminderFailure(
          reminderKey: 'pending_os_notifications',
          error: error,
          stackTrace: stackTrace,
        ),
      );
    }

    final List<Task> tasks;
    try {
      tasks = await repository.getTasks();
    } catch (error, stackTrace) {
      failures.add(
        TaskReminderFailure(
          reminderKey: 'load_tasks',
          error: error,
          stackTrace: stackTrace,
        ),
      );
      return TaskReminderStartupResult(
        initialized: true,
        timezoneChanged: timezoneChanged,
        drainedCancellationCount: drainedCancellationCount,
        failures: List.unmodifiable(failures),
      );
    }

    var reconciledTaskCount = 0;
    for (final task in tasks) {
      final taskId = task.id;
      if (taskId == null) continue;

      try {
        final result = task.isCompleted
            ? await scheduler.cancelTaskReminders(taskId)
            : await scheduler.reconcileTaskReminders(
                task,
                pendingOsNotificationIds: pendingOsNotificationIds,
                forceReschedule: timezoneChanged,
              );
        failures.addAll(result.failures);
      } catch (error, stackTrace) {
        failures.add(
          TaskReminderFailure(
            reminderKey: 'task_$taskId',
            error: error,
            stackTrace: stackTrace,
          ),
        );
      }
      reconciledTaskCount++;
    }

    return TaskReminderStartupResult(
      initialized: true,
      timezoneChanged: timezoneChanged,
      drainedCancellationCount: drainedCancellationCount,
      reconciledTaskCount: reconciledTaskCount,
      failures: List.unmodifiable(failures),
    );
  }
}
