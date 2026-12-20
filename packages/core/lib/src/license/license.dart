import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../api/api_exception.dart';
import '../auth/providers.dart';
import '../auth/session_store.dart';

/// Features a plan may include (keys match the server's).
abstract final class Feature {
  static const charts = 'charts';
  static const lowStockPush = 'low_stock_push';
  static const salesPush = 'sales_push';
  static const staffPerformance = 'staff_performance';
  static const productInsights = 'product_insights';
  static const expiryTracking = 'expiry_tracking';
  static const receiptArchive = 'receipt_archive';
  static const creditSales = 'credit_sales';
  static const companyInfo = 'company_info';
  static const periodReports = 'period_reports';
  static const staffHours = 'staff_hours';
  static const barcodeLabels = 'barcode_labels';
}

enum Billing {
  active,
  grace,
  locked,
  suspended,

  /// Connected to NK Flow but not activated with a sign-up code yet.
  notActivated,

  /// The shop's server hasn't reached NK Flow for a month.
  offline;

  static Billing parse(Object? v) => switch (v) {
    'grace' => grace,
    'locked' => locked,
    'suspended' => suspended,
    'not_activated' => notActivated,
    'offline' => offline,
    _ => active,
  };
}

/// The shop's plan and billing as its server enforces them, and whether this
/// device may scan.
class LicenseInfo {
  const LicenseInfo({
    required this.plan,
    required this.features,
    required this.billing,
    this.labels = const {},
    this.maxDevices = 0,
    this.devicesUsed = 0,
    this.canScan = true,
    this.daysLeft,
    this.locksOn,
    this.paidUntil,
    this.support = '',
    this.managed = false,
    this.shopName = '',
  });

  /// A shop without a control plane, or before the license is known:
  /// everything on, nothing locked.
  const LicenseInfo.unmanaged() : this(plan: 'unmanaged', features: const {}, billing: Billing.active);

  factory LicenseInfo.fromJson(Map<String, dynamic> j) {
    final l = (j['license'] as Map).cast<String, dynamic>();
    final device = (j['device'] as Map?)?.cast<String, dynamic>() ?? const {};
    final devices = (j['devices'] as Map?)?.cast<String, dynamic>() ?? const {};
    return LicenseInfo(
      plan: l['plan'] as String? ?? 'unmanaged',
      features: ((l['features'] as Map?) ?? const {}).map((k, v) => MapEntry(k as String, v == true)),
      labels: {
        for (final f in ((j['catalog'] as List?) ?? const []).cast<Map<String, dynamic>>())
          f['key'] as String: f['label'] as String,
      },
      billing: Billing.parse(l['billing']),
      maxDevices: (l['max_capture_devices'] as num?)?.toInt() ?? 0,
      devicesUsed: (devices['used'] as num?)?.toInt() ?? 0,
      canScan: device['capture'] as bool? ?? true,
      daysLeft: (l['days_left'] as num?)?.toInt(),
      locksOn: l['locks_on'] == null ? null : DateTime.tryParse(l['locks_on'] as String),
      paidUntil: l['paid_until'] == null ? null : DateTime.tryParse(l['paid_until'] as String),
      support: l['support'] as String? ?? '',
      managed: l['managed'] as bool? ?? false,
      shopName: l['shop_name'] as String? ?? '',
    );
  }

  /// `basic`, `pro` or `unmanaged`.
  final String plan;
  final Map<String, bool> features;

  /// Feature labels, for "X is part of NK Flow Pro".
  final Map<String, String> labels;
  final Billing billing;

  /// Devices allowed to scan and enter stock; 0 means no limit.
  final int maxDevices;
  final int devicesUsed;

  /// Whether this device may use the scanner and enter stock.
  final bool canScan;

  /// Days until the lock (paid days while active, grace days in grace).
  final int? daysLeft;
  final DateTime? locksOn;
  final DateTime? paidUntil;

  /// How to reach support, e.g. "Call or WhatsApp 0712 345 678".
  final String support;
  final bool managed;
  final String shopName;

  bool get isPro => plan == 'pro' || plan == 'unmanaged';
  bool get locked => billing != Billing.active && billing != Billing.grace;
  bool get inGrace => billing == Billing.grace;

  /// Unmanaged shops have every feature.
  bool has(String feature) => !managed || (features[feature] ?? false);

  String label(String feature) => labels[feature] ?? feature;
  String get planName => switch (plan) {
    'pro' => 'NK Flow Pro',
    'basic' => 'NK Flow Basic',
    _ => 'NK Flow',
  };
}

/// A scanning device registered with the shop's server.
class CaptureDevice {
  const CaptureDevice({required this.id, required this.name, required this.platform, required this.lastSeenAt});

  factory CaptureDevice.fromJson(Map<String, dynamic> j) => CaptureDevice(
    id: j['id'] as String,
    name: j['name'] as String,
    platform: j['platform'] as String? ?? '',
    lastSeenAt: DateTime.parse(j['last_seen_at'] as String).toLocal(),
  );

  final String id;
  final String name;
  final String platform;
  final DateTime lastSeenAt;
}

class LicenseApi {
  const LicenseApi(this._dio);

  final Dio _dio;

  Future<LicenseInfo> get() => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/license');
    return LicenseInfo.fromJson(res.data!);
  });

  Future<(List<CaptureDevice>, int)> devices() => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/devices');
    return _devices(res.data!);
  });

  /// Registers the device making the request (managers only).
  Future<(List<CaptureDevice>, int)> claimThisDevice(String name) => _call(() async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/devices',
      data: {'name': name, 'platform': kIsWeb ? 'web' : defaultTargetPlatform.name},
    );
    return _devices(res.data!);
  });

  Future<void> release(String id) => _call(() async {
    await _dio.delete<void>('/devices/$id');
  });

  (List<CaptureDevice>, int) _devices(Map<String, dynamic> j) => (
    (j['items'] as List).map((e) => CaptureDevice.fromJson(e as Map<String, dynamic>)).toList(),
    (j['max'] as num?)?.toInt() ?? 0,
  );

  /// Whether this shop has been activated with a sign-up code.
  Future<ActivationStatus> activation() => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/activation');
    return ActivationStatus.fromJson(res.data!);
  });

  /// Activates the shop with the sign-up code from NK Flow (owners and admins).
  Future<ActivationStatus> activate(String code) => _call(() async {
    final res = await _dio.post<Map<String, dynamic>>('/activation', data: {'code': code.trim()});
    return ActivationStatus.fromJson(res.data!);
  });

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }
}

/// How the shop's server is connected to NK Flow.
class ActivationStatus {
  const ActivationStatus({required this.state, this.shopName = '', this.activatedAt, this.manual = false});

  factory ActivationStatus.fromJson(Map<String, dynamic> j) => ActivationStatus(
    state: j['state'] as String? ?? 'unmanaged',
    shopName: j['shop_name'] as String? ?? '',
    activatedAt: j['activated_at'] == null ? null : DateTime.parse(j['activated_at'] as String).toLocal(),
    manual: j['manual'] as bool? ?? false,
  );

  /// `unmanaged`, `needs_activation` or `activated`.
  final String state;
  final String shopName;
  final DateTime? activatedAt;
  final bool manual;

  bool get activated => state == 'activated';
}

/// Formats what the person types as a sign-up code: upper case, letters and
/// digits only, in groups of four ("k7qm4x" → "K7QM-4X").
String formatSignupCode(String input) {
  final clean = input.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
  final cut = clean.length > 12 ? clean.substring(0, 12) : clean;
  final groups = [for (var i = 0; i < cut.length; i += 4) cut.substring(i, i + 4 > cut.length ? cut.length : i + 4)];
  return groups.join('-');
}

/// This install's id, sent with every request so the server knows which
/// devices may scan. It survives restarts.
class DeviceIdentity {
  DeviceIdentity(this._storage);

  final TokenStorage? _storage;

  /// Usable at once; [load] replaces it with the stored id.
  String id = const Uuid().v4();
  var _loaded = false;

  Future<void> load() async {
    if (_loaded || _storage == null) return;
    _loaded = true;
    try {
      final stored = await _storage.read();
      if (stored != null && stored.length >= 8) {
        id = stored;
      } else {
        await _storage.write(id);
      }
    } catch (_) {
      // No secure storage (some test or web setups): keep the session id.
    }
  }
}

/// Persistent storage for the device id; tests override it with memory.
final deviceIdStorageProvider = Provider<TokenStorage?>((ref) => SecureTokenStorage(key: 'device_id'));

final deviceIdentityProvider = Provider<DeviceIdentity>((ref) => DeviceIdentity(ref.watch(deviceIdStorageProvider)));

final licenseApiProvider = Provider<LicenseApi>((ref) => LicenseApi(ref.watch(apiClientProvider).dio));

/// The shop's license, fetched on sign-in and re-checked by [LicenseKeeper].
/// While it can't be fetched (offline, older server) the apps assume
/// everything is allowed: the server enforces the real limits.
final licenseProvider = AsyncNotifierProvider<LicenseController, LicenseInfo>(LicenseController.new);

class LicenseController extends AsyncNotifier<LicenseInfo> {
  @override
  Future<LicenseInfo> build() async {
    final session = ref.watch(authControllerProvider).value;
    if (session == null) return const LicenseInfo.unmanaged();
    try {
      return await ref.read(licenseApiProvider).get();
    } on ApiException {
      return state.value ?? const LicenseInfo.unmanaged();
    }
  }

  /// Fetches the license again, keeping the current one if that fails.
  Future<void> refresh() async {
    try {
      final next = await ref.read(licenseApiProvider).get();
      state = AsyncData(next);
    } on ApiException {
      // keep what we have
    }
  }
}

/// The license, or "everything allowed" while it loads.
final licenseInfoProvider = Provider<LicenseInfo>(
  (ref) => ref.watch(licenseProvider).value ?? const LicenseInfo.unmanaged(),
);

/// Whether this device may use the barcode scanner and enter stock.
final canScanProvider = Provider<bool>((ref) => ref.watch(licenseInfoProvider).canScan);
