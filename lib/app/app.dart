import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:student_app_project/app/routes/app_routes.dart';
import 'package:student_app_project/core/theme/app_theme.dart';
import 'package:student_app_project/features/tasks/presentation/providers/task_provider.dart';
import 'package:student_app_project/preference_provider.dart';

class MyApp extends ConsumerStatefulWidget {
  const MyApp({super.key});

  @override
  ConsumerState<MyApp> createState() => _MyAppState();
}

class _MyAppState extends ConsumerState<MyApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _reconcileOnResume();
    }
  }

  Future<void> _reconcileOnResume() async {
    try {
      final coordinator = await ref.read(
        taskReminderStartupCoordinatorProvider.future,
      );
      await coordinator.reconcileOnResume();
    } catch (_) {
      // Resume reconciliation failures must never crash the app UI.
    }
  }

  @override
  Widget build(BuildContext context) {
    // Trigger notification & timezone initialization and reminder reconciliation
    // once on startup without blocking rendering or prompting for permissions.
    ref.listen(notificationStartupProvider, (_, _) {});
    final isDarkMode = ref.watch(darkModeProvider).value ?? false;

    return MaterialApp.router(
      title: 'Student Scheduler',
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: isDarkMode ? ThemeMode.dark : ThemeMode.light,
      routerConfig: appRouter,
      builder: kDebugMode
          ? (context, child) => Stack(
              children: [
                ?child,
                SafeArea(
                  child: Align(
                    alignment: Alignment.bottomLeft,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Material(
                        color: Theme.of(context).colorScheme.secondaryContainer,
                        shape: const CircleBorder(),
                        elevation: 2,
                        child: Semantics(
                          label: 'Notification debug harness',
                          button: true,
                          child: IconButton(
                            icon: const Icon(
                              Icons.notifications_active_outlined,
                            ),
                            onPressed: () {
                              final currentPath = appRouter
                                  .routerDelegate
                                  .currentConfiguration
                                  .uri
                                  .path;
                              if (currentPath != '/debug/notifications') {
                                appRouter.push('/debug/notifications');
                              }
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            )
          : null,
    );
  }
}

