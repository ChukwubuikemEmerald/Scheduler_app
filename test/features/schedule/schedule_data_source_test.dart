import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:student_app_project/core/database/database_helper.dart';
import 'package:student_app_project/features/schedule/data/data_sources/schedule_datasource.dart';
import 'package:student_app_project/features/schedule/data/models/schedule.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late DatabaseHelper helper;
  late Database database;
  late ScheduleDataSource dataSource;
  late String databaseName;
  late int courseId;

  setUp(() async {
    databaseName =
        'schedule_data_source_${DateTime.now().microsecondsSinceEpoch}.db';
    await databaseFactory.deleteDatabase(databaseName);
    helper = DatabaseHelper(databaseName: databaseName);
    database = await helper.database;
    courseId = await database.insert('courses', {
      'sync_id': 'course-sync',
      'code': 'CSC101',
      'name': 'Computing',
    });
    dataSource = ScheduleDataSource(database);
  });

  tearDown(() async {
    await helper.close();
    await databaseFactory.deleteDatabase(databaseName);
  });

  test(
    'persists schedule CRUD, course relationship, and sync payloads',
    () async {
      final schedule = Schedule(
        syncId: 'schedule-sync',
        courseId: courseId,
        title: 'Lecture',
        description: 'Introduction',
        dayOfWeek: 1,
        startTime: 540,
        endTime: 600,
        location: 'Room 1',
        type: ScheduleType.lecture,
      );
      final scheduleId = await dataSource.insertSchedule(schedule);

      expect(
        (await dataSource.getScheduleById(scheduleId))?.courseId,
        courseId,
      );
      expect((await dataSource.getSchedules()).single.syncId, 'schedule-sync');

      final updated = Schedule(
        id: scheduleId,
        syncId: 'replacement-sync-must-not-be-used',
        courseId: courseId,
        title: 'Updated Lecture',
        description: 'Updated details',
        dayOfWeek: 2,
        startTime: 600,
        endTime: 660,
        location: 'Room 2',
        type: ScheduleType.lab,
      );
      expect(await dataSource.updateSchedule(updated), 1);

      final stored = (await dataSource.getScheduleById(scheduleId))!;
      expect(stored.title, 'Updated Lecture');
      expect(stored.syncId, 'schedule-sync');

      final queued = (await database.query('sync_outbox')).single;
      expect(queued['entity_type'], 'schedule');
      expect(queued['sync_id'], 'schedule-sync');
      expect(queued['operation'], 'upsert');
      expect(jsonDecode(queued['payload'] as String), {
        'sync_id': 'schedule-sync',
        'course_sync_id': 'course-sync',
        'title': 'Updated Lecture',
        'description': 'Updated details',
        'day_of_week': 2,
        'start_time': 600,
        'end_time': 660,
        'location': 'Room 2',
        'type': 'lab',
      });

      expect(await dataSource.deleteSchedule(scheduleId), 1);
      expect(await dataSource.getScheduleById(scheduleId), isNull);
      final deleteEntry = (await database.query('sync_outbox')).single;
      expect(deleteEntry['operation'], 'delete');
      expect(deleteEntry['payload'], isNull);
      expect(await dataSource.deleteSchedule(999), 0);
    },
  );

  test(
    'invalid course relationships and missing updates do not persist',
    () async {
      final invalidSchedule = Schedule(
        courseId: 999,
        title: 'Invalid relationship',
        dayOfWeek: 3,
        startTime: 600,
        endTime: 660,
        type: ScheduleType.study,
      );

      await expectLater(
        dataSource.insertSchedule(invalidSchedule),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        dataSource.updateSchedule(
          Schedule(
            id: 999,
            title: 'Missing schedule',
            dayOfWeek: 3,
            startTime: 600,
            endTime: 660,
            type: ScheduleType.study,
          ),
        ),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        dataSource.updateSchedule(
          Schedule(
            title: 'No ID',
            dayOfWeek: 3,
            startTime: 600,
            endTime: 660,
            type: ScheduleType.study,
          ),
        ),
        throwsA(isA<ArgumentError>()),
      );
      expect(await dataSource.getSchedules(), isEmpty);
      expect(await database.query('sync_outbox'), isEmpty);
    },
  );
}
