import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:student_app_project/core/extentions/app_drawer.dart';
import 'package:student_app_project/core/extentions/snack_bar_messages.dart';
import 'package:student_app_project/core/theme/app_tokens.dart';
import 'package:student_app_project/features/courses/data/model/course.dart';
import 'package:student_app_project/features/courses/presentation/providers/course_provider.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/domain/task_query.dart';
import 'package:student_app_project/features/tasks/presentation/providers/task_provider.dart';
import 'package:student_app_project/features/tasks/presentation/widgets/task_formatting.dart';

class TasksScreen extends ConsumerStatefulWidget {
  const TasksScreen({super.key});

  @override
  ConsumerState<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends ConsumerState<TasksScreen> {
  final _searchController = TextEditingController();
  String _searchQuery = '';
  TaskCategory _category = TaskCategory.all;
  bool _overdueOnly = false;
  int? _selectedCourseId;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool get _hasActiveFilters =>
      _searchQuery.trim().isNotEmpty ||
      _category != TaskCategory.all ||
      _overdueOnly ||
      _selectedCourseId != null;

  void _clearFilters() {
    _searchController.clear();
    setState(() {
      _searchQuery = '';
      _category = TaskCategory.all;
      _overdueOnly = false;
      _selectedCourseId = null;
    });
  }

  Future<void> _toggleCompletion(Task task) async {
    final taskId = task.id;
    if (taskId == null) return;

    try {
      final notifier = ref.read(taskProvider.notifier);
      if (task.isCompleted) {
        await notifier.reopenTask(taskId);
      } else {
        await notifier.completeTask(taskId);
      }
      if (!mounted) return;
      context.showMessage(
        task.isCompleted ? 'Task reopened' : 'Task completed',
      );
    } catch (_) {
      if (!mounted) return;
      context.showMessage('Failed to update task status', isError: true);
    }
  }

  Future<void> _confirmAndDelete(Task task) async {
    final taskId = task.id;
    if (taskId == null) return;

    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete task?'),
        content: Text('Are you sure you want to delete "${task.title}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (shouldDelete != true) return;

    try {
      final deleted = await ref.read(taskProvider.notifier).deleteTask(taskId);
      if (!mounted) return;
      if (deleted) {
        context.showMessage('Task deleted');
      } else {
        context.showMessage('Task could not be found', isError: true);
      }
    } catch (_) {
      if (!mounted) return;
      context.showMessage('Failed to delete task', isError: true);
    }
  }

  void _showTaskDetails(Task task, Course? course, bool isOverdue) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final priorityColors = taskPriorityColors(sheetContext, task.priority);

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.xl,
              0,
              AppSpacing.xl,
              AppSpacing.xl,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        task.title,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          decoration: task.isCompleted
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                        vertical: AppSpacing.xs,
                      ),
                      decoration: BoxDecoration(
                        color: priorityColors.background,
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                      ),
                      child: Text(
                        taskPriorityLabel(task.priority),
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: priorityColors.foreground,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                if (task.description != null &&
                    task.description!.trim().isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.md),
                  Text(task.description!, style: theme.textTheme.bodyMedium),
                ],
                const SizedBox(height: AppSpacing.lg),
                _DetailRow(
                  icon: Icons.check_circle_outline,
                  label: 'Status',
                  value: task.isCompleted
                      ? 'Completed'
                      : (isOverdue ? 'Overdue' : 'Active'),
                  valueColor: isOverdue ? theme.colorScheme.error : null,
                ),
                if (task.dueAt != null)
                  _DetailRow(
                    icon: Icons.event_outlined,
                    label: 'Due',
                    value: formatTaskDateTime(sheetContext, task.dueAt!),
                    valueColor: isOverdue ? theme.colorScheme.error : null,
                  ),
                if (course != null)
                  _DetailRow(
                    icon: Icons.menu_book_outlined,
                    label: 'Course',
                    value: '${course.code} — ${course.name}',
                  ),
                _DetailRow(
                  icon: Icons.notifications_outlined,
                  label: 'Reminder',
                  value: taskReminderSummary(task),
                ),
                const SizedBox(height: AppSpacing.xl),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    FilledButton.icon(
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        _toggleCompletion(task);
                      },
                      icon: Icon(
                        task.isCompleted
                            ? Icons.replay_outlined
                            : Icons.check_outlined,
                      ),
                      label: Text(
                        task.isCompleted ? 'Reopen' : 'Mark Complete',
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        context.push('/edit-task', extra: task);
                      },
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Edit'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        _confirmAndDelete(task);
                      },
                      icon: Icon(
                        Icons.delete_outline,
                        color: theme.colorScheme.error,
                      ),
                      label: Text(
                        'Delete',
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final tasksAsync = ref.watch(taskProvider);
    final courses = ref.watch(courseProvider).asData?.value ?? const <Course>[];
    final courseById = {
      for (final course in courses)
        if (course.id != null) course.id!: course,
    };
    final taskQuery = ref.watch(taskQueryProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Tasks')),
      drawer: const AppDrawer(),
      floatingActionButton: FloatingActionButton(
        onPressed: () => context.push('/add-task'),
        tooltip: 'Add task',
        child: const Icon(Icons.add),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.lg,
              AppSpacing.sm,
            ),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Search tasks...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        tooltip: 'Clear search',
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                        icon: const Icon(Icons.close),
                      )
                    : null,
              ),
              onChanged: (value) => setState(() => _searchQuery = value),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.xs,
            ),
            child: Row(
              children: [
                _CategoryChip(
                  label: 'All',
                  selected: _category == TaskCategory.all && !_overdueOnly,
                  onSelected: () => setState(() {
                    _category = TaskCategory.all;
                    _overdueOnly = false;
                  }),
                ),
                const SizedBox(width: AppSpacing.sm),
                _CategoryChip(
                  label: 'Active',
                  selected: _category == TaskCategory.pending && !_overdueOnly,
                  onSelected: () => setState(() {
                    _category = TaskCategory.pending;
                    _overdueOnly = false;
                  }),
                ),
                const SizedBox(width: AppSpacing.sm),
                _CategoryChip(
                  label: 'Completed',
                  selected: _category == TaskCategory.completed,
                  onSelected: () => setState(() {
                    _category = TaskCategory.completed;
                    _overdueOnly = false;
                  }),
                ),
                const SizedBox(width: AppSpacing.sm),
                FilterChip(
                  label: const Text('Overdue'),
                  selected: _overdueOnly,
                  onSelected: (selected) => setState(() {
                    _overdueOnly = selected;
                    if (selected) _category = TaskCategory.pending;
                  }),
                ),
                if (courses.isNotEmpty) ...[
                  const SizedBox(width: AppSpacing.sm),
                  _CourseFilterButton(
                    courses: courses,
                    selectedCourseId: _selectedCourseId,
                    onSelected: (courseId) =>
                        setState(() => _selectedCourseId = courseId),
                  ),
                ],
                if (_hasActiveFilters) ...[
                  const SizedBox(width: AppSpacing.sm),
                  ActionChip(
                    avatar: const Icon(Icons.clear_all, size: 18),
                    label: const Text('Reset'),
                    onPressed: _clearFilters,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Expanded(
            child: tasksAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, stackTrace) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.xl),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.error_outline, size: 40),
                      const SizedBox(height: AppSpacing.md),
                      const Text(
                        'Unable to load tasks',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Text('$error', textAlign: TextAlign.center),
                      const SizedBox(height: AppSpacing.lg),
                      FilledButton.icon(
                        onPressed: () =>
                            ref.read(taskProvider.notifier).refresh(),
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              ),
              data: (allTasks) {
                if (allTasks.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.xl),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.task_alt_outlined,
                            size: 48,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(height: AppSpacing.md),
                          Text(
                            'No tasks yet',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          const Text(
                            'Tap + to create your first task and optional reminder.',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  );
                }

                final filteredTasks = taskQuery.apply(
                  allTasks,
                  category: _category,
                  searchQuery: _searchQuery,
                  filters: TaskFilters(
                    overdueOnly: _overdueOnly,
                    courseIds: _selectedCourseId != null
                        ? {_selectedCourseId!}
                        : const <int>{},
                  ),
                );

                if (filteredTasks.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.xl),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.filter_list_off, size: 44),
                          const SizedBox(height: AppSpacing.md),
                          Text(
                            'No matching tasks',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          const Text(
                            'Try adjusting your search or active filters.',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: AppSpacing.lg),
                          OutlinedButton(
                            onPressed: _clearFilters,
                            child: const Text('Clear filters'),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.sm,
                    AppSpacing.lg,
                    AppSpacing.xxl * 2.5,
                  ),
                  itemCount: filteredTasks.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: AppSpacing.sm),
                  itemBuilder: (context, index) {
                    final task = filteredTasks[index];
                    final course = task.courseId != null
                        ? courseById[task.courseId!]
                        : null;
                    final overdue = taskQuery.isOverdue(task);

                    return _TaskCard(
                      task: task,
                      course: course,
                      isOverdue: overdue,
                      onTap: () => _showTaskDetails(task, course, overdue),
                      onToggleComplete: () => _toggleCompletion(task),
                      onEdit: () => context.push('/edit-task', extra: task),
                      onDelete: () => _confirmAndDelete(task),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _CategoryChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onSelected;

  const _CategoryChip({
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onSelected(),
    );
  }
}

class _CourseFilterButton extends StatelessWidget {
  final List<Course> courses;
  final int? selectedCourseId;
  final ValueChanged<int?> onSelected;

  const _CourseFilterButton({
    required this.courses,
    required this.selectedCourseId,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final selectedCourse = selectedCourseId == null
        ? null
        : courses.where((c) => c.id == selectedCourseId).firstOrNull;

    return PopupMenuButton<int?>(
      tooltip: 'Filter by course',
      onSelected: onSelected,
      itemBuilder: (context) => [
        const PopupMenuItem<int?>(value: null, child: Text('All courses')),
        ...courses
            .where((course) => course.id != null)
            .map(
              (course) => PopupMenuItem<int?>(
                value: course.id,
                child: Text('${course.code} — ${course.name}'),
              ),
            ),
      ],
      child: Chip(
        avatar: const Icon(Icons.menu_book_outlined, size: 18),
        label: Text(selectedCourse?.code ?? 'Course'),
        backgroundColor: selectedCourse != null
            ? Theme.of(context).colorScheme.secondaryContainer
            : null,
      ),
    );
  }
}

class _TaskCard extends StatelessWidget {
  final Task task;
  final Course? course;
  final bool isOverdue;
  final VoidCallback onTap;
  final VoidCallback onToggleComplete;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _TaskCard({
    required this.task,
    required this.course,
    required this.isOverdue,
    required this.onTap,
    required this.onToggleComplete,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final priorityColors = taskPriorityColors(context, task.priority);

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.sm,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                label: task.isCompleted
                    ? 'Reopen ${task.title}'
                    : 'Complete ${task.title}',
                child: Checkbox(
                  value: task.isCompleted,
                  onChanged: (_) => onToggleComplete(),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.xs),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          decoration: task.isCompleted
                              ? TextDecoration.lineThrough
                              : null,
                          color: task.isCompleted
                              ? theme.colorScheme.onSurfaceVariant
                              : null,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.sm,
                              vertical: AppSpacing.xxs,
                            ),
                            decoration: BoxDecoration(
                              color: priorityColors.background,
                              borderRadius: BorderRadius.circular(
                                AppRadius.pill,
                              ),
                            ),
                            child: Text(
                              taskPriorityLabel(task.priority),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: priorityColors.foreground,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (course != null)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.sm,
                                vertical: AppSpacing.xxs,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primaryContainer,
                                borderRadius: BorderRadius.circular(
                                  AppRadius.pill,
                                ),
                              ),
                              child: Text(
                                course!.code,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.onPrimaryContainer,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          if (task.dueAt != null)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.schedule,
                                  size: 14,
                                  color: isOverdue
                                      ? theme.colorScheme.error
                                      : theme.colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: AppSpacing.xs),
                                Text(
                                  formatTaskDateTime(context, task.dueAt!),
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: isOverdue
                                        ? theme.colorScheme.error
                                        : theme.colorScheme.onSurfaceVariant,
                                    fontWeight: isOverdue
                                        ? FontWeight.w600
                                        : null,
                                  ),
                                ),
                              ],
                            ),
                          if (task.reminderMode != TaskReminderMode.none)
                            Icon(
                              Icons.notifications_active_outlined,
                              size: 16,
                              color: theme.colorScheme.primary,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Task actions',
                onSelected: (value) {
                  if (value == 'edit') {
                    onEdit();
                  } else if (value == 'delete') {
                    onDelete();
                  }
                },
                itemBuilder: (context) => [
                  const PopupMenuItem(value: 'edit', child: Text('Edit')),
                  const PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color? valueColor;

  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: AppSpacing.sm),
          SizedBox(
            width: 76,
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: valueColor,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
