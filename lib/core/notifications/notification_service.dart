import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

typedef TimeZoneInitializer = void Function();
typedef LocalTimeZoneProvider = Future<String> Function();

/// Sole owner of OS-level local notification operations.
///
/// This service handles plugin initialization, timezone setup, notification
/// permission checks/requests, scheduling at caller-supplied local date/times,
/// and cancellation by notification ID. It intentionally does not contain task
/// reminder policy or persistence logic.
class NotificationService {
  static const String defaultAndroidIcon = '@mipmap/ic_launcher';

  static const String audibleChannelId = 'reminders_audible';
  static const String audibleChannelName = 'Reminders';
  static const String audibleChannelDescription =
      'Audible scheduled reminder notifications.';

  static const String silentChannelId = 'reminders_silent';
  static const String silentChannelName = 'Silent Reminders';
  static const String silentChannelDescription =
      'Silent scheduled reminder notifications.';

  final FlutterLocalNotificationsPlugin _plugin;
  final TimeZoneInitializer _initializeTimeZones;
  final LocalTimeZoneProvider _getLocalTimezoneIdentifier;
  final TargetPlatform? _targetPlatformOverride;

  bool _initialized = false;
  String? _localTimezoneIdentifier;
  Future<bool>? _initializationFuture;

  NotificationService({
    FlutterLocalNotificationsPlugin? plugin,
    TimeZoneInitializer? initializeTimeZones,
    LocalTimeZoneProvider? getLocalTimezoneIdentifier,
    TargetPlatform? targetPlatform,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
       _initializeTimeZones =
           initializeTimeZones ?? tz_data.initializeTimeZones,
       _getLocalTimezoneIdentifier =
           getLocalTimezoneIdentifier ?? _defaultLocalTimezoneIdentifier,
       _targetPlatformOverride = targetPlatform;

  bool get isInitialized => _initialized;

  String? get localTimezoneIdentifier => _localTimezoneIdentifier;

  TargetPlatform get _targetPlatform =>
      _targetPlatformOverride ?? defaultTargetPlatform;

  /// Initializes the timezone database, sets [tz.local] from the device
  /// timezone, and initializes the local notifications plugin for Android and
  /// iOS.
  ///
  /// Concurrent calls share the same in-flight initialization attempt. Failed
  /// attempts leave the service uninitialized so callers can retry later.
  ///
  /// iOS permissions are intentionally not requested during initialization so
  /// callers control when the system prompt appears via [requestPermissions].
  Future<bool> initialize() {
    if (_initialized) return Future<bool>.value(true);
    final inFlight = _initializationFuture;
    if (inFlight != null) return inFlight;

    final future = _runInitialize();
    _initializationFuture = future;
    return future;
  }

  Future<bool> _runInitialize() async {
    try {
      return await _performInitialize();
    } finally {
      _initializationFuture = null;
    }
  }

  Future<bool> _performInitialize() async {
    _initializeTimeZones();
    final timeZoneIdentifier = await _getLocalTimezoneIdentifier();
    final location = tz.getLocation(timeZoneIdentifier);
    tz.setLocalLocation(location);

    const settings = InitializationSettings(
      android: AndroidInitializationSettings(defaultAndroidIcon),
      iOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestSoundPermission: false,
        requestBadgePermission: false,
      ),
    );

    final initialized = await _plugin.initialize(settings: settings) ?? false;
    _initialized = initialized;
    if (initialized) {
      _localTimezoneIdentifier = timeZoneIdentifier;
    }
    return initialized;
  }

  /// Refreshes [tz.local] from the device timezone after initialization.
  ///
  /// Returns `true` if the timezone identifier changed from the previously
  /// loaded timezone.
  Future<bool> refreshLocalTimezone() async {
    _ensureInitialized();
    final timeZoneIdentifier = await _getLocalTimezoneIdentifier();
    final location = tz.getLocation(timeZoneIdentifier);
    tz.setLocalLocation(location);
    final changed = _localTimezoneIdentifier != timeZoneIdentifier;
    _localTimezoneIdentifier = timeZoneIdentifier;
    return changed;
  }

  /// Returns the IDs of notification requests currently pending with the OS.
  Future<Set<int>> getPendingNotificationIds() async {
    _ensureInitialized();
    final pendingRequests = await _plugin.pendingNotificationRequests();
    return pendingRequests.map((request) => request.id).toSet();
  }

  /// Requests OS notification permission for the current mobile platform.
  ///
  /// Returns `false` if permission is denied, unavailable, or the platform is
  /// unsupported.
  Future<bool> requestPermissions() async {
    _ensureInitialized();
    if (kIsWeb) return false;

    return switch (_targetPlatform) {
      TargetPlatform.android =>
        await _plugin
                .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin
                >()
                ?.requestNotificationsPermission() ??
            false,
      TargetPlatform.iOS =>
        await _plugin
                .resolvePlatformSpecificImplementation<
                  IOSFlutterLocalNotificationsPlugin
                >()
                ?.requestPermissions(alert: true, badge: true, sound: true) ??
            false,
      _ => false,
    };
  }

  /// Returns whether notifications are currently enabled for the app on the
  /// current mobile platform.
  Future<bool> areNotificationsEnabled() async {
    _ensureInitialized();
    if (kIsWeb) return false;

    return switch (_targetPlatform) {
      TargetPlatform.android =>
        await _plugin
                .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin
                >()
                ?.areNotificationsEnabled() ??
            false,
      TargetPlatform.iOS =>
        (await _plugin
                    .resolvePlatformSpecificImplementation<
                      IOSFlutterLocalNotificationsPlugin
                    >()
                    ?.checkPermissions())
                ?.isEnabled ??
            false,
      _ => false,
    };
  }

  /// Schedules a single notification at [scheduledAt] interpreted in [tz.local].
  ///
  /// Non-UTC [DateTime] values preserve their wall-clock components in
  /// [tz.local]; UTC values are converted to [tz.local]. Callers are
  /// responsible for supplying a future timestamp and unique [id].
  Future<void> scheduleNotification({
    required int id,
    required String title,
    String? body,
    required DateTime scheduledAt,
    bool silent = false,
    String? payload,
    AndroidScheduleMode androidScheduleMode =
        AndroidScheduleMode.inexactAllowWhileIdle,
  }) async {
    _ensureInitialized();

    final scheduledDate = scheduledAt.isUtc
        ? tz.TZDateTime.from(scheduledAt, tz.local)
        : tz.TZDateTime(
            tz.local,
            scheduledAt.year,
            scheduledAt.month,
            scheduledAt.day,
            scheduledAt.hour,
            scheduledAt.minute,
            scheduledAt.second,
            scheduledAt.millisecond,
            scheduledAt.microsecond,
          );

    await _plugin.zonedSchedule(
      id: id,
      title: title,
      body: body,
      scheduledDate: scheduledDate,
      notificationDetails: _notificationDetails(silent: silent),
      androidScheduleMode: androidScheduleMode,
      payload: payload,
    );
  }

  /// Cancels a scheduled or displayed notification by its [id].
  Future<void> cancelNotification(int id) async {
    _ensureInitialized();
    await _plugin.cancel(id: id);
  }

  NotificationDetails _notificationDetails({required bool silent}) {
    if (silent) {
      return const NotificationDetails(
        android: AndroidNotificationDetails(
          silentChannelId,
          silentChannelName,
          channelDescription: silentChannelDescription,
          importance: Importance.low,
          priority: Priority.low,
          playSound: false,
          enableVibration: false,
          silent: true,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBanner: true,
          presentList: true,
          presentSound: false,
          interruptionLevel: InterruptionLevel.passive,
        ),
      );
    }

    return const NotificationDetails(
      android: AndroidNotificationDetails(
        audibleChannelId,
        audibleChannelName,
        channelDescription: audibleChannelDescription,
        importance: Importance.high,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
        silent: false,
      ),
      iOS: DarwinNotificationDetails(
        presentAlert: true,
        presentBanner: true,
        presentList: true,
        presentSound: true,
        interruptionLevel: InterruptionLevel.active,
      ),
    );
  }

  void _ensureInitialized() {
    if (!_initialized) {
      throw StateError(
        'NotificationService must be initialized before use.',
      );
    }
  }

  static Future<String> _defaultLocalTimezoneIdentifier() async {
    final timezoneInfo = await FlutterTimezone.getLocalTimezone();
    return timezoneInfo.identifier;
  }
}
