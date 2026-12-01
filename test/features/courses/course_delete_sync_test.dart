import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:student_app_project/features/courses/data/data_sources/course_data_source.dart';

void main() {
  late Database database;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    database = await openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 1,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE courses (
              id INTEGER PRIMARY KEY,
              sync_id TEXT NOT NULL UNIQUE,
              semesterId INTEGER,
              code TEXT NOT NULL UNIQUE,
              name TEXT NOT NULL
            )
          ''');

          await db.execute('''
            CREATE TABLE schedules (
              id INTEGER PRIMARY KEY,
              courseId INTEGER,
              title TEXT NOT NULL,
              description TEXT,
              dayOfWeek INTEGER NOT NULL,
              startTime INTEGER NOT NULL,
              endTime INTEGER NOT NULL,
              location TEXT,
              type TEXT NOT NULL,
              sync_id TEXT NOT NULL UNIQUE,
              FOREIGN KEY (courseId) REFERENCES courses(id)
                ON DELETE SET NULL
            )
          ''');

          await db.execute('''
            CREATE TABLE sync_outbox (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              entity_type TEXT NOT NULL,
              sync_id TEXT NOT NULL,
              operation TEXT NOT NULL,
              payload TEXT,
              created_at TEXT NOT NULL,
              attempts INTEGER NOT NULL DEFAULT 0,
              last_error TEXT
            )
          ''');
        },
      ),
    );
  });

  tearDown(() async {
    await database.close();
  });

  test('course deletion queues schedule detachment before course deletion',
      () async {
    await database.insert('courses', {
      'id': 1,
      'sync_id': 'course-sync-id',
      'code': 'CSC101',
      'name': 'Introduction to Computing',
    });

    await database.insert('schedules', {
      'id': 10,
      'courseId': 1,
      'sync_id': 'schedule-sync-id',
      'title': 'CSC101 Lecture',
      'description': 'Monday lecture',
      'dayOfWeek': 1,
      'startTime': 540,
      'endTime': 600,
      'location': 'LT1',
      'type': 'lecture',
    });

    final dataSource = CourseDataSource(database: database);

    await dataSource.deleteCourse(1);

    final localSchedule = (await database.query('schedules')).single;
    expect(localSchedule['courseId'], isNull);

    final queued = await database.query(
      'sync_outbox',
      orderBy: 'id ASC',
    );

    expect(queued, hasLength(2));
    expect(queued[0]['entity_type'], 'schedule');
    expect(queued[0]['operation'], 'upsert');
    expect(queued[1]['entity_type'], 'course');
    expect(queued[1]['operation'], 'delete');

    final schedulePayload =
        jsonDecode(queued[0]['payload'] as String) as Map<String, dynamic>;

    expect(schedulePayload['sync_id'], 'schedule-sync-id');
    expect(schedulePayload['course_sync_id'], isNull);
    expect(schedulePayload['title'], 'CSC101 Lecture');
  });
}
