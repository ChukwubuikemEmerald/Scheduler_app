import 'package:student_app_project/features/tasks/data/models/task.dart';

enum TaskCategory { all, pending, completed }

class TaskFilters {
  const TaskFilters({
    this.priorities = const <TaskPriority>{},
    this.courseIds = const <int>{},
    this.overdueOnly = false,
    this.dueDateFrom,
    this.dueDateTo,
    this.withoutDueDate = false,
  });

  final Set<TaskPriority> priorities;
  final Set<int> courseIds;
  final bool overdueOnly;
  final DateTime? dueDateFrom;
  final DateTime? dueDateTo;
  final bool withoutDueDate;
}

class TaskQuery {
  TaskQuery({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  bool isOverdue(Task task, {DateTime? now}) {
    final dueAt = task.dueAt;
    return !task.isCompleted &&
        dueAt != null &&
        dueAt.isBefore(now ?? _clock());
  }

  List<Task> apply(
    Iterable<Task> tasks, {
    TaskCategory category = TaskCategory.all,
    String searchQuery = '',
    TaskFilters filters = const TaskFilters(),
  }) {
    final normalizedQuery = searchQuery.trim().toLowerCase();
    final now = _clock();
    final results = tasks.where((task) {
      if (category == TaskCategory.pending && task.isCompleted) return false;
      if (category == TaskCategory.completed && !task.isCompleted) return false;

      if (normalizedQuery.isNotEmpty) {
        final matchesTitle = task.title.toLowerCase().contains(normalizedQuery);
        final matchesDescription =
            task.description?.toLowerCase().contains(normalizedQuery) ?? false;
        if (!matchesTitle && !matchesDescription) return false;
      }

      if (filters.priorities.isNotEmpty &&
          !filters.priorities.contains(task.priority)) {
        return false;
      }
      if (filters.courseIds.isNotEmpty &&
          !filters.courseIds.contains(task.courseId)) {
        return false;
      }
      if (filters.overdueOnly && !isOverdue(task, now: now)) return false;
      if (filters.withoutDueDate && task.dueAt != null) return false;

      final dueAt = task.dueAt;
      if (filters.dueDateFrom != null &&
          (dueAt == null || dueAt.isBefore(filters.dueDateFrom!))) {
        return false;
      }
      if (filters.dueDateTo != null &&
          (dueAt == null || dueAt.isAfter(filters.dueDateTo!))) {
        return false;
      }
      return true;
    }).toList();

    results.sort(_compareTasks);
    return results;
  }

  int _compareTasks(Task first, Task second) {
    if (first.isCompleted != second.isCompleted) {
      return first.isCompleted ? 1 : -1;
    }
    if (first.isCompleted) {
      final completionOrder = _compareDatesDescending(
        first.completedAt,
        second.completedAt,
      );
      if (completionOrder != 0) return completionOrder;
      return _compareNewestTasks(first, second);
    }

    final dueOrder = _compareDatesAscending(first.dueAt, second.dueAt);
    if (dueOrder != 0) return dueOrder;

    final priorityOrder = _priorityRank(second.priority)
        .compareTo(_priorityRank(first.priority));
    if (priorityOrder != 0) return priorityOrder;
    return _compareNewestTasks(first, second);
  }

  int _compareDatesAscending(DateTime? first, DateTime? second) {
    if (first == null) return second == null ? 0 : 1;
    if (second == null) return -1;
    return first.compareTo(second);
  }

  int _compareDatesDescending(DateTime? first, DateTime? second) {
    if (first == null) return second == null ? 0 : 1;
    if (second == null) return -1;
    return second.compareTo(first);
  }

  int _compareNewestTasks(Task first, Task second) {
    final createdOrder = second.createdAt.compareTo(first.createdAt);
    if (createdOrder != 0) return createdOrder;
    return (second.id ?? -1).compareTo(first.id ?? -1);
  }

  int _priorityRank(TaskPriority priority) => switch (priority) {
    TaskPriority.low => 1,
    TaskPriority.medium => 2,
    TaskPriority.high => 3,
  };
}
