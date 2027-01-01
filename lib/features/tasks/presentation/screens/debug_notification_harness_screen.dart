import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:student_app_project/core/notifications/notification_provider.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/data/models/task_reminder_occurrence.dart';
import 'package:student_app_project/features/tasks/presentation/providers/task_provider.dart';

/// Temporary debug-only harness for verifying Android notification delivery
/// and real [TaskReminderScheduler] integration on a physical device.
///
/// Always gated behind [kDebugMode] at the route and entry-button layers so it
/// is excluded from release builds.
class DebugNotificationHarnessScreen extends ConsumerStatefulWidget {
  const DebugNotificationHarnessScreen({super.key});

  @override
  ConsumerState<DebugNotificationHarnessScreen> createState() =>
      _DebugNotificationHarnessScreenState();
}

class _DebugNotificationHarnessScreenState
    extends ConsumerState<DebugNotificationHarnessScreen> {
  static const int audibleTestId = 9001;
  static const int silentTestId = 9002;
  static const String debugTaskPrefix = '[DEBUG Reminder Test]';
  static const List<int> delayOptionsSeconds = [10, 15, 20, 30, 60];

  int _delaySeconds = 15;
  bool _busy = false;
  bool? _isInitialized;
  bool? _notificationsEnabled;
  String? _timezoneId;
  List<int> _pendingOsIds = const [];
  List<int> _pendingOutboxIds = const [];
  Task? _activeDebugTask;
  List<TaskReminderOccurrence> _activeDebugOccurrences = const [];
  String _statusMessage = 'Ready. Tap Refresh Diagnostics if needed.';
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refreshDiagnostics();
    });
  }

  void _setStatus(String message, {bool isError = false}) {
    if (!mounted) return;
    setState(() {
      _statusMessage = message;
      _statusIsError = isError;
    });
  }

  Future<void> _runAction(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      _setStatus('Failed: $error', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshDiagnostics({bool announce = true}) async {
    final notificationService = ref.read(notificationServiceProvider);
    final repository = await ref.read(taskRepositoryProvider.future);
    final initialized = notificationService.isInitialized;
    bool? enabled;
    var pendingOsIds = const <int>[];
    String? tzId = notificationService.localTimezoneIdentifier;

    if (initialized) {
      enabled = await notificationService.areNotificationsEnabled();
      pendingOsIds = (await notificationService.getPendingNotificationIds())
          .toList()
        ..sort();
    }

    final outboxIds = await repository.getPendingNotificationCancellations();
    final tasks = await repository.getTasks();
    Task? debugTask;
    if (_activeDebugTask?.id != null) {
      debugTask = await repository.getTaskById(_activeDebugTask!.id!);
    }
    debugTask ??= tasks
        .where((task) => task.title.startsWith(debugTaskPrefix))
        .lastOrNull;

    var occurrences = const <TaskReminderOccurrence>[];
    if (debugTask?.id != null) {
      occurrences = await repository.getReminderOccurrencesForTask(
        debugTask!.id!,
      );
    }

    if (!mounted) return;
    setState(() {
      _isInitialized = initialized;
      _notificationsEnabled = enabled;
      _timezoneId = tzId;
      _pendingOsIds = pendingOsIds;
      _pendingOutboxIds = outboxIds;
      _activeDebugTask = debugTask;
      _activeDebugOccurrences = occurrences;
    });
    if (announce) {
      _setStatus('Diagnostics refreshed at ${_formatTime(DateTime.now())}.');
    }
  }

  Future<void> _ensureInitialized() async {
    final notificationService = ref.read(notificationServiceProvider);
    if (!notificationService.isInitialized) {
      final ok = await notificationService.initialize();
      if (!ok) {
        throw StateError('NotificationService.initialize() returned false.');
      }
    }
  }

  Future<void> _confirmAndRequestPermission() async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Notification Permission'),
        content: const Text(
          'Student Scheduler uses local notifications to deliver task '
          'reminders. Android 13+ requires your explicit permission before '
          'alerts can be shown.\n\n'
          'Do you want to display the system notification permission prompt?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (approved != true || !mounted) return;

    await _runAction(() async {
      await _ensureInitialized();
      final granted = await ref
          .read(notificationServiceProvider)
          .requestPermissions();
      await _refreshDiagnostics(announce: false);
      _setStatus(
        granted
            ? 'Notification permission granted.'
            : 'Notification permission denied or unavailable.',
        isError: !granted,
      );
    });
  }

  Future<void> _scheduleDirectTest({required bool silent}) async {
    await _runAction(() async {
      await _ensureInitialized();
      final id = silent ? silentTestId : audibleTestId;
      final label = silent ? 'Silent' : 'Audible';
      final scheduledAt = DateTime.now().add(Duration(seconds: _delaySeconds));
      await ref.read(notificationServiceProvider).scheduleNotification(
        id: id,
        title: '$label Test Reminder',
        body: 'Scheduled for ${_delaySeconds}s delay (ID $id).',
        scheduledAt: scheduledAt,
        silent: silent,
        payload: 'debug:${silent ? 'silent' : 'audible'}',
      );
      await _refreshDiagnostics(announce: false);
      _setStatus(
        '$label test (ID $id) scheduled for ${_formatTime(scheduledAt)}.',
      );
    });
  }

  Future<void> _cancelDirectTest(int id, String label) async {
    await _runAction(() async {
      await _ensureInitialized();
      await ref.read(notificationServiceProvider).cancelNotification(id);
      await _refreshDiagnostics(announce: false);
      _setStatus('Cancelled $label test notification (ID $id).');
    });
  }

  Future<void> _createAndScheduleDebugTask() async {
    await _runAction(() async {
      await _ensureInitialized();
      final now = DateTime.now();
      // Uses unmodified TaskReminderCalculator/Scheduler rules:
      // manual_15m schedules at (dueAt - 15m) = now + _delaySeconds.
      final dueAt = now.add(Duration(minutes: 15, seconds: _delaySeconds));
      final taskService = await ref.read(taskServiceProvider.future);
      final id = await taskService.createTask(
        Task(
          title: '$debugTaskPrefix (${_delaySeconds}s)',
          description: 'Temporary task created by the debug harness.',
          dueAt: dueAt,
          priority: TaskPriority.high,
          reminderMode: TaskReminderMode.manual,
          manualReminderOffset: TaskReminderInterval.fifteenMinutes,
          createdAt: now,
          updatedAt: now,
        ),
      );
      final repository = await ref.read(taskRepositoryProvider.future);
      _activeDebugTask = await repository.getTaskById(id);
      await _refreshDiagnostics(announce: false);
      final expectedFire = dueAt.subtract(const Duration(minutes: 15));
      _setStatus(
        'Created real task #$id via TaskService/TaskReminderScheduler. '
        'Expected reminder at ${_formatTime(expectedFire)}.',
      );
    });
  }

  Future<void> _reconcileActiveTask() async {
    final task = _activeDebugTask;
    if (task?.id == null) return;

    await _runAction(() async {
      await _ensureInitialized();
      final notificationService = ref.read(notificationServiceProvider);
      final scheduler = await ref.read(taskReminderSchedulerProvider.future);
      final pendingIds = await notificationService.getPendingNotificationIds();
      final result = await scheduler.reconcileTaskReminders(
        task!,
        pendingOsNotificationIds: pendingIds,
      );
      await _refreshDiagnostics(announce: false);
      _setStatus(
        'Reconciled task #${task.id}: scheduled=${result.scheduledKeys}, '
        'unchanged=${result.unchangedKeys}, expired=${result.expiredKeys}, '
        'cancelled=${result.cancelledKeys}, failures=${result.failures.length}.',
        isError: result.hasFailures,
      );
    });
  }

  Future<void> _completeActiveTask() async {
    final taskId = _activeDebugTask?.id;
    if (taskId == null) return;

    await _runAction(() async {
      final taskService = await ref.read(taskServiceProvider.future);
      await taskService.completeTask(taskId);
      await _refreshDiagnostics(announce: false);
      _setStatus('Completed task #$taskId and cancelled active reminders.');
    });
  }

  Future<void> _deleteActiveTask() async {
    final taskId = _activeDebugTask?.id;
    if (taskId == null) return;

    await _runAction(() async {
      final taskService = await ref.read(taskServiceProvider.future);
      final deleted = await taskService.deleteTask(taskId);
      _activeDebugTask = null;
      await _refreshDiagnostics(announce: false);
      _setStatus(
        deleted
            ? 'Deleted task #$taskId and cancelled its reminders.'
            : 'Task #$taskId was not found.',
        isError: !deleted,
      );
    });
  }

  Future<void> _reconcileOnResume() async {
    await _runAction(() async {
      final coordinator = await ref.read(
        taskReminderStartupCoordinatorProvider.future,
      );
      final result = await coordinator.reconcileOnResume();
      await _refreshDiagnostics(announce: false);
      _setStatus(
        'Resume reconcile: initialized=${result.initialized}, '
        'tzChanged=${result.timezoneChanged}, '
        'drained=${result.drainedCancellationCount}, '
        'tasks=${result.reconciledTaskCount}, '
        'failures=${result.failures.length}.',
        isError: result.hasFailures,
      );
    });
  }

  static String _formatTime(DateTime dt) {
    String pad(int value) => value.toString().padLeft(2, '0');
    return '${pad(dt.hour)}:${pad(dt.minute)}:${pad(dt.second)}';
  }

  @override
  Widget build(BuildContext context) {
    assert(kDebugMode, 'DebugNotificationHarnessScreen is debug-only.');
    final theme = Theme.of(context);
    final task = _activeDebugTask;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notification Debug Harness'),
        actions: [
          IconButton(
            tooltip: 'Refresh diagnostics',
            onPressed: _busy ? null : () => _runAction(_refreshDiagnostics),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: _statusIsError
                ? theme.colorScheme.errorContainer
                : theme.colorScheme.surfaceContainerHighest,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                _statusMessage,
                style: TextStyle(
                  color: _statusIsError
                      ? theme.colorScheme.onErrorContainer
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          _SectionCard(
            title: 'Diagnostics',
            children: [
              Text('Initialized: ${_isInitialized ?? '—'}'),
              Text('Notifications enabled: ${_notificationsEnabled ?? '—'}'),
              Text('Local timezone: ${_timezoneId ?? '—'}'),
              Text(
                'Pending OS IDs: '
                '${_pendingOsIds.isEmpty ? 'none' : _pendingOsIds.join(', ')}',
              ),
              Text(
                'Cancellation outbox IDs: '
                '${_pendingOutboxIds.isEmpty ? 'none' : _pendingOutboxIds.join(', ')}',
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => _runAction(_refreshDiagnostics),
                    child: const Text('Refresh Diagnostics'),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : _reconcileOnResume,
                    child: const Text('Refresh TZ & Reconcile'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          _SectionCard(
            title: 'Permission (Explicit Only)',
            children: [
              const Text(
                'Permissions are never requested automatically on startup. '
                'Tap below to review the explanation and show the OS prompt.',
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: _busy ? null : _confirmAndRequestPermission,
                child: const Text('Request Permission'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _SectionCard(
            title: 'Direct NotificationService Tests',
            children: [
              Wrap(
                spacing: 8,
                children: [
                  for (final seconds in delayOptionsSeconds)
                    ChoiceChip(
                      label: Text('${seconds}s'),
                      selected: _delaySeconds == seconds,
                      onSelected: _busy
                          ? null
                          : (_) => setState(() => _delaySeconds = seconds),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: _busy
                        ? null
                        : () => _scheduleDirectTest(silent: false),
                    child: const Text('Schedule Audible'),
                  ),
                  FilledButton.tonal(
                    onPressed: _busy
                        ? null
                        : () => _scheduleDirectTest(silent: true),
                    child: const Text('Schedule Silent'),
                  ),
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => _cancelDirectTest(audibleTestId, 'audible'),
                    child: const Text('Cancel Audible (9001)'),
                  ),
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => _cancelDirectTest(silentTestId, 'silent'),
                    child: const Text('Cancel Silent (9002)'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          _SectionCard(
            title: 'Real TaskReminderScheduler Integration',
            children: [
              Text(
                'Creates a real SQLite task due in 15m + ${_delaySeconds}s with '
                'manual 15m reminder so the unmodified scheduler fires in '
                '~${_delaySeconds}s.',
              ),
              if (task != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Task #${task.id}: ${task.title} '
                  '(completed: ${task.isCompleted}, mode: ${task.reminderMode.name})',
                ),
                for (final occurrence in _activeDebugOccurrences)
                  Text(
                    '• ${occurrence.reminderKey} | ID ${occurrence.notificationId} '
                    '| ${occurrence.status.name} '
                    '| ${_formatTime(occurrence.scheduledAt)}',
                  ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: _busy ? null : _createAndScheduleDebugTask,
                    child: const Text('Create & Schedule Task'),
                  ),
                  OutlinedButton(
                    onPressed: _busy || task == null
                        ? null
                        : _reconcileActiveTask,
                    child: const Text('Reconcile Task'),
                  ),
                  OutlinedButton(
                    onPressed: _busy || task == null || task.isCompleted
                        ? null
                        : _completeActiveTask,
                    child: const Text('Complete Task'),
                  ),
                  OutlinedButton(
                    onPressed: _busy || task == null ? null : _deleteActiveTask,
                    child: const Text('Delete Task'),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _SectionCard({required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }
}
