import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../api/auth_api.dart';
import '../api/insights_api.dart';
import '../api/inventory_api.dart';
import '../api/pro_ops_api.dart';
import '../api/products_api.dart';
import '../api/push_api.dart';
import '../api/sales_api.dart';
import '../api/server_address.dart';
import '../api/settings_api.dart';
import '../api/staff_api.dart';
import '../api/sync_api.dart';
import '../config.dart';
import '../demo/demo_backend.dart';
import '../license/license.dart';
import '../models/auth_session.dart';
import '../models/user.dart';
import '../printing/receipt_layout.dart';
import '../telemetry/telemetry.dart';
import 'saved_shops.dart';
import 'session_store.dart';

/// Backend origin, e.g. `http://localhost:8080`. Override in tests.
final apiBaseUrlProvider = Provider<String>((ref) => ref.watch(serverAddressProvider));

// Demo sessions are stored separately so they never collide with real ones.
// Phones and PCs keep a session per shop, so an owner can switch shops.
final tokenStorageProvider = Provider<TokenStorage>((ref) {
  if (ApiConfig.demoMode) return SecureTokenStorage(key: 'demo_auth_session');
  if (ServerAddress.changeable) return sessionStorageFor(ref.watch(serverAddressProvider));
  return SecureTokenStorage();
});

final sessionStoreProvider = Provider<SessionStore>((ref) {
  final store = SessionStore(ref.watch(tokenStorageProvider));
  ref.onDispose(store.dispose);
  return store;
});

final Provider<ApiClient> apiClientProvider = Provider<ApiClient>((ref) {
  final ApiClient client;
  final device = ref.watch(deviceIdentityProvider);
  if (ApiConfig.demoMode) {
    const plan = String.fromEnvironment('DEMO_PLAN');
    const billing = String.fromEnvironment('DEMO_BILLING', defaultValue: 'active');
    final demo = DemoBackend(plan: plan.isEmpty ? null : plan, billing: billing);
    client = ApiClient(
      baseUrl: 'http://demo',
      sessions: ref.watch(sessionStoreProvider),
      dio: Dio()..httpClientAdapter = demo,
      plainDio: Dio()..httpClientAdapter = demo,
      deviceId: () => device.id,
    );
  } else {
    client = ApiClient(
      baseUrl: ref.watch(apiBaseUrlProvider),
      sessions: ref.watch(sessionStoreProvider),
      deviceId: () => device.id,
    );
  }
  // Failed requests are reported to the developer console (when enabled).
  final telemetry = ref.watch(telemetryProvider);
  if (telemetry != null) client.dio.interceptors.add(telemetry.interceptor);
  return client;
});

final authApiProvider = Provider<AuthApi>((ref) => AuthApi(ref.watch(apiClientProvider).dio));

final productsApiProvider = Provider<ProductsApi>((ref) => ProductsApi(ref.watch(apiClientProvider).dio));

final inventoryApiProvider = Provider<InventoryApi>((ref) => InventoryApi(ref.watch(apiClientProvider).dio));

final salesApiProvider = Provider<SalesApi>((ref) => SalesApi(ref.watch(apiClientProvider).dio));

final syncApiProvider = Provider<SyncApi>((ref) => SyncApi(ref.watch(apiClientProvider).dio));

final insightsApiProvider = Provider<InsightsApi>((ref) => InsightsApi(ref.watch(apiClientProvider).dio));

final staffApiProvider = Provider<StaffApi>((ref) => StaffApi(ref.watch(apiClientProvider).dio));

final pushApiProvider = Provider<PushApi>((ref) => PushApi(ref.watch(apiClientProvider).dio));

/// Work to do while still signed in, just before signing out (such as
/// telling the shop to stop sending this phone alerts).
class SignOutHooks {
  final _hooks = <Future<void> Function()>[];

  void add(Future<void> Function() hook) => _hooks.add(hook);
  void remove(Future<void> Function() hook) => _hooks.remove(hook);

  /// Runs every hook; a slow or failing one never stops the sign-out.
  Future<void> run() async {
    for (final hook in List.of(_hooks)) {
      try {
        await hook().timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
  }
}

final signOutHooksProvider = Provider<SignOutHooks>((ref) => SignOutHooks());

final settingsApiProvider = Provider<SettingsApi>((ref) => SettingsApi(ref.watch(apiClientProvider).dio));

/// The shop's receipt header and footer, for printing.
final receiptHeaderProvider = FutureProvider<ReceiptHeader>((ref) => ref.watch(settingsApiProvider).receipt());

final reportsApiProvider = Provider<ReportsApi>((ref) => ReportsApi(ref.watch(apiClientProvider).dio));

final creditApiProvider = Provider<CreditApi>((ref) => CreditApi(ref.watch(apiClientProvider).dio));

final shiftsApiProvider = Provider<ShiftsApi>((ref) => ShiftsApi(ref.watch(apiClientProvider).dio));

final periodReportsApiProvider = Provider<PeriodReportsApi>(
  (ref) => PeriodReportsApi(ref.watch(apiClientProvider).dio),
);

/// The signed-in session, or null when logged out.
final authControllerProvider = AsyncNotifierProvider<AuthController, AuthSession?>(AuthController.new);

class AuthController extends AsyncNotifier<AuthSession?> {
  StreamSubscription<AuthSession?>? _sub;

  @override
  Future<AuthSession?> build() async {
    final store = ref.watch(sessionStoreProvider);
    // Follow token refreshes and forced logouts made by the API client.
    _sub = store.changes.listen((s) => state = AsyncData(s));
    ref.onDispose(() => _sub?.cancel());
    final session = await store.load();
    // Signed in before this device kept a list of shops: add this one.
    if (session != null && ServerAddress.changeable && ref.read(currentShopProvider) == null) {
      await _rememberShop(session.user.email);
    }
    return session;
  }

  Future<void> login(String email, String password) async {
    final session = await ref.read(authApiProvider).login(email, password);
    // The shop is saved first: the POS opens its offline sales by shop.
    await _rememberShop(session.user.email);
    await ref.read(sessionStoreProvider).save(session);
  }

  /// Creates an employee account with a manager's join code, and signs in.
  Future<void> join({
    required String code,
    required String name,
    required String email,
    required String password,
  }) async {
    final session = await ref.read(authApiProvider).join(code: code, name: name, email: email, password: password);
    await _rememberShop(session.user.email);
    await ref.read(sessionStoreProvider).save(session);
  }

  /// Changes the signed-in person's password and keeps this device signed in
  /// with the new session; every other device is signed out.
  Future<void> changePassword({required String current, required String newPassword}) async {
    final session = await ref.read(authApiProvider).changePassword(current: current, newPassword: newPassword);
    await ref.read(sessionStoreProvider).save(session);
  }

  /// Sets a new password for an owner who forgot theirs, with a reset code
  /// from NK Flow, and signs them in.
  Future<void> ownerReset({required String email, required String code, required String newPassword}) async {
    final session = await ref.read(authApiProvider).ownerReset(email: email, code: code, newPassword: newPassword);
    await _rememberShop(session.user.email);
    await ref.read(sessionStoreProvider).save(session);
  }

  /// Adds the shop just signed in to the device's list of shops.
  Future<void> _rememberShop(String email) async {
    if (!ServerAddress.changeable) return;
    final url = ref.read(serverAddressProvider);
    final shops = ref.read(savedShopsProvider.notifier);
    // Its name is looked up by the shop switcher once signed in.
    await shops.remember(url, email: email);
  }

  /// Re-reads the signed-in user, to pick up changes a manager made (such as
  /// Inventory access). Returns the user, or null when signed out.
  Future<User?> refreshUser() async {
    final store = ref.read(sessionStoreProvider);
    final session = store.current;
    if (session == null) return null;
    final user = await ref.read(authApiProvider).me();
    final now = store.current;
    if (now == null || now.user.id != user.id) return now?.user;
    if (now.user.inventoryAccess != user.inventoryAccess ||
        now.user.active != user.active ||
        now.user.canScan != user.canScan) {
      await store.save(
        AuthSession(accessToken: now.accessToken, refreshToken: now.refreshToken, expiresAt: now.expiresAt, user: user),
      );
    }
    return user;
  }

  Future<void> logout() async {
    await ref.read(signOutHooksProvider).run();
    await ref.read(sessionStoreProvider).clear();
  }
}
