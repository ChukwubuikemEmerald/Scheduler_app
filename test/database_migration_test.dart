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
    expect(
      () => migratedDatabase.insert('courses', {
        'code': 'CSC101',
        'name': 'Another CSC101',
      }),
      throwsA(isA<DatabaseException>()),
    );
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
    expect(
      () => migratedDb.insert('courses', {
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

  expect(migratedDb.getVersion(), completion(10));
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
