import 'package:flutter/material.dart';
import 'package:student_app_project/core/theme/app_tokens.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';

/// Formats a task [DateTime] into a concise human-readable local date & time.
String formatTaskDateTime(BuildContext context, DateTime dateTime) {
  final localizations = MaterialLocalizations.of(context);
  final date = localizations.formatShortDate(dateTime);
  final time = localizations.formatTimeOfDay(TimeOfDay.fromDateTime(dateTime));
  return '$date, $time';
}

/// Returns a display label for [priority].
String taskPriorityLabel(TaskPriority priority) => switch (priority) {
  TaskPriority.low => 'Low',
  TaskPriority.medium => 'Medium',
  TaskPriority.high => 'High',
};

/// Returns foreground and background colors for [priority] chips/badges.
({Color foreground, Color background}) taskPriorityColors(
  BuildContext context,
  TaskPriority priority,
) {
  final scheme = Theme.of(context).colorScheme;
  return switch (priority) {
    TaskPriority.high => (
      foreground: scheme.onErrorContainer,
      background: scheme.errorContainer,
    ),
    TaskPriority.medium => (
      foreground: AppColors.warning,
      background: AppColors.warning.withValues(alpha: 0.14),
    ),
    TaskPriority.low => (
      foreground: scheme.onSecondaryContainer,
      background: scheme.secondaryContainer,
    ),
  };
}

/// Returns a display label for [interval].
String taskReminderIntervalLabel(TaskReminderInterval interval) =>
    switch (interval) {
      TaskReminderInterval.fifteenMinutes => '15 min before',
      TaskReminderInterval.thirtyMinutes => '30 min before',
      TaskReminderInterval.oneHour => '1 hour before',
      TaskReminderInterval.threeHours => '3 hours before',
      TaskReminderInterval.oneDay => '1 day before',
    };

/// Returns a concise summary of a task's reminder configuration.
String taskReminderSummary(Task task) {
  return switch (task.reminderMode) {
    TaskReminderMode.none => 'No reminder',
    TaskReminderMode.automatic => switch (task.priority) {
      TaskPriority.high => 'Automatic (1h & 30m before)',
      TaskPriority.medium => 'Automatic (30m before, silent)',
      TaskPriority.low => 'Automatic (1h before, silent)',
    },
    TaskReminderMode.manual =>
      task.manualReminderOffset == null
          ? 'Manual'
          : 'Manual (${taskReminderIntervalLabel(task.manualReminderOffset!)})',
  };
}
