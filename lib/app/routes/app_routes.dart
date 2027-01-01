import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:student_app_project/features/courses/data/model/course.dart';
import 'package:student_app_project/features/courses/presentation/screens/add_course_screen.dart';
import 'package:student_app_project/features/courses/presentation/screens/course_screen.dart';
import 'package:student_app_project/features/courses/presentation/screens/edit_course_screen.dart';
import 'package:student_app_project/features/courses/presentation/screens/settings_screen.dart';
import 'package:student_app_project/features/semesters/data/models/semester.dart';
import 'package:student_app_project/features/semesters/presentation/screens/add_semester_screen.dart';
import 'package:student_app_project/features/semesters/presentation/screens/edit_semester_screen.dart';
import 'package:student_app_project/features/semesters/presentation/screens/semester_screen.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';
import 'package:student_app_project/features/tasks/presentation/screens/debug_notification_harness_screen.dart';
import 'package:student_app_project/features/tasks/presentation/screens/task_form_screen.dart';
import 'package:student_app_project/features/tasks/presentation/screens/tasks_screen.dart';

final GoRouter appRouter = GoRouter(
  initialLocation: '/courses',
  routes: [
    GoRoute(
      path: '/courses',
      builder: (context, state) => const CourseScreen(),
    ),

    GoRoute(
      path: '/tasks',
      builder: (context, state) => const TasksScreen(),
    ),

    GoRoute(
      path: '/add-task',
      builder: (context, state) => const TaskFormScreen(),
    ),

    GoRoute(
      path: '/edit-task',
      builder: (context, state) {
        final task = state.extra as Task;
        return TaskFormScreen(task: task);
      },
    ),

    GoRoute(
      path: '/semester',
      builder: (context, state) => const SemesterScreen(),
    ),

    GoRoute(
      path: '/add-semester',
      builder: (context, state) => const AddSemesterScreen(),
    ),

    GoRoute(
      path: '/edit-semester',
      builder: (context, state) {
        final semester = state.extra as Semester;
        return EditSemesterScreen(semester: semester);
      },
    ),

    GoRoute(
      path: '/edit-course',
      builder: (context, state) {
        final course = state.extra as Course;
        return EditCourseScreen(course: course);
      },
    ),

    GoRoute(
      path: '/add-course',
      builder: (context, state) => const AddCourseScreen(),
    ),

    GoRoute(
      path: '/settings',
      builder: (context, state) => const SettingsScreen(),
    ),

    if (kDebugMode)
      GoRoute(
        path: '/debug/notifications',
        builder: (context, state) => const DebugNotificationHarnessScreen(),
      ),
  ],
);
