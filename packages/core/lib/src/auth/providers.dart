import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../api/auth_api.dart';
import '../api/insights_api.dart';
import '../api/inventory_api.dart';
import '../api/products_api.dart';
import '../api/sales_api.dart';
import '../api/server_address.dart';
import '../api/settings_api.dart';
import '../api/sync_api.dart';
import '../config.dart';
import '../demo/demo_backend.dart';
import '../license/license.dart';
import '../models/auth_session.dart';
import '../printing/receipt_layout.dart';
import '../telemetry/telemetry.dart';
import 'session_store.dart';

/// Backend origin, e.g. `http://localhost:8080`. Override in tests.
final apiBaseUrlProvider = Provider<String>((ref) => ref.watch(serverAddressProvider));

// Demo sessions are stored separately so they never collide with real ones.
final tokenStorageProvider = Provider<TokenStorage>(
  (ref) => SecureTokenStorage(key: ApiConfig.demoMode ? 'demo_auth_session' : 'auth_session'),
);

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

final settingsApiProvider = Provider<SettingsApi>((ref) => SettingsApi(ref.watch(apiClientProvider).dio));

/// The shop's receipt header and footer, for printing.
final receiptHeaderProvider = FutureProvider<ReceiptHeader>((ref) => ref.watch(settingsApiProvider).receipt());

final reportsApiProvider = Provider<ReportsApi>((ref) => ReportsApi(ref.watch(apiClientProvider).dio));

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
    return store.load();
  }

  Future<void> login(String email, String password) async {
    final session = await ref.read(authApiProvider).login(email, password);
    await ref.read(sessionStoreProvider).save(session);
  }

  Future<void> logout() => ref.read(sessionStoreProvider).clear();
}
