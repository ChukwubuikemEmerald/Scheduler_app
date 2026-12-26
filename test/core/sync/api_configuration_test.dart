import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:student_app_project/core/sync/config/api_configuration.dart';
import 'package:student_app_project/core/sync/data/sync_processor.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('selects explicit local URLs for supported development targets', () {
    final targetUrls = {
      'Android emulator': 'http://10.0.2.2:8000',
      'iOS simulator': 'http://127.0.0.1:8000',
      'physical device': 'http://192.168.1.25:8000',
    };

    for (final entry in targetUrls.entries) {
      final configuration = ApiConfiguration.parse(
        environment: 'development',
        baseUrl: entry.value,
      );

      expect(configuration.environment, ApiEnvironment.development);
      expect(configuration.baseUri.toString(), entry.value, reason: entry.key);
    }
  });

  test('selects the configured HTTPS URL for production', () {
    final configuration = ApiConfiguration.parse(
      environment: 'production',
      baseUrl: 'https://scheduler-api.example.com/v1',
    );

    expect(configuration.environment, ApiEnvironment.production);
    expect(configuration.baseUrl, 'https://scheduler-api.example.com/v1');
  });

  test('release mode rejects a valid development URL', () {
    expect(
      () => ApiConfiguration.parse(
        environment: 'development',
        baseUrl: 'http://10.0.2.2:8000',
        isRelease: true,
      ),
      throwsA(
        isA<ArgumentError>().having(
          (error) => error.message,
          'message',
          contains('Release builds require API_ENV=production'),
        ),
      ),
    );
  });

  test('release mode accepts a valid production URL', () {
    final configuration = ApiConfiguration.parse(
      environment: 'production',
      baseUrl: 'https://scheduler-api.example.com',
      isRelease: true,
    );

    expect(configuration.environment, ApiEnvironment.production);
  });

  test('constructs the sync endpoint from the configured base URL', () async {
    final database = await databaseFactory.openDatabase(inMemoryDatabasePath);
    final configuration = ApiConfiguration.parse(
      environment: 'development',
      baseUrl: 'http://10.0.2.2:8000/',
    );
    final processor = SyncProcessor(
      database: database,
      baseUrl: configuration.baseUrl,
    );

    expect(processor.endpoint, Uri.parse('http://10.0.2.2:8000/api/sync'));

    processor.close();
    await database.close();
  });

  test('requires environment and API base URL configuration', () {
    expect(
      () => ApiConfiguration.parse(environment: '', baseUrl: ''),
      throwsA(isA<ArgumentError>()),
    );
    expect(
      () => ApiConfiguration.parse(environment: 'development', baseUrl: ''),
      throwsA(
        isA<ArgumentError>().having(
          (error) => error.message,
          'message',
          contains('API_BASE_URL is required'),
        ),
      ),
    );
  });

  test('rejects non-local HTTP URLs in development', () {
    expect(
      () => ApiConfiguration.parse(
        environment: 'development',
        baseUrl: 'http://api.example.com',
      ),
      throwsA(
        isA<ArgumentError>().having(
          (error) => error.message,
          'message',
          contains('use HTTPS otherwise'),
        ),
      ),
    );
  });

  test('rejects production HTTP and loopback URLs', () {
    for (final baseUrl in [
      'http://scheduler-api.example.com',
      'https://localhost',
      'https://127.0.0.1:8000',
    ]) {
      expect(
        () =>
            ApiConfiguration.parse(environment: 'production', baseUrl: baseUrl),
        throwsA(isA<ArgumentError>()),
        reason: baseUrl,
      );
    }
  });

  test('rejects malformed and unsupported base URLs', () {
    for (final baseUrl in [
      'not a URL',
      'ftp://api.example.com',
      'https://user:password@api.example.com',
      'https://api.example.com?region=west',
    ]) {
      expect(
        () => ApiConfiguration.parse(
          environment: 'development',
          baseUrl: baseUrl,
        ),
        throwsA(isA<ArgumentError>()),
        reason: baseUrl,
      );
    }
  });
}
