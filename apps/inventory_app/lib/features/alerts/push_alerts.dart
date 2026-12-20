import 'dart:async';

import 'package:core/core.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../router.dart';
import 'system_notifier.dart';

/// The Firebase project the app gets alerts through, given at build time
/// (build-android.ps1 -FirebaseConfig google-services.json). Without it the
/// app builds and works as before, without push alerts.
abstract final class FirebaseConfig {
  static const apiKey = String.fromEnvironment('FIREBASE_API_KEY');
  static const appId = String.fromEnvironment('FIREBASE_APP_ID');
  static const senderId = String.fromEnvironment('FIREBASE_SENDER_ID');
  static const projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');

  static bool get configured => apiKey.isNotEmpty && appId.isNotEmpty && senderId.isNotEmpty && projectId.isNotEmpty;

  static FirebaseOptions get options =>
      const FirebaseOptions(apiKey: apiKey, appId: appId, messagingSenderId: senderId, projectId: projectId);
}

/// Push alerts run on phones built with a Firebase project.
bool get pushSupported =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) &&
    FirebaseConfig.configured;

/// Whether this phone is registered for push alerts with the shop. While it
/// is, alerts reach it through Firebase when the app isn't open.
final pushActiveProvider = NotifierProvider<PushActive, bool>(PushActive.new);

class PushActive extends Notifier<bool> {
  @override
  bool build() => false;

  // ignore: use_setters_to_change_properties
  void set(bool on) => state = on;
}

/// The Android channel stock alerts use, from the app and from Firebase
/// (the manifest names it as Firebase's default).
const stockAlertsChannel = AndroidNotificationChannel(
  'stock_alerts',
  'Stock alerts',
  description: 'Products running low or out of stock',
  importance: Importance.high,
);

/// Whether this phone gets sales alerts (Pro), as the shop last said: on for
/// the owner, off for managers, until changed in the settings menu.
final salesAlertsProvider = NotifierProvider<SalesAlerts, bool>(SalesAlerts.new);

class SalesAlerts extends Notifier<bool> {
  @override
  bool build() => false;

  // ignore: use_setters_to_change_properties
  void set(bool on) => state = on;
}

/// This phone's Firebase token while it's registered, for changing its choice.
String? _registeredToken;

/// Turns this phone's sales alerts on or off with the shop.
Future<void> setSalesAlerts(ProviderContainer c, bool on) async {
  final token = _registeredToken;
  if (token == null) return;
  final now = await c.read(pushApiProvider).register(token, platform: defaultTargetPlatform.name, sales: on);
  c.read(salesAlertsProvider.notifier).set(now);
}

/// The Android channel sales alerts use, separate from stock alerts so a
/// phone can silence one and not the other.
const salesAlertsChannel = AndroidNotificationChannel(
  'sales_alerts',
  'Sales alerts',
  description: 'Each sale, and the day\'s total so far',
);

/// The notification id of the day's sales alert, which each sale updates.
const salesNotificationId = 7000;

/// The notification id for a product, the same one the in-app stock watcher
/// uses, so the two never show the same alert twice.
int stockNotificationId(String productId) => productId.hashCode & 0x7fffffff;

/// Registers this phone for alerts while an owner, admin or manager is
/// signed in and the plan includes phone alerts (Pro), and unregisters it on
/// sign-out. Tapping a stock alert opens the product; a sales alert, the
/// dashboard.
class PushAlerts extends ConsumerStatefulWidget {
  const PushAlerts({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<PushAlerts> createState() => _PushAlertsState();
}

class _PushAlertsState extends ConsumerState<PushAlerts> {
  final _subs = <StreamSubscription<Object?>>[];
  Future<void>? _firebase;
  String? _token;
  String? _registeredFor; // "<shop>|<user>|<token>"
  SignOutHooks? _hooks;

  @override
  void initState() {
    super.initState();
    if (!pushSupported) return;
    final hooks = ref.read(signOutHooksProvider);
    hooks.add(_unregister);
    _hooks = hooks;
    ref.listenManual(authControllerProvider, (_, _) => _sync());
    ref.listenManual(licenseInfoProvider, (_, _) => _sync(), fireImmediately: true);
  }

  @override
  void dispose() {
    _hooks?.remove(_unregister);
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    super.dispose();
  }

  Future<void> _start() async {
    await Firebase.initializeApp(options: FirebaseConfig.options);
    final android = FlutterLocalNotificationsPlugin()
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(stockAlertsChannel);
    await android?.createNotificationChannel(salesAlertsChannel);
    final messaging = FirebaseMessaging.instance;
    _subs
      ..add(
        messaging.onTokenRefresh.listen((t) {
          _token = t;
          _sync();
        }),
      )
      // In the app, show it like the app's own alerts (same id: no doubles).
      ..add(FirebaseMessaging.onMessage.listen(_showInApp))
      ..add(FirebaseMessaging.onMessageOpenedApp.listen(_open));
    final initial = await messaging.getInitialMessage();
    if (initial != null) _open(initial);
  }

  Future<void> _sync() async {
    final user = ref.read(authControllerProvider).value?.user;
    final license = ref.read(licenseInfoProvider);
    final wanted =
        user != null &&
        user.role.canViewDashboard &&
        (license.has(Feature.lowStockPush) || license.has(Feature.salesPush));
    if (!wanted) {
      if (user != null) await _unregister(); // e.g. the plan went down to Basic
      return;
    }
    try {
      await (_firebase ??= _start());
      final settings = await FirebaseMessaging.instance.requestPermission();
      if (settings.authorizationStatus == AuthorizationStatus.denied) return;
      final token = _token ??= await FirebaseMessaging.instance.getToken();
      if (token == null) return;
      final key = '${ref.read(serverAddressProvider)}|${user.id}|$token';
      if (key == _registeredFor) return;
      final sales = await ref.read(pushApiProvider).register(token, platform: defaultTargetPlatform.name);
      _registeredFor = key;
      _registeredToken = token;
      if (mounted) {
        ref.read(pushActiveProvider.notifier).set(true);
        ref.read(salesAlertsProvider.notifier).set(sales);
      }
    } catch (e) {
      // No alerts this time (offline, or Google Play services missing); the
      // in-app watcher still works. Tried again on the next change.
      debugPrint('Push alerts: $e');
    }
  }

  Future<void> _unregister() async {
    final token = _token;
    _registeredFor = null;
    _registeredToken = null;
    if (mounted) ref.read(pushActiveProvider.notifier).set(false);
    if (token != null) await ref.read(pushApiProvider).unregister(token);
  }

  void _showInApp(RemoteMessage m) {
    final n = m.notification;
    if (n == null) return;
    final product = m.data['product_id'] as String?;
    final id = m.data['type'] == 'sale.created'
        ? salesNotificationId
        : product == null
        ? m.hashCode & 0x7fffffff
        : stockNotificationId(product);
    ref.read(systemNotifierProvider).show(id, n.title ?? '', n.body ?? '');
  }

  void _open(RemoteMessage m) {
    final product = m.data['product_id'] as String?;
    if (m.data['type'] == 'sale.created') {
      ref.read(routerProvider).go('/dashboard');
    } else if (product != null) {
      ref.read(routerProvider).go('/products/$product');
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
