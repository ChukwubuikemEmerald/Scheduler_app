import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:student_app_project/core/notifications/notification_service.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

class MockFlutterLocalNotificationsPlugin extends Mock
    implements FlutterLocalNotificationsPlugin {}

class MockAndroidFlutterLocalNotificationsPlugin extends Mock
    implements AndroidFlutterLocalNotificationsPlugin {}

class MockIOSFlutterLocalNotificationsPlugin extends Mock
    implements IOSFlutterLocalNotificationsPlugin {}

void main() {
  setUpAll(() {
    tz_data.initializeTimeZones();
    registerFallbackValue(const InitializationSettings());
    registerFallbackValue(const NotificationDetails());
    registerFallbackValue(tz.TZDateTime.utc(2027, 1, 1));
    registerFallbackValue(AndroidScheduleMode.inexactAllowWhileIdle);
  });

  late MockFlutterLocalNotificationsPlugin plugin;
  late MockAndroidFlutterLocalNotificationsPlugin androidPlugin;
  late MockIOSFlutterLocalNotificationsPlugin iosPlugin;
  late int timeZoneInitCount;
  late String localTimeZoneId;

  NotificationService createService({
    TargetPlatform targetPlatform = TargetPlatform.android,
    void Function()? initializeTimeZones,
    Future<String> Function()? getLocalTimezoneIdentifier,
  }) {
    return NotificationService(
      plugin: plugin,
      targetPlatform: targetPlatform,
      initializeTimeZones:
          initializeTimeZones ??
          () {
            timeZoneInitCount++;
            tz_data.initializeTimeZones();
          },
      getLocalTimezoneIdentifier:
          getLocalTimezoneIdentifier ?? () async => localTimeZoneId,
    );
  }

  setUp(() {
    plugin = MockFlutterLocalNotificationsPlugin();
    androidPlugin = MockAndroidFlutterLocalNotificationsPlugin();
    iosPlugin = MockIOSFlutterLocalNotificationsPlugin();
    timeZoneInitCount = 0;
    localTimeZoneId = 'America/New_York';

    when(
      () => plugin.initialize(settings: any(named: 'settings')),
    ).thenAnswer((_) async => true);
    when(
      () => plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >(),
    ).thenReturn(androidPlugin);
    when(
      () => plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >(),
    ).thenReturn(iosPlugin);
    when(
      () => plugin.zonedSchedule(
        id: any(named: 'id'),
        title: any(named: 'title'),
        body: any(named: 'body'),
        scheduledDate: any(named: 'scheduledDate'),
        notificationDetails: any(named: 'notificationDetails'),
        androidScheduleMode: any(named: 'androidScheduleMode'),
        payload: any(named: 'payload'),
      ),
    ).thenAnswer((_) async {});
    when(
      () => plugin.cancel(id: any(named: 'id')),
    ).thenAnswer((_) async {});
  });

  group('initialization', () {
    test(
      'initializes timezones, sets local location, configures plugin without prompting on iOS, and is idempotent',
      () async {
        final service = createService();

        expect(service.isInitialized, isFalse);
        expect(await service.initialize(), isTrue);
        expect(service.isInitialized, isTrue);
        expect(timeZoneInitCount, 1);
        expect(tz.local.name, 'America/New_York');

        final capturedSettings =
            verify(
                  () => plugin.initialize(
                    settings: captureAny(named: 'settings'),
                  ),
                ).captured.single
                as InitializationSettings;
        expect(
          capturedSettings.android?.defaultIcon,
          NotificationService.defaultAndroidIcon,
        );
        expect(capturedSettings.iOS?.requestAlertPermission, isFalse);
        expect(capturedSettings.iOS?.requestSoundPermission, isFalse);
        expect(capturedSettings.iOS?.requestBadgePermission, isFalse);

        // Second call is a no-op once initialized.
        expect(await service.initialize(), isTrue);
        expect(timeZoneInitCount, 1);
        verifyNoMoreInteractions(plugin);
      },
    );

    test(
      'returns false and remains uninitialized when plugin returns false or null so caller can retry',
      () async {
        var attempt = 0;
        when(
          () => plugin.initialize(settings: any(named: 'settings')),
        ).thenAnswer((_) async {
          attempt++;
          if (attempt == 1) return false;
          if (attempt == 2) return null;
          return true;
        });

        final service = createService();

        expect(await service.initialize(), isFalse);
        expect(service.isInitialized, isFalse);

        expect(await service.initialize(), isFalse);
        expect(service.isInitialized, isFalse);

        expect(await service.initialize(), isTrue);
        expect(service.isInitialized, isTrue);
        expect(timeZoneInitCount, 3);
      },
    );

    test('throws StateError when methods are called before initialize', () async {
      final service = createService();

      await expectLater(service.requestPermissions(), throwsStateError);
      await expectLater(service.areNotificationsEnabled(), throwsStateError);
      await expectLater(
        service.scheduleNotification(
          id: 1,
          title: 'Too early',
          scheduledAt: DateTime(2027, 1, 15, 9),
        ),
        throwsStateError,
      );
      await expectLater(service.cancelNotification(1), throwsStateError);
    });
  });

  group('permissions', () {
    test('handles Android permission requests and status checks', () async {
      final service = createService(targetPlatform: TargetPlatform.android);
      await service.initialize();

      when(
        () => androidPlugin.requestNotificationsPermission(),
      ).thenAnswer((_) async => true);
      expect(await service.requestPermissions(), isTrue);

      when(
        () => androidPlugin.requestNotificationsPermission(),
      ).thenAnswer((_) async => false);
      expect(await service.requestPermissions(), isFalse);

      when(
        () => androidPlugin.requestNotificationsPermission(),
      ).thenAnswer((_) async => null);
      expect(await service.requestPermissions(), isFalse);

      when(
        () => androidPlugin.areNotificationsEnabled(),
      ).thenAnswer((_) async => true);
      expect(await service.areNotificationsEnabled(), isTrue);

      when(
        () => androidPlugin.areNotificationsEnabled(),
      ).thenAnswer((_) async => false);
      expect(await service.areNotificationsEnabled(), isFalse);

      when(
        () => androidPlugin.areNotificationsEnabled(),
      ).thenAnswer((_) async => null);
      expect(await service.areNotificationsEnabled(), isFalse);

      verify(() => androidPlugin.requestNotificationsPermission()).called(3);
      verify(() => androidPlugin.areNotificationsEnabled()).called(3);
    });

    test('handles iOS permission requests and status checks', () async {
      final service = createService(targetPlatform: TargetPlatform.iOS);
      await service.initialize();

      when(
        () => iosPlugin.requestPermissions(
          alert: true,
          badge: true,
          sound: true,
        ),
      ).thenAnswer((_) async => true);
      expect(await service.requestPermissions(), isTrue);

      when(
        () => iosPlugin.requestPermissions(
          alert: true,
          badge: true,
          sound: true,
        ),
      ).thenAnswer((_) async => false);
      expect(await service.requestPermissions(), isFalse);

      when(
        () => iosPlugin.requestPermissions(
          alert: true,
          badge: true,
          sound: true,
        ),
      ).thenAnswer((_) async => null);
      expect(await service.requestPermissions(), isFalse);

      when(() => iosPlugin.checkPermissions()).thenAnswer(
        (_) async => const NotificationsEnabledOptions(
          isEnabled: true,
          isAlertEnabled: true,
          isBadgeEnabled: true,
          isSoundEnabled: true,
          isProvisionalEnabled: false,
          isCriticalEnabled: false,
          isProvidesAppNotificationSettingsEnabled: false,
        ),
      );
      expect(await service.areNotificationsEnabled(), isTrue);

      when(() => iosPlugin.checkPermissions()).thenAnswer(
        (_) async => const NotificationsEnabledOptions(
          isEnabled: false,
          isAlertEnabled: false,
          isBadgeEnabled: false,
          isSoundEnabled: false,
          isProvisionalEnabled: false,
          isCriticalEnabled: false,
          isProvidesAppNotificationSettingsEnabled: false,
        ),
      );
      expect(await service.areNotificationsEnabled(), isFalse);

      when(() => iosPlugin.checkPermissions()).thenAnswer((_) async => null);
      expect(await service.areNotificationsEnabled(), isFalse);
    });

    test('returns false on unsupported platforms', () async {
      final service = createService(targetPlatform: TargetPlatform.linux);
      await service.initialize();

      expect(await service.requestPermissions(), isFalse);
      expect(await service.areNotificationsEnabled(), isFalse);
    });
  });

  group('scheduling', () {
    test(
      'schedules audible notification with local wall-clock time and default inexactAllowWhileIdle mode',
      () async {
        Map<Symbol, Object?>? recordedArgs;
        when(
          () => plugin.zonedSchedule(
            id: any(named: 'id'),
            title: any(named: 'title'),
            body: any(named: 'body'),
            scheduledDate: any(named: 'scheduledDate'),
            notificationDetails: any(named: 'notificationDetails'),
            androidScheduleMode: any(named: 'androidScheduleMode'),
            payload: any(named: 'payload'),
          ),
        ).thenAnswer((invocation) async {
          recordedArgs = invocation.namedArguments;
        });

        final service = createService();
        await service.initialize();

        await service.scheduleNotification(
          id: 42,
          title: 'Submit lab report',
          body: 'Due at 17:00',
          scheduledAt: DateTime(2027, 3, 10, 14, 30, 15),
          payload: 'task:42',
        );

        expect(recordedArgs, isNotNull);
        expect(recordedArgs![#id], 42);
        expect(recordedArgs![#title], 'Submit lab report');
        expect(recordedArgs![#body], 'Due at 17:00');

        final scheduledDate = recordedArgs![#scheduledDate] as tz.TZDateTime;
        expect(scheduledDate.location.name, 'America/New_York');
        expect(scheduledDate.year, 2027);
        expect(scheduledDate.month, 3);
        expect(scheduledDate.day, 10);
        expect(scheduledDate.hour, 14);
        expect(scheduledDate.minute, 30);
        expect(scheduledDate.second, 15);

        final details =
            recordedArgs![#notificationDetails] as NotificationDetails;
        final android = details.android!;
        expect(android.channelId, NotificationService.audibleChannelId);
        expect(android.channelName, NotificationService.audibleChannelName);
        expect(android.importance, Importance.high);
        expect(android.priority, Priority.high);
        expect(android.playSound, isTrue);
        expect(android.enableVibration, isTrue);
        expect(android.silent, isFalse);

        final ios = details.iOS!;
        expect(ios.presentAlert, isTrue);
        expect(ios.presentBanner, isTrue);
        expect(ios.presentList, isTrue);
        expect(ios.presentSound, isTrue);
        expect(ios.interruptionLevel, InterruptionLevel.active);

        expect(
          recordedArgs![#androidScheduleMode],
          AndroidScheduleMode.inexactAllowWhileIdle,
        );
        expect(recordedArgs![#payload], 'task:42');
      },
    );

    test(
      'schedules silent notification on a distinct silent channel with sound/vibration disabled',
      () async {
        Map<Symbol, Object?>? recordedArgs;
        when(
          () => plugin.zonedSchedule(
            id: any(named: 'id'),
            title: any(named: 'title'),
            body: any(named: 'body'),
            scheduledDate: any(named: 'scheduledDate'),
            notificationDetails: any(named: 'notificationDetails'),
            androidScheduleMode: any(named: 'androidScheduleMode'),
            payload: any(named: 'payload'),
          ),
        ).thenAnswer((invocation) async {
          recordedArgs = invocation.namedArguments;
        });

        final service = createService();
        await service.initialize();

        await service.scheduleNotification(
          id: 99,
          title: 'Quiet reminder',
          scheduledAt: DateTime(2027, 3, 11, 8, 0),
          silent: true,
          androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        );

        expect(recordedArgs, isNotNull);
        expect(recordedArgs![#id], 99);
        expect(recordedArgs![#title], 'Quiet reminder');
        expect(recordedArgs![#body], isNull);

        final details =
            recordedArgs![#notificationDetails] as NotificationDetails;
        final android = details.android!;
        expect(android.channelId, NotificationService.silentChannelId);
        expect(android.channelId, isNot(NotificationService.audibleChannelId));
        expect(android.channelName, NotificationService.silentChannelName);
        expect(android.importance, Importance.low);
        expect(android.priority, Priority.low);
        expect(android.playSound, isFalse);
        expect(android.enableVibration, isFalse);
        expect(android.silent, isTrue);

        final ios = details.iOS!;
        expect(ios.presentAlert, isTrue);
        expect(ios.presentBanner, isTrue);
        expect(ios.presentList, isTrue);
        expect(ios.presentSound, isFalse);
        expect(ios.interruptionLevel, InterruptionLevel.passive);

        expect(
          recordedArgs![#androidScheduleMode],
          AndroidScheduleMode.exactAllowWhileIdle,
        );
        expect(recordedArgs![#payload], isNull);
      },
    );

    test('converts UTC DateTime instants into tz.local', () async {
      final service = createService();
      await service.initialize();

      // 2027-01-15T15:00:00Z is 10:00 AM EST (UTC-5) in America/New_York.
      await service.scheduleNotification(
        id: 7,
        title: 'UTC input',
        scheduledAt: DateTime.utc(2027, 1, 15, 15),
      );

      final scheduledDate =
          verify(
                () => plugin.zonedSchedule(
                  id: any(named: 'id'),
                  title: any(named: 'title'),
                  body: any(named: 'body'),
                  scheduledDate: captureAny(named: 'scheduledDate'),
                  notificationDetails: any(named: 'notificationDetails'),
                  androidScheduleMode: any(named: 'androidScheduleMode'),
                  payload: any(named: 'payload'),
                ),
              ).captured.single
              as tz.TZDateTime;

      expect(scheduledDate.location.name, 'America/New_York');
      expect(scheduledDate.hour, 10);
      expect(scheduledDate.minute, 0);
    });
  });

  group('cancellation', () {
    test('cancels notification by ID', () async {
      final service = createService();
      await service.initialize();

      await service.cancelNotification(12345);

      verify(() => plugin.cancel(id: 12345)).called(1);
    });
  });

  group('error propagation', () {
    test('propagates timezone database initialization error', () async {
      final service = createService(
        initializeTimeZones: () => throw StateError('tz db failed'),
      );

      await expectLater(service.initialize(), throwsStateError);
      expect(service.isInitialized, isFalse);
      verifyNever(() => plugin.initialize(settings: any(named: 'settings')));
    });

    test('propagates local timezone lookup error', () async {
      final service = createService(
        getLocalTimezoneIdentifier: () async =>
            throw StateError('platform tz unavailable'),
      );

      await expectLater(service.initialize(), throwsStateError);
      expect(service.isInitialized, isFalse);
      verifyNever(() => plugin.initialize(settings: any(named: 'settings')));
    });

    test('propagates invalid timezone identifier error', () async {
      localTimeZoneId = 'Not/A_Real_Zone';
      final service = createService();

      await expectLater(
        service.initialize(),
        throwsA(isA<tz.LocationNotFoundException>()),
      );
      expect(service.isInitialized, isFalse);
      verifyNever(() => plugin.initialize(settings: any(named: 'settings')));
    });

    test('propagates plugin initialize error', () async {
      when(
        () => plugin.initialize(settings: any(named: 'settings')),
      ).thenThrow(StateError('plugin init failed'));
      final service = createService();

      await expectLater(service.initialize(), throwsStateError);
      expect(service.isInitialized, isFalse);
    });

    test('propagates permission check and request errors', () async {
      final service = createService(targetPlatform: TargetPlatform.android);
      await service.initialize();

      when(
        () => androidPlugin.requestNotificationsPermission(),
      ).thenThrow(StateError('request failed'));
      when(
        () => androidPlugin.areNotificationsEnabled(),
      ).thenThrow(StateError('status failed'));

      await expectLater(service.requestPermissions(), throwsStateError);
      await expectLater(service.areNotificationsEnabled(), throwsStateError);
    });

    test('propagates schedule error', () async {
      when(
        () => plugin.zonedSchedule(
          id: any(named: 'id'),
          title: any(named: 'title'),
          body: any(named: 'body'),
          scheduledDate: any(named: 'scheduledDate'),
          notificationDetails: any(named: 'notificationDetails'),
          androidScheduleMode: any(named: 'androidScheduleMode'),
          payload: any(named: 'payload'),
        ),
      ).thenThrow(ArgumentError('Must be a date in the future'));

      final service = createService();
      await service.initialize();

      await expectLater(
        service.scheduleNotification(
          id: 5,
          title: 'Past reminder',
          scheduledAt: DateTime(2020, 1, 1, 9),
        ),
        throwsArgumentError,
      );
    });

    test('propagates cancel error', () async {
      when(
        () => plugin.cancel(id: any(named: 'id')),
      ).thenThrow(StateError('cancel failed'));

      final service = createService();
      await service.initialize();

      await expectLater(service.cancelNotification(5), throwsStateError);
    });
  });

  group('Stage 4C additions', () {
    test('deduplicates concurrent initialize calls and allows retry after failure', () async {
      final initCompleter = Completer<bool>();
      var initCalls = 0;
      when(
        () => plugin.initialize(settings: any(named: 'settings')),
      ).thenAnswer((_) {
        initCalls++;
        return initCompleter.future;
      });
      final service = createService();

      final first = service.initialize();
      final second = service.initialize();
      initCompleter.complete(true);

      expect(await Future.wait([first, second]), [true, true]);
      expect(initCalls, 1);
      expect(timeZoneInitCount, 1);
      expect(service.localTimezoneIdentifier, 'America/New_York');

      // Failed concurrent attempt clears in-flight state so a retry can succeed.
      final failingCompleter = Completer<bool>();
      var retryCalls = 0;
      when(
        () => plugin.initialize(settings: any(named: 'settings')),
      ).thenAnswer((_) {
        retryCalls++;
        return retryCalls == 1 ? failingCompleter.future : Future.value(true);
      });
      final retryService = createService();
      final f1 = retryService.initialize();
      final f2 = retryService.initialize();
      failingCompleter.complete(false);
      expect(await Future.wait([f1, f2]), [false, false]);
      expect(retryService.isInitialized, isFalse);

      expect(await retryService.initialize(), isTrue);
      expect(retryService.isInitialized, isTrue);
      expect(retryCalls, 2);
    });

    test('getPendingNotificationIds requires init and returns OS pending IDs', () async {
      final service = createService();
      await expectLater(
        service.getPendingNotificationIds(),
        throwsStateError,
      );

      when(() => plugin.pendingNotificationRequests()).thenAnswer(
        (_) async => const [
          PendingNotificationRequest(1000016, 'Task A', 'Body', null),
          PendingNotificationRequest(1000032, 'Task B', 'Body', null),
        ],
      );
      await service.initialize();

      expect(await service.getPendingNotificationIds(), {1000016, 1000032});
    });

    test('refreshLocalTimezone updates tz.local and reports whether it changed', () async {
      final service = createService();
      await expectLater(service.refreshLocalTimezone(), throwsStateError);

      await service.initialize();
      expect(service.localTimezoneIdentifier, 'America/New_York');
      expect(tz.local.name, 'America/New_York');

      expect(await service.refreshLocalTimezone(), isFalse);
      expect(tz.local.name, 'America/New_York');

      localTimeZoneId = 'Europe/London';
      expect(await service.refreshLocalTimezone(), isTrue);
      expect(service.localTimezoneIdentifier, 'Europe/London');
      expect(tz.local.name, 'Europe/London');

      // Invalid timezone leaves previous location unchanged.
      localTimeZoneId = 'Invalid/Zone';
      await expectLater(
        service.refreshLocalTimezone(),
        throwsA(isA<tz.LocationNotFoundException>()),
      );
      expect(service.localTimezoneIdentifier, 'Europe/London');
      expect(tz.local.name, 'Europe/London');
    });
  });
}
