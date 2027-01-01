import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:student_app_project/core/extentions/app_drawer.dart';
import 'package:student_app_project/core/extentions/snack_bar_messages.dart';
import 'package:student_app_project/core/sync/presentation/widgets/sync_now_button.dart';
import 'package:student_app_project/core/theme/app_tokens.dart';
import 'package:student_app_project/debug/inspect_database.dart';
import 'package:student_app_project/preference_provider.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final darkModeState = ref.watch(darkModeProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      drawer: const AppDrawer(),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          Padding(
            padding: const EdgeInsets.only(
              left: AppSpacing.xs,
              bottom: AppSpacing.sm,
            ),
            child: Text(
              'Appearance',
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
          ),
          Card(
            child: darkModeState.when(
              loading: () => const Padding(
                padding: EdgeInsets.all(AppSpacing.lg),
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (error, stackTrace) => const Padding(
                padding: EdgeInsets.all(AppSpacing.lg),
                child: Text('Error loading settings, please try again.'),
              ),
              data: (darkMode) => SwitchListTile(
                title: const Text('Dark Mode'),
                subtitle: const Text('Use dark theme across the app'),
                value: darkMode,
                onChanged: (_) async {
                  try {
                    await ref.read(darkModeProvider.notifier).toggleDarkMode();
                  } catch (_) {
                    if (!context.mounted) return;
                    context.showMessage(
                      'Failed to toggle dark mode. Try again.',
                      isError: true,
                    );
                  }
                },
                secondary: Icon(darkMode ? Icons.dark_mode : Icons.light_mode),
              ),
            ),
          ),
          if (kDebugMode) ...[
            const SizedBox(height: AppSpacing.xl),
            Padding(
              padding: const EdgeInsets.only(
                left: AppSpacing.xs,
                bottom: AppSpacing.sm,
              ),
              child: Text(
                'Developer Tools',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.storage_outlined),
                    title: const Text('Inspect Database'),
                    subtitle: const Text('Log SQLite schema and tables'),
                    onTap: () async {
                      await inspectDatabase();
                      if (!context.mounted) return;
                      context.showMessage('Database summary logged to console');
                    },
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.notifications_active_outlined),
                    title: const Text('Notification Debug Harness'),
                    subtitle: const Text('Test local notification scheduling'),
                    onTap: () => context.push('/debug/notifications'),
                  ),
                  const Divider(height: 1),
                  const ListTile(
                    leading: Icon(Icons.sync_outlined),
                    title: Text('Manual Sync'),
                    subtitle: Text('Requires API_ENV and API_BASE_URL'),
                    trailing: SyncNowButton(),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
