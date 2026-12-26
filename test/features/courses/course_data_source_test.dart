import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:student_app_project/core/database/database_helper.dart';
import 'package:student_app_project/features/courses/data/data_sources/course_data_source.dart';
import 'package:student_app_project/features/courses/data/model/course.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late DatabaseHelper helper;
  late Database database;
  late CourseDataSource dataSource;
  late String databaseName;

  setUp(() async {
    databaseName =
        'course_data_source_${DateTime.now().microsecondsSinceEpoch}.db';
    await databaseFactory.deleteDatabase(databaseName);
    helper = DatabaseHelper(databaseName: databaseName);
    database = await helper.database;
    dataSource = CourseDataSource(database: database);
  });

  tearDown(() async {
    await helper.close();
    await databaseFactory.deleteDatabase(databaseName);
  });

  test(
    'persists course CRUD, semester relationship, and latest outbox state',
    () async {
      final semesterId = await database.insert('semesters', {
        'sync_id': 'semester-sync',
        'name': 'Autumn 2026',
        'startDate': '2026-09-01',
        'endDate': '2026-12-20',
      });

      final course = Course(
        syncId: 'course-sync',
        semesterId: semesterId,
        code: 'CSC101',
        name: 'Computing',
      );
      final courseId = await dataSource.insertCourse(course);

      final inserted = await dataSource.getCourse(courseId);
      expect(inserted.semesterId, semesterId);
      expect(inserted.syncId, 'course-sync');
      expect((await dataSource.getCourses()).single.name, 'Computing');

      final updated = Course(
        id: courseId,
        syncId: 'replacement-sync-must-not-be-used',
        semesterId: semesterId,
        code: 'CSC102',
        name: 'Advanced Computing',
      );
      await dataSource.updateCourse(updated);

      final stored = await dataSource.getCourse(courseId);
      expect(stored.code, 'CSC102');
      expect(stored.name, 'Advanced Computing');
      expect(stored.syncId, 'course-sync');

      final queued = await database.query('sync_outbox');
      expect(queued, hasLength(1));
      expect(queued.single['entity_type'], 'course');
      expect(queued.single['sync_id'], 'course-sync');
      expect(queued.single['operation'], 'upsert');
      expect(jsonDecode(queued.single['payload'] as String), {
        'sync_id': 'course-sync',
        'code': 'CSC102',
        'name': 'Advanced Computing',
        'semester_sync_id': 'semester-sync',
      });

      await dataSource.deleteCourse(courseId);
      expect(await dataSource.getCourses(), isEmpty);
      final deleteEntry = (await database.query('sync_outbox')).single;
      expect(deleteEntry['operation'], 'delete');
      expect(deleteEntry['sync_id'], 'course-sync');
      expect(deleteEntry['payload'], isNull);
    },
  );

  test(
    'rejects missing relationships and missing course updates atomically',
    () async {
      await expectLater(
        dataSource.insertCourse(
          Course(semesterId: 999, code: 'CSC999', name: 'Invalid relationship'),
        ),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        dataSource.updateCourse(
          Course(id: 999, code: 'CSC999', name: 'Missing course'),
        ),
        throwsA(isA<StateError>()),
      );
      await expectLater(dataSource.getCourse(999), throwsA(isA<Exception>()));
      expect(await database.query('courses'), isEmpty);
      expect(await database.query('sync_outbox'), isEmpty);
    },
  );
}
