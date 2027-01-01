import 'package:student_app_project/features/tasks/data/models/task.dart';

class TaskValidator {
  const TaskValidator();

  List<String> validate(Task task, {required Set<int> existingCourseIds}) {
    final errors = <String>[];
    final titleLength = task.title.trim().runes.length;

    if (titleLength == 0) {
      errors.add('Title is required.');
    } else if (titleLength > 150) {
      errors.add('Title must be 150 characters or fewer.');
    }

    if (task.description != null && task.description!.runes.length > 5000) {
      errors.add('Description must be 5000 characters or fewer.');
    }

    if (!TaskPriority.values.contains(task.priority)) {
      errors.add('Priority must be low, medium, or high.');
    }

    final courseId = task.courseId;
    if (courseId != null && !existingCourseIds.contains(courseId)) {
      errors.add('The selected course does not exist.');
    }

    if (!TaskReminderMode.values.contains(task.reminderMode)) {
      errors.add('Reminder mode is invalid.');
    }

    if (task.dueAt == null && task.reminderMode != TaskReminderMode.none) {
      errors.add('A task without a due date cannot have a reminder.');
    }

    if (task.reminderMode == TaskReminderMode.manual) {
      if (!TaskReminderInterval.values.contains(task.manualReminderOffset)) {
        errors.add('Manual reminders require a supported reminder interval.');
      }
    } else if (task.manualReminderOffset != null) {
      errors.add('A reminder interval is only valid for manual reminders.');
    }

    if (task.isCompleted != (task.completedAt != null)) {
      errors.add(
        'Completion state and completion timestamp must be consistent.',
      );
    }

    return errors;
  }
}

class TaskValidationException implements Exception {
  final List<String> errors;

  const TaskValidationException(this.errors);

  @override
  String toString() => errors.join('\n');
}
