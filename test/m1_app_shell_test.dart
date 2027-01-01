import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:student_app_project/app/app.dart';
import 'package:student_app_project/app/routes/app_routes.dart';
import 'package:student_app_project/features/courses/data/model/course.dart';
import 'package:student_app_project/features/courses/presentation/providers/course_provider.dart';
import 'package:student_app_project/features/tasks/domain/task_reminder_startup_coordinator.dart';
import 'package:student_app_project/features/tasks/presentation/providers/task_provider.dart';

class _EmptyCourseNotifier extends CourseNotifier {
  @override
  Future<List<Course>> build() async => const [];
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    appRouter.go('/courses');
  });

  testWidgets(
    'CourseScreen hides Inspect Database and AppDrawer navigates to Settings with dark mode',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            courseProvider.overrideWith(_EmptyCourseNotifier.new),
            notificationStartupProvider.overrideWith(
              (ref) async => const TaskReminderStartupResult(initialized: true),
            ),
          ],
          child: const MyApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Courses'), findsOneWidget);
      expect(find.text('Inspect Database'), findsNothing);
      expect(find.text('Sync now'), findsNothing);

      final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(materialApp.themeMode, ThemeMode.light);

      // Open drawer and navigate to Settings.
      await tester.tap(find.byTooltip('Open navigation menu'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Settings'),
        100,
        scrollable: find.descendant(
          of: find.byType(Drawer),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();

      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Dark Mode'), findsOneWidget);

      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();

      final updatedApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(updatedApp.themeMode, ThemeMode.dark);
    },
  );
}
