import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:student_app_project/core/database/database_helper.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('migrates duplicate course codes', () async {
    await deleteDatabase('migration_test.db');

    final database = await openDatabase(
      'migration_test.db',
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
        CREATE TABLE courses(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          code TEXT NOT NULL,
          name TEXT NOT NULL
        )
      ''');
      },
    );

    await database.insert('courses', {
      'code': 'CSC101',
      'name': 'Introduction to Computing',
    });

    await database.insert('courses', {
      'code': 'CSC101',
      'name': 'Computer Fundamentals',
    });

    await database.close();

    // Next step: reopen as version 2.

    final helper = DatabaseHelper(databaseName: 'migration_test.db');

    final migratedDatabase = await helper.database;

    final courses = await migratedDatabase.query('courses');

    expect(courses, hasLength(1));
    expect(courses.first['code'], 'CSC101');
    expect(courses.first['name'], 'Introduction to Computing');

    //Verifing version 2 constraints
    await expectLater(
      migratedDatabase.insert('courses', {
        'code': 'CSC101',
        'name': 'Another CSC101',
      }),
      throwsA(isA<DatabaseException>()),
    );
  });

  test('creates the complete initial schema with its constraints', () async {
    const databaseName = 'fresh_schema_test.db';
    await databaseFactory.deleteDatabase(databaseName);
    final helper = DatabaseHelper(databaseName: databaseName);
    final db = await helper.database;

    expect(await db.getVersion(), 12);
    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    expect(
      tables.map((row) => row['name']),
      containsAll([
        'semesters',
        'courses',
        'schedules',
        'sync_metadata',
        'sync_outbox',
        'tasks',
        'task_reminder_occurrences',
        'pending_notification_cancellations',
      ]),
    );

    final semesterId = await db.insert('semesters', {
      'sync_id': 'fresh-semester',
      'name': 'Autumn 2026',
      'startDate': '2026-09-01',
      'endDate': '2026-12-20',
    });
    final courseId = await db.insert('courses', {
      'sync_id': 'fresh-course',
      'semesterId': semesterId,
      'code': 'CSC101',
      'name': 'Computing',
    });

    Future<int> insertSchedule({
      required String syncId,
      int startTime = 540,
      int endTime = 600,
    }) {
      return db.insert('schedules', {
        'courseId': courseId,
        'sync_id': syncId,
        'title': 'Constraint check',
        'dayOfWeek': 1,
        'startTime': startTime,
        'endTime': endTime,
        'type': 'lecture',
      });
    }

    await expectLater(
      insertSchedule(syncId: 'negative-start', startTime: -1),
      throwsA(isA<DatabaseException>()),
    );
    await expectLater(
      insertSchedule(syncId: 'large-start', startTime: 1440),
      throwsA(isA<DatabaseException>()),
    );
    await expectLater(
      insertSchedule(syncId: 'zero-end', endTime: 0),
      throwsA(isA<DatabaseException>()),
    );
    await expectLater(
      insertSchedule(syncId: 'large-end', endTime: 1441),
      throwsA(isA<DatabaseException>()),
    );
    await expectLater(
      insertSchedule(syncId: 'end-before-start', startTime: 601, endTime: 600),
      throwsA(isA<DatabaseException>()),
    );
    await expectLater(
      insertSchedule(syncId: 'end-equals-start', startTime: 600, endTime: 600),
      throwsA(isA<DatabaseException>()),
    );
    await expectLater(
      db.insert('schedules', {
        'courseId': courseId,
        'sync_id': 'invalid-day',
        'title': 'Invalid day',
        'dayOfWeek': 8,
        'startTime': 540,
        'endTime': 600,
        'type': 'lecture',
      }),
      throwsA(isA<DatabaseException>()),
    );
    await expectLater(
      db.insert('schedules', {
        'courseId': 999,
        'sync_id': 'invalid-course',
        'title': 'Invalid course',
        'dayOfWeek': 1,
        'startTime': 540,
        'endTime': 600,
        'type': 'lecture',
      }),
      throwsA(isA<DatabaseException>()),
    );

    await helper.close();
    await databaseFactory.deleteDatabase(databaseName);
  });

  test('upgrades v9 to v12 and preserves existing data', () async {
    const databaseName = 'v9_to_v12_test.db';
    await databaseFactory.deleteDatabase(databaseName);

    final db = await databaseFactory.openDatabase(
      databaseName,
      options: OpenDatabaseOptions(
        version: 9,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE semesters(
                id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL UNIQUE,
              startDate TEXT NOT NULL,
              endDate TEXT NOT NULL,
                sync_id TEXT
            )
          ''');
          await db.execute('''
            CREATE TABLE courses(
                id INTEGER PRIMARY KEY AUTOINCREMENT,
              semesterId INTEGER,
                code TEXT NOT NULL UNIQUE,
                name TEXT NOT NULL,
                sync_id TEXT,
                FOREIGN KEY (semesterId) REFERENCES semesters(id)
            )
          ''');
          await db.execute('''
            CREATE TABLE schedules(
                id INTEGER PRIMARY KEY AUTOINCREMENT,
              courseId INTEGER,
              title TEXT NOT NULL,
              description TEXT,
              dayOfWeek INTEGER NOT NULL,
              startTime INTEGER NOT NULL,
              endTime INTEGER NOT NULL,
              location TEXT,
              type TEXT NOT NULL,
              sync_id TEXT,
              FOREIGN KEY (courseId) REFERENCES courses(id)
                ON DELETE SET NULL,
              CHECK (dayOfWeek BETWEEN 1 AND 7),
              CHECK (startTime BETWEEN 0 AND 1439),
              CHECK (endTime BETWEEN 1 AND 1440),
              CHECK (endTime > startTime)
            )
          ''');
          await db.execute('''
            CREATE UNIQUE INDEX courses_sync_id_unique
            ON courses(sync_id)
          ''');
          await db.execute('''
            CREATE UNIQUE INDEX semesters_sync_id_unique
            ON semesters(sync_id)
          ''');
          await db.execute('''
            CREATE UNIQUE INDEX schedules_sync_id_unique
            ON schedules(sync_id)
          ''');
          await db.execute('''
            CREATE TABLE sync_outbox(
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              entity_type TEXT NOT NULL
                CHECK (entity_type IN ('semester', 'course', 'schedule')),
              sync_id TEXT NOT NULL,
              operation TEXT NOT NULL
                CHECK (operation IN ('upsert', 'delete')),
              payload TEXT,
              created_at TEXT NOT NULL,
              attempts INTEGER NOT NULL DEFAULT 0,
              last_error TEXT
            )
          ''');
        },
      ),
    );

    final expectedColumns = <String, List<List<Object?>>>{
      'semesters': [
        ['id', 'INTEGER', 0, 1, null],
        ['name', 'TEXT', 1, 0, null],
        ['startDate', 'TEXT', 1, 0, null],
        ['endDate', 'TEXT', 1, 0, null],
        ['sync_id', 'TEXT', 0, 0, null],
      ],
      'courses': [
        ['id', 'INTEGER', 0, 1, null],
        ['semesterId', 'INTEGER', 0, 0, null],
        ['code', 'TEXT', 1, 0, null],
        ['name', 'TEXT', 1, 0, null],
        ['sync_id', 'TEXT', 0, 0, null],
      ],
      'schedules': [
        ['id', 'INTEGER', 0, 1, null],
        ['courseId', 'INTEGER', 0, 0, null],
        ['title', 'TEXT', 1, 0, null],
        ['description', 'TEXT', 0, 0, null],
        ['dayOfWeek', 'INTEGER', 1, 0, null],
        ['startTime', 'INTEGER', 1, 0, null],
        ['endTime', 'INTEGER', 1, 0, null],
        ['location', 'TEXT', 0, 0, null],
        ['type', 'TEXT', 1, 0, null],
        ['sync_id', 'TEXT', 0, 0, null],
      ],
      'sync_outbox': [
        ['id', 'INTEGER', 0, 1, null],
        ['entity_type', 'TEXT', 1, 0, null],
        ['sync_id', 'TEXT', 1, 0, null],
        ['operation', 'TEXT', 1, 0, null],
        ['payload', 'TEXT', 0, 0, null],
        ['created_at', 'TEXT', 1, 0, null],
        ['attempts', 'INTEGER', 1, 0, '0'],
        ['last_error', 'TEXT', 0, 0, null],
      ],
    };
    for (final entry in expectedColumns.entries) {
      final columns = await db.rawQuery("PRAGMA table_info('${entry.key}')");
      expect(
        columns
            .map(
              (column) => [
                column['name'],
                column['type'],
                column['notnull'],
                column['pk'],
                column['dflt_value'],
              ],
            )
            .toList(),
        entry.value,
        reason: '${entry.key} columns match the production v9 migration schema',
      );
    }

    final expectedUniqueColumns = <String, List<String>>{
      'semesters': ['name', 'sync_id'],
      'courses': ['code', 'sync_id'],
      'schedules': ['sync_id'],
    };
    for (final entry in expectedUniqueColumns.entries) {
      final indexes = await db.rawQuery("PRAGMA index_list('${entry.key}')");
      final syncIdIndex = indexes.singleWhere(
        (index) => index['name'] == '${entry.key}_sync_id_unique',
      );
      expect(syncIdIndex['unique'], 1);
      final indexedColumn = await db.rawQuery(
        "PRAGMA index_info('${syncIdIndex['name']}')",
      );
      expect(indexedColumn.single['name'], 'sync_id');
      final uniqueColumns = <String>[];
      for (final index in indexes.where((index) => index['unique'] == 1)) {
        final indexName = index['name'] as String;
        final indexInfo = await db.rawQuery("PRAGMA index_info('$indexName')");
        if (indexInfo.length == 1) {
          uniqueColumns.add(indexInfo.single['name'] as String);
        }
      }
      expect(
        uniqueColumns.toSet(),
        entry.value.toSet(),
        reason: '${entry.key} unique columns match migrations through v8',
      );
    }
    final courseForeignKey = (await db.rawQuery(
      "PRAGMA foreign_key_list('courses')",
    )).single;
    expect(courseForeignKey['table'], 'semesters');
    expect(courseForeignKey['from'], 'semesterId');
    expect(courseForeignKey['to'], 'id');
    expect(courseForeignKey['on_delete'], 'NO ACTION');
    final scheduleForeignKey = (await db.rawQuery(
      "PRAGMA foreign_key_list('schedules')",
    )).single;
    expect(scheduleForeignKey['table'], 'courses');
    expect(scheduleForeignKey['from'], 'courseId');
    expect(scheduleForeignKey['to'], 'id');
    expect(scheduleForeignKey['on_delete'], 'SET NULL');
    final scheduleDefinition =
        (await db.rawQuery('''
      SELECT sql FROM sqlite_master
      WHERE type = 'table' AND name = 'schedules'
    ''')).single['sql']
            as String;
    expect(scheduleDefinition, contains('dayOfWeek BETWEEN 1 AND 7'));
    expect(scheduleDefinition, contains('startTime BETWEEN 0 AND 1439'));
    expect(scheduleDefinition, contains('endTime BETWEEN 1 AND 1440'));
    expect(scheduleDefinition, contains('endTime > startTime'));
    expect(
      scheduleDefinition,
      contains('id INTEGER PRIMARY KEY AUTOINCREMENT'),
    );
    final semesterDefinition =
        (await db.rawQuery('''
      SELECT sql FROM sqlite_master
      WHERE type = 'table' AND name = 'semesters'
    ''')).single['sql']
            as String;
    expect(
      semesterDefinition,
      contains('id INTEGER PRIMARY KEY AUTOINCREMENT'),
    );
    expect(semesterDefinition, contains('name TEXT NOT NULL UNIQUE'));
    final courseDefinition =
        (await db.rawQuery('''
      SELECT sql FROM sqlite_master
      WHERE type = 'table' AND name = 'courses'
    ''')).single['sql']
            as String;
    expect(courseDefinition, contains('id INTEGER PRIMARY KEY AUTOINCREMENT'));
    expect(courseDefinition, contains('code TEXT NOT NULL UNIQUE'));
    final outboxDefinition =
        (await db.rawQuery('''
      SELECT sql FROM sqlite_master
      WHERE type = 'table' AND name = 'sync_outbox'
    ''')).single['sql']
            as String;
    expect(
      outboxDefinition,
      contains("entity_type IN ('semester', 'course', 'schedule')"),
    );
    expect(outboxDefinition, contains("operation IN ('upsert', 'delete')"));
    expect(outboxDefinition, contains('id INTEGER PRIMARY KEY AUTOINCREMENT'));
    expect(outboxDefinition, contains('attempts INTEGER NOT NULL DEFAULT 0'));
    expect(
      await db.rawQuery("PRAGMA table_info('sync_metadata')"),
      isEmpty,
      reason: 'sync_metadata is introduced only by the v10 migration',
    );

    await db.insert('semesters', {
      'id': 7,
      'sync_id': 'semester-v9',
      'name': 'Autumn 2026',
      'startDate': '2026-09-01',
      'endDate': '2026-12-20',
    });
    await db.insert('courses', {
      'id': 8,
      'sync_id': 'course-v9',
      'semesterId': 7,
      'code': 'CSC101',
      'name': 'Computing',
    });
    await db.insert('schedules', {
      'id': 9,
      'courseId': 8,
      'sync_id': 'schedule-v9',
      'title': 'Lecture',
      'description': 'Introduction',
      'dayOfWeek': 1,
      'startTime': 540,
      'endTime': 600,
      'location': 'Room 1',
      'type': 'lecture',
    });
    await db.insert('sync_outbox', {
      'entity_type': 'course',
      'sync_id': 'course-v9',
      'operation': 'upsert',
      'payload': '{"code":"CSC101"}',
      'created_at': '2026-01-01T00:00:00.000Z',
    });
    await db.close();

    final helper = DatabaseHelper(databaseName: databaseName);
    final migratedDb = await helper.database;
    expect(await migratedDb.getVersion(), 12);
    expect(
      (await migratedDb.query('semesters')).single['sync_id'],
      'semester-v9',
    );
    expect((await migratedDb.query('courses')).single['semesterId'], 7);
    expect((await migratedDb.query('schedules')).single['courseId'], 8);
    expect(
      (await migratedDb.query('schedules')).single['sync_id'],
      'schedule-v9',
    );
    final outbox = (await migratedDb.query('sync_outbox')).single;
    expect(outbox['sync_id'], 'course-v9');
    expect(outbox['payload'], '{"code":"CSC101"}');

    await migratedDb.insert('sync_metadata', {
      'key': 'migration-check',
      'value': 'done',
    });
    expect(await migratedDb.query('sync_metadata'), hasLength(1));

    await helper.close();
    await databaseFactory.deleteDatabase(databaseName);
  });

  test('migrates v3 database to v4 and preserves courses', () async {
    const databaseName = 'v3_to_v4_test.db';

    // Start with a completely clean test database.
    await databaseFactory.deleteDatabase(databaseName);

    // ------------------------------------------------------------
    // Create a VERSION 3 database manually.
    // ------------------------------------------------------------
    final db = await databaseFactory.openDatabase(
      databaseName,
      options: OpenDatabaseOptions(
        version: 3,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE courses(
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              code TEXT NOT NULL UNIQUE,
              name TEXT NOT NULL
            )
          ''');
        },
      ),
    );

    // Insert legacy courses.
    final cscId = await db.insert('courses', {
      'code': 'CSC101',
      'name': 'Programming',
    });

    final matId = await db.insert('courses', {
      'code': 'MAT101',
      'name': 'Mathematics',
    });

    await db.close();

    // ------------------------------------------------------------
    // Open the SAME database using our production DatabaseHelper.
    // DatabaseHelper is now version 4, so v3 -> v4 migration runs.
    // ------------------------------------------------------------
    final helper = DatabaseHelper(databaseName: databaseName);

    final migratedDb = await helper.database;

    // ------------------------------------------------------------
    // TEST 1: Existing courses survived the migration.
    // ------------------------------------------------------------
    final courses = await migratedDb.query('courses', orderBy: 'id ASC');

    expect(courses, hasLength(2));

    expect(courses[0]['id'], cscId);
    expect(courses[0]['code'], 'CSC101');
    expect(courses[0]['name'], 'Programming');

    expect(courses[1]['id'], matId);
    expect(courses[1]['code'], 'MAT101');
    expect(courses[1]['name'], 'Mathematics');

    // Existing courses don't know their semester yet.
    expect(courses[0]['semesterId'], isNull);
    expect(courses[1]['semesterId'], isNull);

    // ------------------------------------------------------------
    // TEST 2: The semesters table exists.
    // ------------------------------------------------------------
    final semesterTable = await migratedDb.rawQuery('''
      SELECT name
      FROM sqlite_master
      WHERE type = 'table'
      AND name = 'semesters'
    ''');

    expect(semesterTable, hasLength(1));

    // ------------------------------------------------------------
    // TEST 3: We can create a semester.
    // ------------------------------------------------------------
    final semesterId = await migratedDb.insert('semesters', {
      'name': '2026 First Semester',
      'startDate': '2026-01-01',
      'endDate': '2026-06-30',
    });

    expect(semesterId, greaterThan(0));

    // ------------------------------------------------------------
    // TEST 4: We can assign an existing course to that semester.
    // ------------------------------------------------------------
    await migratedDb.update(
      'courses',
      {'semesterId': semesterId},
      where: 'id = ?',
      whereArgs: [cscId],
    );

    final updatedCourse = await migratedDb.query(
      'courses',
      where: 'id = ?',
      whereArgs: [cscId],
    );

    expect(updatedCourse.first['semesterId'], semesterId);

    // ------------------------------------------------------------
    // TEST 5: Foreign-key constraint works.
    //
    // Semester 999 does not exist, so this should fail.
    // ------------------------------------------------------------
    await expectLater(
      migratedDb.insert('courses', {
        'semesterId': 999,
        'code': 'CSC999',
        'name': 'Invalid Course',
      }),
      throwsA(isA<DatabaseException>()),
    );

    // Clean up.
    await helper.close();
    await databaseFactory.deleteDatabase(databaseName);
  });

  test('migrates a same-day v5 schedule', () async {
    final schedules = await _migrateV5Schedule(
      'v5_same_day_test.db',
      DateTime(2026, 1, 5, 9, 15),
      DateTime(2026, 1, 5, 10, 45),
    );

    expect(schedules, hasLength(1));
    expect(schedules.single['id'], 42);
    expect(schedules.single['dayOfWeek'], DateTime.monday);
    expect(schedules.single['startTime'], 555);
    expect(schedules.single['endTime'], 645);
    _expectPreservedScheduleFields(schedules);
  });

  test('splits an overnight v5 schedule across two days', () async {
    final schedules = await _migrateV5Schedule(
      'v5_overnight_test.db',
      DateTime(2026, 1, 5, 22),
      DateTime(2026, 1, 6, 2),
    );

    expect(schedules, hasLength(2));
    expect(schedules[0]['id'], 42);
    expect(schedules[0]['dayOfWeek'], DateTime.monday);
    expect(schedules[0]['startTime'], 1320);
    expect(schedules[0]['endTime'], 1440);
    expect(schedules[1]['id'], isNot(42));
    expect(schedules[1]['dayOfWeek'], DateTime.tuesday);
    expect(schedules[1]['startTime'], 0);
    expect(schedules[1]['endTime'], 120);
    _expectPreservedScheduleFields(schedules);
  });

  test('splits a Sunday v5 schedule into Monday', () async {
    final schedules = await _migrateV5Schedule(
      'v5_sunday_overnight_test.db',
      DateTime(2026, 1, 4, 22),
      DateTime(2026, 1, 5, 2),
    );

    expect(schedules, hasLength(2));
    expect(schedules[0]['dayOfWeek'], DateTime.sunday);
    expect(schedules[0]['startTime'], 1320);
    expect(schedules[0]['endTime'], 1440);
    expect(schedules[1]['dayOfWeek'], DateTime.monday);
    expect(schedules[1]['startTime'], 0);
    expect(schedules[1]['endTime'], 120);
    _expectPreservedScheduleFields(schedules);
  });

  test(
    'does not create an empty segment when schedule ends at midnight',
    () async {
      final schedules = await _migrateV5Schedule(
        'v5_midnight_end_test.db',
        DateTime(2026, 1, 5, 22),
        DateTime(2026, 1, 6),
      );

      expect(schedules, hasLength(1));
      expect(schedules.single['id'], 42);
      expect(schedules.single['dayOfWeek'], DateTime.monday);
      expect(schedules.single['startTime'], 1320);
      expect(schedules.single['endTime'], 1440);
      _expectPreservedScheduleFields(schedules);
    },
  );

  test('splits a v5 schedule spanning multiple days', () async {
    final schedules = await _migrateV5Schedule(
      'v5_multi_day_test.db',
      DateTime(2026, 1, 5, 22),
      DateTime(2026, 1, 8, 2),
    );

    expect(schedules, hasLength(4));
    expect(schedules.map((schedule) => schedule['dayOfWeek']), [
      DateTime.monday,
      DateTime.tuesday,
      DateTime.wednesday,
      DateTime.thursday,
    ]);
    expect(
      schedules.map((schedule) => [schedule['startTime'], schedule['endTime']]),
      [
        [1320, 1440],
        [0, 1440],
        [0, 1440],
        [0, 120],
      ],
    );
    expect(schedules.first['id'], 42);
    expect(
      schedules.skip(1).map((schedule) => schedule['id']).toSet(),
      hasLength(3),
    );
    _expectPreservedScheduleFields(schedules);
  });
}

Future<List<Map<String, Object?>>> _migrateV5Schedule(
  String databaseName,
  DateTime start,
  DateTime end,
) async {
  await databaseFactory.deleteDatabase(databaseName);

  final db = await databaseFactory.openDatabase(
    databaseName,
    options: OpenDatabaseOptions(
      version: 5,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE semesters(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL UNIQUE,
            startDate TEXT NOT NULL,
            endDate TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE courses(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            semesterId INTEGER,
            code TEXT NOT NULL UNIQUE,
            name TEXT NOT NULL,
            FOREIGN KEY (semesterId) REFERENCES semesters(id)
          )
        ''');
        await db.execute('''
          CREATE TABLE schedules(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            courseId INTEGER,
            title TEXT NOT NULL,
            description TEXT,
            startTime INTEGER NOT NULL,
            endTime INTEGER NOT NULL,
            location TEXT,
            type TEXT NOT NULL,
            FOREIGN KEY (courseId) REFERENCES courses(id)
              ON DELETE SET NULL,
            CHECK (endTime > startTime)
          )
        ''');
      },
    ),
  );

  await db.insert('schedules', {
    'id': 42,
    'courseId': null,
    'title': 'Legacy class',
    'description': 'Migration regression',
    'startTime': start.millisecondsSinceEpoch,
    'endTime': end.millisecondsSinceEpoch,
    'location': 'Room 12',
    'type': 'lecture',
  });
  await db.close();

  final helper = DatabaseHelper(databaseName: databaseName);
  final migratedDb = await helper.database;
  final schedules = await migratedDb.query('schedules', orderBy: 'id ASC');

  for (final schedule in schedules) {
    expect(schedule['dayOfWeek'], inInclusiveRange(1, 7));
    expect(schedule['startTime'], inInclusiveRange(0, 1439));
    expect(schedule['endTime'], inInclusiveRange(1, 1440));
    expect(schedule['endTime'], greaterThan(schedule['startTime'] as int));
  }

  expect(migratedDb.getVersion(), completion(12));
  await helper.close();
  await databaseFactory.deleteDatabase(databaseName);
  return schedules;
}

void _expectPreservedScheduleFields(List<Map<String, Object?>> schedules) {
  for (final schedule in schedules) {
    expect(schedule['courseId'], isNull);
    expect(schedule['title'], 'Legacy class');
    expect(schedule['description'], 'Migration regression');
    expect(schedule['location'], 'Room 12');
    expect(schedule['type'], 'lecture');
    expect(schedule['sync_id'], isNotNull);
  }
}
