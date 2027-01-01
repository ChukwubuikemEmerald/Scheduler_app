import 'package:flutter_test/flutter_test.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/domain/task_query.dart';

void main() {
  final now = DateTime.utc(2026, 12, 26, 12);
  late TaskQuery query;

  setUp(() => query = TaskQuery(clock: () => now));

  test('search matches title and description case-insensitively', () {
    final titleMatch = _task(1, 'Read CHAPTER', description: 'Textbook');
    final descriptionMatch = _task(2, 'Review', description: 'Chapter notes');
    final noMatch = _task(3, 'Practice', description: 'Exercises');

    expect(
      query.apply([titleMatch, descriptionMatch, noMatch], searchQuery: 'chap'),
      [descriptionMatch, titleMatch],
    );
  });

  test('all, pending, and completed categories select the right tasks', () {
    final pending = _task(1, 'Pending');
    final completed = _task(
      2,
      'Completed',
      isCompleted: true,
      completedAt: now,
    );

    expect(query.apply([completed, pending]), [pending, completed]);
    expect(query.apply([completed, pending], category: TaskCategory.pending), [
      pending,
    ]);
    expect(
      query.apply([pending, completed], category: TaskCategory.completed),
      [completed],
    );
  });

  test('priority and course filters match any selected value', () {
    final lowCourseOne = _task(1, 'A', priority: TaskPriority.low, courseId: 1);
    final highCourseTwo = _task(
      2,
      'B',
      priority: TaskPriority.high,
      courseId: 2,
    );
    final mediumCourseOne = _task(
      3,
      'C',
      priority: TaskPriority.medium,
      courseId: 1,
    );

    expect(
      query.apply(
        [lowCourseOne, highCourseTwo, mediumCourseOne],
        filters: const TaskFilters(
          priorities: {TaskPriority.low, TaskPriority.high},
          courseIds: {1, 2},
        ),
      ),
      [highCourseTwo, lowCourseOne],
    );
  });

  test('overdue, due-date range, and no-due-date filters work', () {
    final overdue = _task(
      1,
      'Overdue',
      dueAt: now.subtract(const Duration(hours: 1)),
    );
    final atStart = _task(2, 'At start', dueAt: now);
    final future = _task(3, 'Future', dueAt: now.add(const Duration(days: 1)));
    final undated = _task(4, 'Undated');
    final completedOverdue = _task(
      5,
      'Completed overdue',
      dueAt: now.subtract(const Duration(days: 2)),
      isCompleted: true,
      completedAt: now,
    );

    expect(query.isOverdue(overdue), isTrue);
    expect(query.isOverdue(atStart), isFalse);
    expect(query.isOverdue(completedOverdue), isFalse);
    expect(
      query.apply([
        overdue,
        atStart,
        future,
        undated,
        completedOverdue,
      ], filters: const TaskFilters(overdueOnly: true)),
      [overdue],
    );
    expect(
      query.apply([
        overdue,
        atStart,
        future,
        undated,
      ], filters: TaskFilters(dueDateFrom: now, dueDateTo: now)),
      [atStart],
    );
    expect(
      query.apply([
        overdue,
        atStart,
        undated,
      ], filters: const TaskFilters(withoutDueDate: true)),
      [undated],
    );
  });

  test('different filter categories combine with AND', () {
    final matching = _task(
      1,
      'Matching',
      description: 'Read notes',
      priority: TaskPriority.high,
      courseId: 9,
      dueAt: now.subtract(const Duration(minutes: 1)),
    );
    final wrongPriority = _task(
      2,
      'Read',
      priority: TaskPriority.low,
      courseId: 9,
      dueAt: now.subtract(const Duration(minutes: 1)),
    );
    final wrongCourse = _task(
      3,
      'Read',
      priority: TaskPriority.high,
      courseId: 8,
      dueAt: now.subtract(const Duration(minutes: 1)),
    );

    expect(
      query.apply(
        [matching, wrongPriority, wrongCourse],
        searchQuery: 'NOTES',
        filters: const TaskFilters(
          priorities: {TaskPriority.high},
          courseIds: {9},
          overdueOnly: true,
        ),
      ),
      [matching],
    );
  });

  test('pending tasks sort by due date, priority, and creation time', () {
    final noDueOld = _task(1, 'No due old', createdAt: now);
    final noDueNew = _task(
      2,
      'No due new',
      createdAt: now.add(const Duration(minutes: 1)),
    );
    final later = _task(3, 'Later', dueAt: now.add(const Duration(days: 1)));
    final sameDueLow = _task(
      4,
      'Low',
      dueAt: now,
      priority: TaskPriority.low,
      createdAt: now.add(const Duration(minutes: 5)),
    );
    final sameDueHighOld = _task(
      5,
      'High old',
      dueAt: now,
      priority: TaskPriority.high,
      createdAt: now,
    );
    final sameDueHighNew = _task(
      6,
      'High new',
      dueAt: now,
      priority: TaskPriority.high,
      createdAt: now.add(const Duration(minutes: 1)),
    );

    expect(
      query.apply([
        noDueOld,
        noDueNew,
        later,
        sameDueLow,
        sameDueHighOld,
        sameDueHighNew,
      ]),
      [sameDueHighNew, sameDueHighOld, sameDueLow, later, noDueNew, noDueOld],
    );
  });

  test('completed tasks sort by latest completion first', () {
    final older = _task(
      1,
      'Older',
      isCompleted: true,
      completedAt: now.subtract(const Duration(days: 1)),
    );
    final newer = _task(2, 'Newer', isCompleted: true, completedAt: now);
    final missingCompletion = _task(3, 'Missing', isCompleted: true);

    expect(query.apply([older, missingCompletion, newer]), [
      newer,
      older,
      missingCompletion,
    ]);
  });

  test('returns an empty list when no tasks match', () {
    expect(
      query.apply([_task(1, 'Unrelated')], searchQuery: 'missing'),
      isEmpty,
    );
  });
}

Task _task(
  int id,
  String title, {
  String? description,
  DateTime? dueAt,
  TaskPriority priority = TaskPriority.medium,
  int? courseId,
  bool isCompleted = false,
  DateTime? completedAt,
  DateTime? createdAt,
}) => Task(
  id: id,
  title: title,
  description: description,
  dueAt: dueAt,
  priority: priority,
  courseId: courseId,
  isCompleted: isCompleted,
  completedAt: completedAt,
  reminderMode: TaskReminderMode.none,
  createdAt: createdAt ?? DateTime.utc(2026, 12, id),
);
