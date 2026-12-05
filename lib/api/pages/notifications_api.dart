part of '../../services/api_service.dart';

/// Push Notifications API methods for [ApiService].
mixin NotificationsApiMixin on ApiServiceBase {
  /// Register push notification device token (FCM / APNs).
  Future<void> registerPushNotificationToken({
    required String token,
    required String platform,
    bool enabled = true,
  }) async {
    try {
      await post(ApiRoutes.notificationEndpoints, {
        'channel': 'Push',
        'address': token,
        'enabled': enabled,
      });
    } catch (e) {
      debugPrint('[API] registerPushNotificationToken warning: $e');
    }
  }
}
