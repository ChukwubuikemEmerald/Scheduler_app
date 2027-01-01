import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:student_app_project/core/extentions/snack_bar_messages.dart';
import 'package:student_app_project/core/notifications/notification_provider.dart';
import 'package:student_app_project/core/theme/app_tokens.dart';
import 'package:student_app_project/features/courses/data/model/course.dart';
import 'package:student_app_project/features/courses/presentation/providers/course_provider.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/domain/task_validator.dart';
import 'package:student_app_project/features/tasks/presentation/providers/task_provider.dart';
import 'package:student_app_project/features/tasks/presentation/widgets/task_formatting.dart';

enum _PermissionCheckState { unknown, granted, denied }

class TaskFormScreen extends ConsumerStatefulWidget {
  final Task? task;

  const TaskFormScreen({super.key, this.task});

  bool get isEditing => task != null;

  @override
  ConsumerState<TaskFormScreen> createState() => _TaskFormScreenState();
}

class _TaskFormScreenState extends ConsumerState<TaskFormScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleController;
  late final TextEditingController _descriptionController;

  DateTime? _dueAt;
  late TaskPriority _priority;
  int? _selectedCourseId;
  late TaskReminderMode _reminderMode;
  TaskReminderInterval? _manualInterval;

  bool _saving = false;
  bool _checkingPermission = false;
  _PermissionCheckState _permissionState = _PermissionCheckState.unknown;

  @override
  void initState() {
    super.initState();
    final existing = widget.task;
    _titleController = TextEditingController(text: existing?.title ?? '');
    _descriptionController = TextEditingController(
      text: existing?.description ?? '',
    );
    _dueAt = existing?.dueAt;
    _priority = existing?.priority ?? TaskPriority.medium;
    _selectedCourseId = existing?.courseId;
    _reminderMode = existing?.reminderMode ?? TaskReminderMode.none;
    _manualInterval = existing?.manualReminderOffset;

    if (_reminderMode != TaskReminderMode.none) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _checkPermissionSilently();
      });
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<bool> _ensureNotificationServiceReady() async {
    final service = ref.read(notificationServiceProvider);
    if (service.isInitialized) return true;
    try {
      return await service.initialize();
    } catch (_) {
      return false;
    }
  }

  Future<void> _checkPermissionSilently() async {
    if (_checkingPermission) return;
    setState(() => _checkingPermission = true);
    try {
      final ready = await _ensureNotificationServiceReady();
      if (!ready) {
        if (mounted) {
          setState(() => _permissionState = _PermissionCheckState.denied);
        }
        return;
      }
      final enabled = await ref
          .read(notificationServiceProvider)
          .areNotificationsEnabled();
      if (!mounted) return;
      setState(() {
        _permissionState = enabled
            ? _PermissionCheckState.granted
            : _PermissionCheckState.denied;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _permissionState = _PermissionCheckState.denied);
      }
    } finally {
      if (mounted) setState(() => _checkingPermission = false);
    }
  }

  Future<void> _requestPermissionWithRationale() async {
    if (_checkingPermission) return;
    setState(() => _checkingPermission = true);

    try {
      final ready = await _ensureNotificationServiceReady();
      if (!ready) {
        if (mounted) {
          setState(() => _permissionState = _PermissionCheckState.denied);
        }
        return;
      }

      final notificationService = ref.read(notificationServiceProvider);
      final alreadyEnabled = await notificationService
          .areNotificationsEnabled();
      if (alreadyEnabled) {
        if (mounted) {
          setState(() => _permissionState = _PermissionCheckState.granted);
        }
        return;
      }

      if (!mounted) return;
      final shouldRequest = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Enable reminder notifications?'),
          content: const Text(
            'Student Scheduler needs notification permission to alert you '
            'before your tasks are due. You can still save tasks without '
            'enabling notifications, though reminders will not fire.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Not now'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Allow'),
            ),
          ],
        ),
      );

      if (shouldRequest != true) {
        if (mounted) {
          setState(() => _permissionState = _PermissionCheckState.denied);
        }
        return;
      }

      final granted = await notificationService.requestPermissions();
      if (!mounted) return;
      setState(() {
        _permissionState = granted
            ? _PermissionCheckState.granted
            : _PermissionCheckState.denied;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _permissionState = _PermissionCheckState.denied);
      }
    } finally {
      if (mounted) setState(() => _checkingPermission = false);
    }
  }

  Future<void> _pickDueDateTime() async {
    final now = DateTime.now();
    final initialDate = _dueAt ?? now.add(const Duration(hours: 2));

    final pickedDate = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (pickedDate == null || !mounted) return;

    final pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initialDate),
    );
    if (pickedTime == null || !mounted) return;

    setState(() {
      _dueAt = DateTime(
        pickedDate.year,
        pickedDate.month,
        pickedDate.day,
        pickedTime.hour,
        pickedTime.minute,
      );
    });
  }

  void _clearDueDateTime() {
    setState(() {
      _dueAt = null;
      _reminderMode = TaskReminderMode.none;
      _manualInterval = null;
    });
  }

  Future<void> _onReminderModeChanged(TaskReminderMode mode) async {
    if (_dueAt == null && mode != TaskReminderMode.none) {
      context.showMessage(
        'Set a due date and time before enabling reminders',
        isError: true,
      );
      return;
    }

    setState(() {
      _reminderMode = mode;
      if (mode == TaskReminderMode.manual) {
        _manualInterval ??= TaskReminderInterval.thirtyMinutes;
      } else {
        _manualInterval = null;
      }
    });

    if (mode != TaskReminderMode.none) {
      await _requestPermissionWithRationale();
    }
  }

  Future<void> _saveTask() async {
    if (_saving || !_formKey.currentState!.validate()) return;

    setState(() => _saving = true);

    final existing = widget.task;
    final trimmedDescription = _descriptionController.text.trim();
    final taskToSave = Task(
      id: existing?.id,
      title: _titleController.text.trim(),
      description: trimmedDescription.isEmpty ? null : trimmedDescription,
      dueAt: _dueAt,
      priority: _priority,
      isCompleted: existing?.isCompleted ?? false,
      completedAt: existing?.completedAt,
      courseId: _selectedCourseId,
      reminderMode: _dueAt == null ? TaskReminderMode.none : _reminderMode,
      manualReminderOffset:
          (_dueAt != null && _reminderMode == TaskReminderMode.manual)
          ? _manualInterval
          : null,
      createdAt: existing?.createdAt,
    );

    try {
      final notifier = ref.read(taskProvider.notifier);
      if (widget.isEditing) {
        await notifier.updateTask(taskToSave);
      } else {
        await notifier.createTask(taskToSave);
      }
      if (!mounted) return;
      context.showMessage(
        widget.isEditing
            ? 'Task updated successfully'
            : 'Task created successfully',
      );
      context.pop();
    } on TaskValidationException catch (error) {
      if (!mounted) return;
      context.showMessage(error.toString(), isError: true);
    } catch (_) {
      if (!mounted) return;
      context.showMessage(
        widget.isEditing ? 'Failed to update task' : 'Failed to create task',
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final courses = ref.watch(courseProvider).asData?.value ?? const <Course>[];
    final validCourseIds = {
      for (final course in courses)
        if (course.id != null) course.id!,
    };
    final effectiveCourseId = validCourseIds.contains(_selectedCourseId)
        ? _selectedCourseId
        : null;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isEditing ? 'Edit Task' : 'New Task'),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          children: [
            TextFormField(
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: 'Title',
                hintText: 'e.g. Submit Calculus assignment',
              ),
              textCapitalization: TextCapitalization.sentences,
              validator: (value) {
                final trimmed = value?.trim() ?? '';
                if (trimmed.isEmpty) return 'Title is required.';
                if (trimmed.runes.length > 150) {
                  return 'Title must be 150 characters or fewer.';
                }
                return null;
              },
            ),
            const SizedBox(height: AppSpacing.lg),
            TextFormField(
              controller: _descriptionController,
              decoration: const InputDecoration(
                labelText: 'Description (optional)',
                hintText: 'Add notes or details...',
                alignLabelWithHint: true,
              ),
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              validator: (value) {
                if (value != null && value.runes.length > 5000) {
                  return 'Description must be 5000 characters or fewer.';
                }
                return null;
              },
            ),
            const SizedBox(height: AppSpacing.lg),
            Text('Priority', style: theme.textTheme.labelLarge),
            const SizedBox(height: AppSpacing.sm),
            SegmentedButton<TaskPriority>(
              segments: const [
                ButtonSegment(value: TaskPriority.low, label: Text('Low')),
                ButtonSegment(
                  value: TaskPriority.medium,
                  label: Text('Medium'),
                ),
                ButtonSegment(value: TaskPriority.high, label: Text('High')),
              ],
              selected: {_priority},
              onSelectionChanged: (selection) {
                setState(() => _priority = selection.first);
              },
            ),
            const SizedBox(height: AppSpacing.lg),
            DropdownButtonFormField<int?>(
              initialValue: effectiveCourseId,
              decoration: const InputDecoration(
                labelText: 'Course (optional)',
              ),
              items: [
                const DropdownMenuItem<int?>(
                  value: null,
                  child: Text('No course'),
                ),
                ...courses
                    .where((course) => course.id != null)
                    .map(
                      (course) => DropdownMenuItem<int?>(
                        value: course.id,
                        child: Text('${course.code} — ${course.name}'),
                      ),
                    ),
              ],
              onChanged: (value) => setState(() => _selectedCourseId = value),
            ),
            const SizedBox(height: AppSpacing.lg),
            Card(
              child: ListTile(
                leading: const Icon(Icons.event_outlined),
                title: const Text('Due date & time'),
                subtitle: Text(
                  _dueAt == null
                      ? 'No due date set'
                      : formatTaskDateTime(context, _dueAt!),
                ),
                trailing: _dueAt == null
                    ? const Icon(Icons.chevron_right)
                    : IconButton(
                        tooltip: 'Clear due date',
                        onPressed: _clearDueDateTime,
                        icon: const Icon(Icons.close),
                      ),
                onTap: _pickDueDateTime,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text('Reminder', style: theme.textTheme.labelLarge),
            const SizedBox(height: AppSpacing.sm),
            SegmentedButton<TaskReminderMode>(
              segments: [
                const ButtonSegment(
                  value: TaskReminderMode.none,
                  label: Text('None'),
                ),
                ButtonSegment(
                  value: TaskReminderMode.automatic,
                  label: const Text('Auto'),
                  enabled: _dueAt != null,
                ),
                ButtonSegment(
                  value: TaskReminderMode.manual,
                  label: const Text('Manual'),
                  enabled: _dueAt != null,
                ),
              ],
              selected: {_reminderMode},
              onSelectionChanged: (selection) =>
                  _onReminderModeChanged(selection.first),
            ),
            if (_dueAt == null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                'Set a due date and time to enable reminders.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (_dueAt != null &&
                _reminderMode == TaskReminderMode.manual) ...[
              const SizedBox(height: AppSpacing.md),
              DropdownButtonFormField<TaskReminderInterval>(
                initialValue:
                    _manualInterval ?? TaskReminderInterval.thirtyMinutes,
                decoration: const InputDecoration(labelText: 'Remind me'),
                items: TaskReminderInterval.values
                    .map(
                      (interval) => DropdownMenuItem(
                        value: interval,
                        child: Text(taskReminderIntervalLabel(interval)),
                      ),
                    )
                    .toList(),
                onChanged: (value) => setState(() => _manualInterval = value),
              ),
            ],
            if (_dueAt != null && _reminderMode != TaskReminderMode.none) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                taskReminderSummary(
                  Task(
                    title: 'preview',
                    priority: _priority,
                    reminderMode: _reminderMode,
                    manualReminderOffset: _manualInterval,
                  ),
                ),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (_permissionState == _PermissionCheckState.denied) ...[
                const SizedBox(height: AppSpacing.md),
                _NotificationPermissionBanner(
                  checking: _checkingPermission,
                  onEnablePressed: _requestPermissionWithRationale,
                ),
              ],
            ],
            const SizedBox(height: AppSpacing.xl),
            FilledButton(
              onPressed: _saving ? null : _saveTask,
              child: _saving
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(widget.isEditing ? 'Save Changes' : 'Create Task'),
            ),
          ],
        ),
      ),
    );
  }
}

class _NotificationPermissionBanner extends StatelessWidget {
  final bool checking;
  final VoidCallback onEnablePressed;

  const _NotificationPermissionBanner({
    required this.checking,
    required this.onEnablePressed,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      color: theme.colorScheme.errorContainer.withValues(alpha: 0.45),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.notifications_off_outlined,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    'Notifications are disabled',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: theme.colorScheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Reminders will not fire until notifications are allowed in '
              'your device settings.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: AppSpacing.sm),
            TextButton.icon(
              onPressed: checking ? null : onEnablePressed,
              icon: const Icon(Icons.notifications_active_outlined, size: 18),
              label: const Text('Allow Notifications'),
            ),
          ],
        ),
      ),
    );
  }
}
