import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Shows notifications in the phone's notification shade. Phones only:
/// web and desktop rely on in-app snackbars.
///
/// These are local notifications raised while the app is running (or was
/// recently backgrounded). Alerts while the app is fully closed need push
/// messaging (Firebase Cloud Messaging), which needs a Firebase project.
abstract class SystemNotifier {
  Future<void> show(int id, String title, String body);
}

final systemNotifierProvider = Provider<SystemNotifier>((ref) {
  final supported =
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);
  return supported ? LocalSystemNotifier() : const NoSystemNotifier();
});

class NoSystemNotifier implements SystemNotifier {
  const NoSystemNotifier();

  @override
  Future<void> show(int id, String title, String body) async {}
}

class LocalSystemNotifier implements SystemNotifier {
  final _plugin = FlutterLocalNotificationsPlugin();
  Future<bool>? _ready;

  static const _channel = AndroidNotificationDetails(
    'stock_alerts',
    'Stock alerts',
    channelDescription: 'Products running low or out of stock',
    importance: Importance.high,
    priority: Priority.high,
  );

  /// Initializes once and asks for permission (Android 13+, iOS).
  Future<bool> _init() async {
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@drawable/ic_stat_nk'),
        iOS: DarwinInitializationSettings(),
      ),
    );
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    return await android?.requestNotificationsPermission() ?? true;
  }

  @override
  Future<void> show(int id, String title, String body) async {
    try {
      if (!await (_ready ??= _init())) return;
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: const NotificationDetails(android: _channel, iOS: DarwinNotificationDetails()),
      );
    } catch (e) {
      // A notification failing must never break the app; the snackbar still shows.
      debugPrint('Stock alert notification failed: $e');
    }
  }
}
