import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:student_app_project/core/sync/data/sync_processor.dart';
import 'package:student_app_project/features/courses/presentation/providers/course_provider.dart';

final syncProcessorProvider = FutureProvider<SyncProcessor>((ref) async {
  final databaseHelper = ref.watch(databaseHelperProvider);
  final database = await databaseHelper.database;

  const apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );

  final processor = SyncProcessor(
    database: database,
    baseUrl: apiBaseUrl,
  );

  ref.onDispose(processor.close);

  return processor;
});
