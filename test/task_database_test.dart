import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:student_app_project/core/database/database_helper.dart';
import 'package:student_app_project/features/tasks/data/models/task.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late DatabaseHelper helper;
  late Database database;
  late String databaseName;

  setUp(() async {
    databaseName = 'task_database_${DateTime.now().microsecondsSinceEpoch}.db';
    await databaseFactory.deleteDatabase(databaseName);
    helper = DatabaseHelper(databaseName: databaseName);
    database = await helper.database;
  });

  tearDown(() async {
    await helper.close();
    await databaseFactory.deleteDatabase(databaseName);
  });

  test(
    'creates v12 task and reminder schemas with reconciliation indexes',
    () async {
      expect(await database.getVersion(), 12);

      final tables = await database.rawQuery(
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

      final taskColumns = await database.rawQuery("PRAGMA table_info('tasks')");
      expect(
        taskColumns.map((column) => column['name']),
        containsAll([
          'id',
          'title',
          'description',
          'dueAt',
          'priority',
          'isCompleted',
          'completedAt',
          'courseId',
          'reminderMode',
          'manualReminderOffset',
          'createdAt',
          'updatedAt',
        ]),
      );

      final occurrenceColumns = await database.rawQuery(
        "PRAGMA table_info('task_reminder_occurrences')",
      );
      expect(
        occurrenceColumns.map((column) => column['name']),
        containsAll([
          'id',
          'taskId',
          'reminderKey',
          'scheduledAt',
          'notificationId',
          'status',
        ]),
      );

      final taskForeignKey = (await database.rawQuery(
        "PRAGMA foreign_key_list('tasks')",
      )).single;
      expect(taskForeignKey['table'], 'courses');
      expect(taskForeignKey['from'], 'courseId');
      expect(taskForeignKey['on_delete'], 'SET NULL');

      final occurrenceForeignKey = (await database.rawQuery(
        "PRAGMA foreign_key_list('task_reminder_occurrences')",
      )).single;
      expect(occurrenceForeignKey['table'], 'tasks');
      expect(occurrenceForeignKey['from'], 'taskId');
      expect(occurrenceForeignKey['on_delete'], 'CASCADE');

      final taskIndexes = await database.rawQuery("PRAGMA index_list('tasks')");
      expect(
        taskIndexes.map((index) => index['name']),
        containsAll(['tasks_course_id_index', 'tasks_due_at_index']),
      );
      final occurrenceIndexes = await database.rawQuery(
        "PRAGMA index_list('task_reminder_occurrences')",
      );
      expect(
        occurrenceIndexes.map((index) => index['name']),
        contains('task_reminder_reconciliation_index'),
      );
    },
  );

  test('inserts and retrieves a task through its SQLite map', () async {
    final courseId = await _insertCourse(database);
    final task = _task(
      title: 'Submit report',
      courseId: courseId,
      dueAt: DateTime.utc(2027, 1, 15, 17),
      priority: TaskPriority.high,
      reminderMode: TaskReminderMode.manual,
      manualReminderOffset: TaskReminderInterval.oneDay,
    );

    final id = await database.insert('tasks', task.toMap());
    final row = (await database.query(
      'tasks',
      where: 'id = ?',
      whereArgs: [id],
    )).single;
    final stored = Task.fromMap(row);

    expect(stored.id, id);
    expect(stored.title, 'Submit report');
    expect(stored.courseId, courseId);
    expect(stored.dueAt, DateTime.utc(2027, 1, 15, 17));
    expect(stored.priority, TaskPriority.high);
    expect(stored.reminderMode, TaskReminderMode.manual);
    expect(stored.manualReminderOffset, TaskReminderInterval.oneDay);
  });

  test(
    'deleting a course retains its tasks and clears course association',
    () async {
      final courseId = await _insertCourse(database);
      final taskId = await database.insert(
        'tasks',
        _task(title: 'Independent task', courseId: courseId).toMap(),
      );

      await database.delete('courses', where: 'id = ?', whereArgs: [courseId]);

      final stored = (await database.query(
        'tasks',
        where: 'id = ?',
        whereArgs: [taskId],
      )).single;
      expect(stored['courseId'], isNull);
    },
  );

  test('deleting a task cascades to its reminder occurrences', () async {
    final taskId = await database.insert(
      'tasks',
      _task(title: 'Task with reminder').toMap(),
    );
    await _insertOccurrence(
      database,
      taskId: taskId,
      reminderKey: 'automatic-primary',
      notificationId: 9001,
    );

    await database.delete('tasks', where: 'id = ?', whereArgs: [taskId]);

    expect(await database.query('task_reminder_occurrences'), isEmpty);
  });

  test(
    'enforces required fields, enum values, completion and reminder rules',
    () async {
      final valid = _task(title: 'Valid task').toMap();

      final missingTitle = Map<String, Object?>.from(valid)..remove('title');
      await expectLater(
        database.insert('tasks', missingTitle),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        database.insert('tasks', {...valid, 'title': '  '}),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        database.insert('tasks', {...valid, 'createdAt': null}),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        database.insert('tasks', {...valid, 'updatedAt': null}),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        database.insert('tasks', {...valid, 'priority': 'urgent'}),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        database.insert('tasks', {...valid, 'isCompleted': 2}),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        database.insert('tasks', {
          ...valid,
          'isCompleted': 0,
          'completedAt': '2026-12-01T10:00:00.000Z',
        }),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        database.insert('tasks', {...valid, 'reminderMode': 'later'}),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        database.insert('tasks', {
          ...valid,
          'reminderMode': 'manual',
          'manualReminderOffset': null,
        }),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        database.insert('tasks', {
          ...valid,
          'reminderMode': 'manual',
          'manualReminderOffset': 45,
        }),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        database.insert('tasks', {...valid, 'manualReminderOffset': 15}),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        database.insert('tasks', {...valid, 'courseId': 999}),
        throwsA(isA<DatabaseException>()),
      );

      for (final mode in TaskReminderMode.values) {
        final map = _task(
          title: 'Valid ${mode.name} reminder',
          reminderMode: mode,
          manualReminderOffset: mode == TaskReminderMode.manual
              ? TaskReminderInterval.fifteenMinutes
              : null,
        ).toMap();
        await database.insert('tasks', map);
      }
    },
  );

  test(
    'enforces reminder occurrence uniqueness and supported statuses',
    () async {
      final taskId = await database.insert(
        'tasks',
        _task(title: 'Task with reminders').toMap(),
      );
      await _insertOccurrence(
        database,
        taskId: taskId,
        reminderKey: 'high-primary',
        notificationId: 9101,
      );

      await expectLater(
        _insertOccurrence(
          database,
          taskId: taskId,
          reminderKey: 'high-primary',
          notificationId: 9102,
        ),
        throwsA(isA<DatabaseException>()),
      );
      await expectLater(
        _insertOccurrence(
          database,
          taskId: taskId,
          reminderKey: 'high-secondary',
          notificationId: 9101,
        ),
        throwsA(isA<DatabaseException>()),
      );

      var notificationId = 9102;
      for (final status in [
        'pending',
        'scheduled',
        'fired',
        'expired',
        'cancelled',
      ]) {
        await _insertOccurrence(
          database,
          taskId: taskId,
          reminderKey: status,
          notificationId: notificationId++,
          status: status,
        );
      }
      await expectLater(
        _insertOccurrence(
          database,
          taskId: taskId,
          reminderKey: 'invalid-status',
          notificationId: notificationId,
          status: 'unknown',
        ),
        throwsA(isA<DatabaseException>()),
      );

      expect(await database.query('task_reminder_occurrences'), hasLength(6));
    },
  );

  test('migrates v10 data and leaves sync schema and rows unchanged', () async {
    const migrationDatabaseName = 'task_v10_migration_test.db';
    await databaseFactory.deleteDatabase(migrationDatabaseName);
    final v10 = await databaseFactory.openDatabase(
      migrationDatabaseName,
      options: OpenDatabaseOptions(
        version: 10,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: _createVersion10Schema,
      ),
    );

    await v10.insert('semesters', {
      'id': 11,
      'name': 'Autumn 2026',
      'startDate': '2026-09-01',
      'endDate': '2026-12-20',
      'sync_id': 'semester-v10',
    });
    await v10.insert('courses', {
      'id': 21,
      'semesterId': 11,
      'code': 'CSC101',
      'name': 'Computing',
      'sync_id': 'course-v10',
    });
    await v10.insert('schedules', {
      'id': 31,
      'courseId': 21,
      'title': 'Lecture',
      'dayOfWeek': 1,
      'startTime': 540,
      'endTime': 600,
      'type': 'lecture',
      'sync_id': 'schedule-v10',
    });
    await v10.insert('sync_metadata', {'key': 'existing', 'value': 'kept'});
    await v10.insert('sync_outbox', {
      'entity_type': 'course',
      'sync_id': 'course-v10',
      'operation': 'upsert',
      'payload': '{"sync_id":"course-v10"}',
      'created_at': '2026-12-01T00:00:00.000Z',
    });
    final outboxSqlBefore = (await v10.rawQuery('''
      SELECT sql FROM sqlite_master
      WHERE type = 'table' AND name = 'sync_outbox'
    ''')).single['sql'];
    await v10.close();

    final migratedHelper = DatabaseHelper(databaseName: migrationDatabaseName);
    final migrated = await migratedHelper.database;

    expect(await migrated.getVersion(), 12);
    expect(
      (await migrated.query('semesters')).single['sync_id'],
      'semester-v10',
    );
    expect((await migrated.query('courses')).single['sync_id'], 'course-v10');
    expect(
      (await migrated.query('schedules')).single['sync_id'],
      'schedule-v10',
    );
    expect(await migrated.query('sync_metadata'), [
      {'key': 'existing', 'value': 'kept'},
    ]);
    expect(
      (await migrated.query('sync_outbox')).single['payload'],
      '{"sync_id":"course-v10"}',
    );
    final outboxSqlAfter = (await migrated.rawQuery('''
      SELECT sql FROM sqlite_master
      WHERE type = 'table' AND name = 'sync_outbox'
    ''')).single['sql'];
    expect(outboxSqlAfter, outboxSqlBefore);
    expect(await migrated.query('tasks'), isEmpty);
    expect(await migrated.query('task_reminder_occurrences'), isEmpty);
    expect(
      await migrated.query('pending_notification_cancellations'),
      isEmpty,
    );

    await migratedHelper.close();
    await databaseFactory.deleteDatabase(migrationDatabaseName);
  });

  test('migrates v11 database to v12 adding pending_notification_cancellations', () async {
    const migrationDatabaseName = 'v11_to_v12_test.db';
    await databaseFactory.deleteDatabase(migrationDatabaseName);
    final v11 = await databaseFactory.openDatabase(
      migrationDatabaseName,
      options: OpenDatabaseOptions(
        version: 11,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE tasks (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              title TEXT NOT NULL,
              description TEXT,
              dueAt TEXT,
              priority TEXT NOT NULL DEFAULT 'medium',
              isCompleted INTEGER NOT NULL DEFAULT 0,
              completedAt TEXT,
              courseId INTEGER,
              reminderMode TEXT NOT NULL DEFAULT 'automatic',
              manualReminderOffset INTEGER,
              createdAt TEXT NOT NULL,
              updatedAt TEXT NOT NULL
            )
          ''');
        },
      ),
    );
    await v11.insert('tasks', _task(title: 'Kept task').toMap()..remove('id'));
    await v11.close();

    final migratedHelper = DatabaseHelper(databaseName: migrationDatabaseName);
    final migrated = await migratedHelper.database;

    expect(await migrated.getVersion(), 12);
    expect((await migrated.query('tasks')).single['title'], 'Kept task');
    expect(await migrated.query('pending_notification_cancellations'), isEmpty);

    await migrated.insert('pending_notification_cancellations', {
      'notificationId': 1000016,
      'createdAt': '2027-04-01T09:00:00.000Z',
    });
    expect(await migrated.query('pending_notification_cancellations'), [
      {
        'notificationId': 1000016,
        'createdAt': '2027-04-01T09:00:00.000Z',
      },
    ]);

    await migratedHelper.close();
    await databaseFactory.deleteDatabase(migrationDatabaseName);
  });
}

Task _task({
  required String title,
  int? courseId,
  DateTime? dueAt,
  TaskPriority priority = TaskPriority.medium,
  bool isCompleted = false,
  DateTime? completedAt,
  TaskReminderMode reminderMode = TaskReminderMode.automatic,
  TaskReminderInterval? manualReminderOffset,
}) {
  return Task(
    title: title,
    courseId: courseId,
    dueAt: dueAt,
    priority: priority,
    isCompleted: isCompleted,
    completedAt: completedAt,
    reminderMode: reminderMode,
    manualReminderOffset: manualReminderOffset,
    createdAt: DateTime.utc(2026, 12, 1),
    updatedAt: DateTime.utc(2026, 12, 1),
  );
}

Future<int> _insertCourse(Database database) {
  return database.insert('courses', {
    'sync_id': 'course-${DateTime.now().microsecondsSinceEpoch}',
    'code': 'CSC101',
    'name': 'Computing',
  });
}

Future<int> _insertOccurrence(
  Database database, {
  required int taskId,
  required String reminderKey,
  required int notificationId,
  String status = 'pending',
}) {
  return database.insert('task_reminder_occurrences', {
    'taskId': taskId,
    'reminderKey': reminderKey,
    'scheduledAt': '2026-12-10T10:00:00.000Z',
    'notificationId': notificationId,
    'status': status,
  });
}

Future<void> _createVersion10Schema(Database db, int version) async {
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
    CREATE TABLE courses (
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
      FOREIGN KEY (courseId) REFERENCES courses(id) ON DELETE SET NULL,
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
  await db.execute('''
    CREATE TABLE sync_outbox (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      entity_type TEXT NOT NULL
        CHECK (entity_type IN ('semester', 'course', 'schedule')),
      sync_id TEXT NOT NULL,
      operation TEXT NOT NULL CHECK (operation IN ('upsert', 'delete')),
      payload TEXT,
      created_at TEXT NOT NULL,
      attempts INTEGER NOT NULL DEFAULT 0,
      last_error TEXT
    )
  ''');
}
