import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:student_app_project/core/notifications/notification_service.dart';

/// Shared application-scoped [NotificationService] instance.
final notificationServiceProvider = Provider<NotificationService>((ref) {
  return NotificationService();
});
