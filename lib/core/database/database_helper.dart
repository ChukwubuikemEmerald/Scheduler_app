import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

class DatabaseHelper {
  final String databaseName;

  DatabaseHelper({this.databaseName = 'courses.db'});

  Future<Database>? _database;

  Future<Database> get database {
    _database ??= _initDatabase();
    return _database!;
  }

  Future<Database> _initDatabase() async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, databaseName);

    return openDatabase(
      path,
      version: 10,

      // Enable foreign-key enforcement.
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },

      // Fresh installation.
      onCreate: (db, version) async {
        await db.execute('''
         CREATE TABLE semesters (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL UNIQUE,
        startDate TEXT NOT NULL,
        endDate TEXT NOT NULL,
        sync_id TEXT NOT NULL UNIQUE
)
        ''');

        await db.execute('''
          CREATE TABLE courses(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            sync_id TEXT NOT NULL UNIQUE,
            semesterId INTEGER,
            code TEXT NOT NULL UNIQUE,
            name TEXT NOT NULL,
            FOREIGN KEY (semesterId) REFERENCES semesters(id)
          )
        ''');

        await db.execute('''
CREATE TABLE schedules (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  courseId INTEGER,
  title TEXT NOT NULL,
  description TEXT,
  dayOfWeek INTEGER NOT NULL,
  startTime INTEGER NOT NULL,
  endTime INTEGER NOT NULL,
  location TEXT,
  type TEXT NOT NULL,
  sync_id TEXT NOT NULL UNIQUE,

  FOREIGN KEY (courseId)
    REFERENCES courses(id)
    ON DELETE SET NULL,

  CHECK (dayOfWeek BETWEEN 1 AND 7),
  CHECK (startTime BETWEEN 0 AND 1439),
  CHECK (endTime BETWEEN 1 AND 1440),
  CHECK (endTime > startTime)
)
''');
        await db.execute('''
  CREATE TABLE sync_metadata (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
  )
''');

        await _createSyncOutbox(db);
      },

      // Existing database upgrades.
      onUpgrade: (db, oldVersion, newVersion) async {
        // ----------------------------------------------------------
        // VERSION 3 MIGRATION
        // Introduced UNIQUE(code) and cleaned duplicate courses.
        // ----------------------------------------------------------

        if (oldVersion < 3) {
          final duplicateCodes = await db.rawQuery('''
            SELECT code
            FROM courses
            GROUP BY code
            HAVING COUNT(*) > 1
          ''');

          for (final row in duplicateCodes) {
            final code = row['code'] as String;

            final result = await db.rawQuery(
              '''
              SELECT MIN(id) AS min_id
              FROM courses
              WHERE code = ?
              ''',
              [code],
            );

            final minId = result.first['min_id'] as int;

            await db.delete(
              'courses',
              where: 'code = ? AND id != ?',
              whereArgs: [code, minId],
            );
          }

          await db.execute('''
            CREATE TABLE courses_new(
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              code TEXT NOT NULL UNIQUE,
              name TEXT NOT NULL
            )
          ''');

          await db.execute('''
            INSERT INTO courses_new (id, code, name)
            SELECT id, code, name
            FROM courses
          ''');

          await db.execute('DROP TABLE courses');

          await db.execute('''
            ALTER TABLE courses_new
            RENAME TO courses
          ''');
        }

        // ----------------------------------------------------------
        // VERSION 4 MIGRATION
        // Introduced semesters and Course -> Semester relationship.
        // ----------------------------------------------------------

        if (oldVersion < 4) {
          // 1. Create the table that Course will reference.
          await db.execute('''
            CREATE TABLE semesters(
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL UNIQUE,
              startDate TEXT NOT NULL,
              endDate TEXT NOT NULL
            )
          ''');

          // 2. Create the new Course schema.
          //
          // semesterId is intentionally nullable during migration
          // because existing courses don't have semester information.
          await db.execute('''
            CREATE TABLE courses_new(
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              semesterId INTEGER,
              code TEXT NOT NULL UNIQUE,
              name TEXT NOT NULL,
              FOREIGN KEY (semesterId) REFERENCES semesters(id)
            )
          ''');

          // 3. Preserve existing courses.
          //
          // Existing courses receive NULL for semesterId.
          await db.execute('''
            INSERT INTO courses_new (
              id,
              semesterId,
              code,
              name
            )
            SELECT
              id,
              NULL,
              code,
              name
            FROM courses
          ''');

          // 4. Remove the old Course table.
          await db.execute('DROP TABLE courses');

          // 5. Replace it with the new schema.
          await db.execute('''
            ALTER TABLE courses_new
            RENAME TO courses
          ''');
        }
        if (oldVersion < 5) {
          // Schedule migration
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
        }
        if (oldVersion < 6) {
          final oldSchedules = await db.query('schedules');

          await db.execute('ALTER TABLE schedules RENAME TO schedules_old');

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

      FOREIGN KEY (courseId)
        REFERENCES courses(id)
        ON DELETE SET NULL,

      CHECK (dayOfWeek BETWEEN 1 AND 7),
      CHECK (startTime BETWEEN 0 AND 1439),
      CHECK (endTime BETWEEN 1 AND 1440),
      CHECK (endTime > startTime)
    )
  ''');

          for (final row in oldSchedules) {
            var segmentStart = DateTime.fromMillisecondsSinceEpoch(
              row['startTime'] as int,
            );

            final end = DateTime.fromMillisecondsSinceEpoch(
              row['endTime'] as int,
            );

            var isFirstSegment = true;

            while (segmentStart.isBefore(end)) {
              final nextMidnight = DateTime(
                segmentStart.year,
                segmentStart.month,
                segmentStart.day + 1,
              );
              final segmentEnd = end.isBefore(nextMidnight)
                  ? end
                  : nextMidnight;
              final startMinutes = segmentStart.hour * 60 + segmentStart.minute;
              final endMinutes = segmentEnd.isAtSameMomentAs(nextMidnight)
                  ? 1440
                  : segmentEnd.hour * 60 + segmentEnd.minute;
              final schedule = <String, Object?>{
                'courseId': row['courseId'],
                'title': row['title'],
                'description': row['description'],
                'dayOfWeek': segmentStart.weekday,
                'startTime': startMinutes,
                'endTime': endMinutes,
                'location': row['location'],
                'type': row['type'],
              };

              if (isFirstSegment) {
                schedule['id'] = row['id'];
                isFirstSegment = false;
              }

              await db.insert('schedules', schedule);
              segmentStart = segmentEnd;
            }
          }

          await db.execute('DROP TABLE schedules_old');
        }

        //VERSION 7 DATABASE MIGRATION

        if (oldVersion < 7) {
          await db.execute('ALTER TABLE courses ADD COLUMN sync_id TEXT');

          final uuid = Uuid();

          final courses = await db.query('courses');

          for (final course in courses) {
            await db.update(
              'courses',
              {'sync_id': uuid.v4()},
              where: 'id = ?',
              whereArgs: [course['id']],
            );
          }
        }
        // VERSION 8 MIGRATION
        // Add sync IDs to semesters and schedules.
        // Ensure all three tables have unique sync IDs.

        if (oldVersion < 8) {
          await db.execute('ALTER TABLE semesters ADD COLUMN sync_id TEXT');

          await db.execute('ALTER TABLE schedules ADD COLUMN sync_id TEXT');

          final uuid = Uuid();

          // Backfill existing semesters.
          final semesters = await db.query('semesters');

          for (final semester in semesters) {
            await db.update(
              'semesters',
              {'sync_id': uuid.v4()},
              where: 'id = ?',
              whereArgs: [semester['id']],
            );
          }

          // Backfill existing schedules.
          final schedules = await db.query('schedules');

          for (final schedule in schedules) {
            await db.update(
              'schedules',
              {'sync_id': uuid.v4()},
              where: 'id = ?',
              whereArgs: [schedule['id']],
            );
          }

          // Enforce uniqueness for sync IDs on all three tables.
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
        }

        // VERSION 9 MIGRATION
        // Introduce the local sync outbox.

        if (oldVersion < 9) {
          await _createSyncOutbox(db);
        }

        //version 10 MIGRATION
        if (oldVersion < 10) {
          await db.execute('''
    CREATE TABLE IF NOT EXISTS sync_metadata (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    )
  ''');
        }
      },
    );
  }

  Future<void> _createSyncOutbox(DatabaseExecutor db) async {
    await db.execute('''
    CREATE TABLE sync_outbox (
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
  }

  Future<void> close() async {
    final db = await _database;

    if (db != null && db.isOpen) {
      await db.close();
    }

    _database = null;
  }
}
