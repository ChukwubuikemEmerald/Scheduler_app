import 'package:flutter_test/flutter_test.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/domain/task_validator.dart';

void main() {
  const validator = TaskValidator();
  const existingCourseIds = {7, 8};

  test('accepts trimmed title boundaries and rejects invalid lengths', () {
    expect(
      validator.validate(
        _task(title: ' x ', reminderMode: TaskReminderMode.none),
        existingCourseIds: existingCourseIds,
      ),
      isEmpty,
    );
    expect(
      validator.validate(
        _task(title: ' ${'a' * 150} ', reminderMode: TaskReminderMode.none),
        existingCourseIds: existingCourseIds,
      ),
      isEmpty,
    );
    expect(
      validator
          .validate(
            _task(title: '   ', reminderMode: TaskReminderMode.none),
            existingCourseIds: existingCourseIds,
          )
          .join(' '),
      contains('Title is required'),
    );
    expect(
      validator
          .validate(
            _task(title: 'a' * 151, reminderMode: TaskReminderMode.none),
            existingCourseIds: existingCourseIds,
          )
          .join(' '),
      contains('150 characters'),
    );
  });

  test('allows optional descriptions up to 5000 characters', () {
    expect(
      validator.validate(
        _task(title: 'Valid', reminderMode: TaskReminderMode.none),
        existingCourseIds: existingCourseIds,
      ),
      isEmpty,
    );
    expect(
      validator.validate(
        _task(
          title: 'Valid',
          description: 'd' * 5000,
          reminderMode: TaskReminderMode.none,
        ),
        existingCourseIds: existingCourseIds,
      ),
      isEmpty,
    );
    expect(
      validator
          .validate(
            _task(
              title: 'Valid',
              description: 'd' * 5001,
              reminderMode: TaskReminderMode.none,
            ),
            existingCourseIds: existingCourseIds,
          )
          .join(' '),
      contains('5000 characters'),
    );
  });

  test('accepts every declared priority', () {
    for (final priority in TaskPriority.values) {
      expect(
        validator.validate(
          _task(
            title: 'Valid',
            priority: priority,
            reminderMode: TaskReminderMode.none,
          ),
          existingCourseIds: existingCourseIds,
        ),
        isEmpty,
      );
    }
  });

  test('validates course references and allows tasks without a course', () {
    expect(
      validator.validate(
        _task(title: 'Valid', courseId: 7, reminderMode: TaskReminderMode.none),
        existingCourseIds: existingCourseIds,
      ),
      isEmpty,
    );
    expect(
      validator
          .validate(
            _task(
              title: 'Invalid course',
              courseId: 99,
              reminderMode: TaskReminderMode.none,
            ),
            existingCourseIds: existingCourseIds,
          )
          .join(' '),
      contains('course does not exist'),
    );
    expect(
      validator.validate(
        _task(title: 'No course', reminderMode: TaskReminderMode.none),
        existingCourseIds: existingCourseIds,
      ),
      isEmpty,
    );
  });

  test('allows past due dates and permits duplicate task titles', () {
    final pastDue = DateTime.utc(2000, 1, 1);
    final first = _task(
      title: 'Repeated title',
      dueAt: pastDue,
      reminderMode: TaskReminderMode.none,
    );
    final duplicate = _task(
      title: 'Repeated title',
      dueAt: pastDue,
      reminderMode: TaskReminderMode.none,
    );

    expect(
      validator.validate(first, existingCourseIds: existingCourseIds),
      isEmpty,
    );
    expect(
      validator.validate(duplicate, existingCourseIds: existingCourseIds),
      isEmpty,
    );
  });

  test('validates reminder modes, intervals, and due date requirements', () {
    for (final interval in TaskReminderInterval.values) {
      expect(
        validator.validate(
          _task(
            title: 'Manual reminder',
            dueAt: DateTime.utc(2027, 1, 1),
            reminderMode: TaskReminderMode.manual,
            manualReminderOffset: interval,
          ),
          existingCourseIds: existingCourseIds,
        ),
        isEmpty,
      );
    }

    expect(
      validator
          .validate(
            _task(
              title: 'Missing interval',
              dueAt: DateTime.utc(2027, 1, 1),
              reminderMode: TaskReminderMode.manual,
            ),
            existingCourseIds: existingCourseIds,
          )
          .join(' '),
      contains('require a supported reminder interval'),
    );
    expect(
      validator
          .validate(
            _task(title: 'Automatic without due date'),
            existingCourseIds: existingCourseIds,
          )
          .join(' '),
      contains('without a due date'),
    );
    expect(
      validator
          .validate(
            _task(
              title: 'Manual without due date',
              reminderMode: TaskReminderMode.manual,
              manualReminderOffset: TaskReminderInterval.oneHour,
            ),
            existingCourseIds: existingCourseIds,
          )
          .join(' '),
      contains('without a due date'),
    );
    expect(
      validator.validate(
        _task(
          title: 'No due date, no reminder',
          reminderMode: TaskReminderMode.none,
        ),
        existingCourseIds: existingCourseIds,
      ),
      isEmpty,
    );
    expect(
      validator
          .validate(
            _task(
              title: 'Offset with automatic mode',
              dueAt: DateTime.utc(2027, 1, 1),
              manualReminderOffset: TaskReminderInterval.oneHour,
            ),
            existingCourseIds: existingCourseIds,
          )
          .join(' '),
      contains('only valid for manual reminders'),
    );
  });

  test('requires completion state and timestamp to agree', () {
    expect(
      validator.validate(
        _task(
          title: 'Completed',
          isCompleted: true,
          completedAt: DateTime.utc(2026, 12, 1),
          reminderMode: TaskReminderMode.none,
        ),
        existingCourseIds: existingCourseIds,
      ),
      isEmpty,
    );
    expect(
      validator.validate(
        _task(title: 'Incomplete', reminderMode: TaskReminderMode.none),
        existingCourseIds: existingCourseIds,
      ),
      isEmpty,
    );
    expect(
      validator
          .validate(
            _task(
              title: 'Missing completion time',
              isCompleted: true,
              reminderMode: TaskReminderMode.none,
            ),
            existingCourseIds: existingCourseIds,
          )
          .join(' '),
      contains('must be consistent'),
    );
    expect(
      validator
          .validate(
            _task(
              title: 'Unexpected completion time',
              completedAt: DateTime.utc(2026, 12, 1),
              reminderMode: TaskReminderMode.none,
            ),
            existingCourseIds: existingCourseIds,
          )
          .join(' '),
      contains('must be consistent'),
    );
  });
}

Task _task({
  required String title,
  String? description,
  DateTime? dueAt,
  TaskPriority priority = TaskPriority.medium,
  bool isCompleted = false,
  DateTime? completedAt,
  int? courseId,
  TaskReminderMode reminderMode = TaskReminderMode.automatic,
  TaskReminderInterval? manualReminderOffset,
}) {
  return Task(
    title: title,
    description: description,
    dueAt: dueAt,
    priority: priority,
    isCompleted: isCompleted,
    completedAt: completedAt,
    courseId: courseId,
    reminderMode: reminderMode,
    manualReminderOffset: manualReminderOffset,
    createdAt: DateTime.utc(2026, 12, 1),
    updatedAt: DateTime.utc(2026, 12, 1),
  );
}
