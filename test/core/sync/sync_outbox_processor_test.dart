import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:student_app_project/core/database/database_helper.dart';
import 'package:student_app_project/core/sync/data/sync_outbox_data_source.dart';
import 'package:student_app_project/core/sync/data/sync_processor.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late DatabaseHelper helper;
  late Database database;
  late String databaseName;

  setUp(() async {
    databaseName = 'sync_tests_${DateTime.now().microsecondsSinceEpoch}.db';
    await databaseFactory.deleteDatabase(databaseName);
    helper = DatabaseHelper(databaseName: databaseName);
    database = await helper.database;
  });

  tearDown(() async {
    await helper.close();
    await databaseFactory.deleteDatabase(databaseName);
  });

  test('outbox coalesces operations and validates enqueue arguments', () async {
    final outbox = SyncOutboxDataSource();

    final firstId = await outbox.enqueue(
      executor: database,
      entityType: SyncEntityType.course,
      syncId: 'course-1',
      operation: SyncOperation.upsert,
      payload: {'name': 'Old name'},
    );
    final secondId = await outbox.enqueue(
      executor: database,
      entityType: SyncEntityType.course,
      syncId: 'course-1',
      operation: SyncOperation.upsert,
      payload: {'name': 'New name'},
    );

    expect(secondId, greaterThan(firstId));
    var pending = await outbox.getPending(executor: database);
    expect(pending, hasLength(1));
    expect(jsonDecode(pending.single['payload'] as String), {
      'name': 'New name',
    });

    await outbox.enqueue(
      executor: database,
      entityType: SyncEntityType.course,
      syncId: 'course-1',
      operation: SyncOperation.delete,
    );
    pending = await outbox.getPending(executor: database);
    expect(pending, hasLength(1));
    expect(pending.single['operation'], 'delete');
    expect(pending.single['payload'], isNull);

    await expectLater(
      outbox.enqueue(
        executor: database,
        entityType: SyncEntityType.course,
        syncId: '  ',
        operation: SyncOperation.delete,
      ),
      throwsA(isA<ArgumentError>()),
    );
    await expectLater(
      outbox.enqueue(
        executor: database,
        entityType: SyncEntityType.course,
        syncId: 'course-2',
        operation: SyncOperation.upsert,
      ),
      throwsA(isA<ArgumentError>()),
    );
  });

  test(
    'orders pending operations by parent dependencies and operation type',
    () async {
      final outbox = SyncOutboxDataSource();
      for (final entity in [
        SyncEntityType.schedule,
        SyncEntityType.course,
        SyncEntityType.semester,
      ]) {
        await outbox.enqueue(
          executor: database,
          entityType: entity,
          syncId: '${entity.name}-upsert',
          operation: SyncOperation.upsert,
          payload: {'id': entity.name},
        );
      }
      for (final entity in [
        SyncEntityType.semester,
        SyncEntityType.course,
        SyncEntityType.schedule,
      ]) {
        await outbox.enqueue(
          executor: database,
          entityType: entity,
          syncId: '${entity.name}-delete',
          operation: SyncOperation.delete,
        );
      }

      final pending = await outbox.getPending(executor: database);
      expect(
        pending.map((entry) => '${entry['entity_type']}:${entry['operation']}'),
        [
          'semester:upsert',
          'course:upsert',
          'schedule:upsert',
          'schedule:delete',
          'course:delete',
          'semester:delete',
        ],
      );
    },
  );

  test('records retry attempts and truncates stored errors', () async {
    final outbox = SyncOutboxDataSource();
    final id = await outbox.enqueue(
      executor: database,
      entityType: SyncEntityType.schedule,
      syncId: 'schedule-retry',
      operation: SyncOperation.delete,
    );
    final longError = 'x' * 2500;

    await outbox.recordFailure(executor: database, id: id, error: longError);
    await outbox.recordFailure(
      executor: database,
      id: id,
      error: 'retry again',
    );

    final entry = (await database.query('sync_outbox')).single;
    expect(entry['attempts'], 2);
    expect(entry['last_error'], 'retry again');
    await outbox.recordFailure(executor: database, id: id, error: longError);
    final truncated = (await database.query('sync_outbox')).single;
    expect((truncated['last_error'] as String).length, 2000);
  });

  test(
    'posts backfilled records in dependency order and clears successes',
    () async {
      final semesterId = await database.insert('semesters', {
        'sync_id': 'semester-sync',
        'name': 'Autumn',
        'startDate': '2026-09-01',
        'endDate': '2026-12-20',
      });
      final courseId = await database.insert('courses', {
        'sync_id': 'course-sync',
        'semesterId': semesterId,
        'code': 'CSC101',
        'name': 'Computing',
      });
      await database.insert('schedules', {
        'sync_id': 'schedule-sync',
        'courseId': courseId,
        'title': 'Lecture',
        'description': 'Intro',
        'dayOfWeek': 1,
        'startTime': 540,
        'endTime': 600,
        'location': 'Room 1',
        'type': 'lecture',
      });

      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return http.Response('', 201);
      });
      final processor = SyncProcessor(
        database: database,
        baseUrl: 'https://scheduler.example.test/v1/',
        client: client,
      );

      final result = await processor.syncPending();

      expect(result.succeeded, isTrue);
      expect(result.syncedCount, 3);
      expect(requests, hasLength(3));
      expect(requests.map((request) => request.method), everyElement('POST'));
      expect(
        requests.map((request) => request.headers['content-type']),
        everyElement('application/json'),
      );
      expect(
        requests.map((request) => request.url),
        everyElement(Uri.parse('https://scheduler.example.test/v1/api/sync')),
      );
      final bodies = requests
          .map((request) => jsonDecode(request.body) as Map<String, dynamic>)
          .toList();
      expect(bodies.map((body) => body['entity_type']), [
        'semester',
        'course',
        'schedule',
      ]);
      expect(bodies[1]['payload']['semester_sync_id'], 'semester-sync');
      expect(bodies[2]['payload']['course_sync_id'], 'course-sync');
      expect(await database.query('sync_outbox'), isEmpty);

      processor.close();
      client.close();
    },
  );

  test(
    'HTTP errors record retries and defer later dependent entries',
    () async {
      final outbox = SyncOutboxDataSource();
      final courseEntryId = await outbox.enqueue(
        executor: database,
        entityType: SyncEntityType.course,
        syncId: 'course-error',
        operation: SyncOperation.upsert,
        payload: {'code': 'CSC101'},
      );
      await outbox.enqueue(
        executor: database,
        entityType: SyncEntityType.schedule,
        syncId: 'schedule-deferred',
        operation: SyncOperation.upsert,
        payload: {'title': 'Lecture'},
      );

      var requestsSent = 0;
      final client = MockClient((request) async {
        requestsSent++;
        return http.Response('unavailable', 503);
      });
      final processor = SyncProcessor(
        database: database,
        baseUrl: 'https://scheduler.example.test',
        client: client,
      );

      final result = await processor.syncPending();

      expect(result.succeeded, isFalse);
      expect(result.syncedCount, 0);
      expect(result.failedEntryId, courseEntryId);
      expect(result.error, contains('HTTP 503: unavailable'));
      expect(result.deferredCount, 1);
      expect(requestsSent, 1);
      final pending = await database.query('sync_outbox', orderBy: 'id ASC');
      expect(pending, hasLength(2));
      expect(pending.first['attempts'], 1);
      expect(pending.first['last_error'], contains('HTTP 503'));
      expect(pending.last['attempts'], 0);

      processor.close();
      client.close();
    },
  );

  test('transport failures are recorded for retry', () async {
    final outbox = SyncOutboxDataSource();
    final entryId = await outbox.enqueue(
      executor: database,
      entityType: SyncEntityType.semester,
      syncId: 'semester-network-failure',
      operation: SyncOperation.delete,
    );
    final client = MockClient((request) async {
      throw http.ClientException('network unavailable', request.url);
    });
    final processor = SyncProcessor(
      database: database,
      baseUrl: 'https://scheduler.example.test',
      client: client,
    );

    final result = await processor.syncPending();

    expect(result.succeeded, isFalse);
    expect(result.failedEntryId, entryId);
    expect(result.error, contains('network unavailable'));
    final entry = (await database.query('sync_outbox')).single;
    expect(entry['attempts'], 1);
    expect(entry['last_error'], contains('network unavailable'));

    processor.close();
    client.close();
  });

  test(
    'initial backfill failures roll back and report missing sync IDs',
    () async {
      await database.insert('courses', {
        'sync_id': '',
        'code': 'CSC101',
        'name': 'Computing',
      });
      var requestsSent = 0;
      final client = MockClient((request) async {
        requestsSent++;
        return http.Response('', 200);
      });
      final processor = SyncProcessor(
        database: database,
        baseUrl: 'https://scheduler.example.test',
        client: client,
      );

      await expectLater(
        processor.syncPending(),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('has no sync_id'),
          ),
        ),
      );
      expect(requestsSent, 0);
      expect(await database.query('sync_outbox'), isEmpty);
      expect(await database.query('sync_metadata'), isEmpty);

      processor.close();
      client.close();
    },
  );
}
