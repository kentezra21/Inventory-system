import 'dart:async';
import 'dart:convert';

import 'package:core/core.dart' show ApiException, TokenStorage, SecureTokenStorage;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'demo_control.dart';
import 'models.dart';

abstract final class ConsoleConfig {
  /// `--dart-define=DEMO=true` runs against built-in sample shops.
  static const demoMode = bool.fromEnvironment('DEMO');

  /// `--dart-define=CONTROL_URL=https://control.example.com`. Defaults to the
  /// local Docker stack (the Android emulator reaches the PC at 10.0.2.2).
  static String get baseUrl {
    const fromEnv = String.fromEnvironment('CONTROL_URL');
    if (fromEnv.isNotEmpty) return fromEnv;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) return 'http://10.0.2.2:8090';
    return 'http://localhost:8090';
  }

  /// Where shops and their owners reach the console: the Get NK Flow page and
  /// its downloads, in the links sent with sign-up codes.
  /// `--dart-define=PUBLIC_CONSOLE_URL=https://console.example.com`; defaults
  /// to [baseUrl]. It differs when the developer's own address is private,
  /// such as localhost or the tailnet.
  static String get publicUrl {
    const fromEnv = String.fromEnvironment('PUBLIC_CONSOLE_URL');
    return fromEnv.isNotEmpty ? fromEnv : baseUrl;
  }
}

/// Where the developer's session is kept between launches.
final consoleStorageProvider = Provider<TokenStorage>(
  (ref) => SecureTokenStorage(key: ConsoleConfig.demoMode ? 'demo_console_session' : 'console_session'),
);

/// The HTTP client; tests override it with one on a fake adapter.
final consoleDioProvider = Provider<Dio>((ref) {
  final dio = Dio();
  if (ConsoleConfig.demoMode) dio.httpClientAdapter = DemoControl();
  return dio;
});

final consoleApiProvider = Provider<ConsoleApi>((ref) {
  final api = ConsoleApi(
    ref.watch(consoleDioProvider),
    baseUrl: ConsoleConfig.demoMode ? 'http://demo' : ConsoleConfig.baseUrl,
  );
  // A rejected session (expired, or the account removed) signs the developer out.
  api.onUnauthorized = () => ref.read(sessionProvider.notifier).signOut();
  return api;
});

/// The signed-in developer, or null.
final sessionProvider = AsyncNotifierProvider<SessionController, ConsoleSession?>(SessionController.new);

class SessionController extends AsyncNotifier<ConsoleSession?> {
  @override
  Future<ConsoleSession?> build() async {
    try {
      final raw = await ref.read(consoleStorageProvider).read();
      if (raw == null) return null;
      final s = ConsoleSession.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      if (s.expired) return null;
      ref.read(consoleApiProvider).token = s.token;
      return s;
    } catch (_) {
      return null; // unreadable storage: sign in again
    }
  }

  Future<void> signIn(String email, String password) async {
    final s = await ref.read(consoleApiProvider).login(email, password);
    ref.read(consoleApiProvider).token = s.token;
    await ref.read(consoleStorageProvider).write(jsonEncode(s.toJson()));
    state = AsyncData(s);
  }

  Future<void> signOut() async {
    ref.read(consoleApiProvider).token = null;
    await ref.read(consoleStorageProvider).delete();
    state = const AsyncData(null);
  }
}

class ConsoleApi {
  ConsoleApi(this._dio, {required String baseUrl}) {
    _dio.options
      ..baseUrl = '$baseUrl/control/v1'
      ..connectTimeout = const Duration(seconds: 10)
      ..receiveTimeout = const Duration(seconds: 20)
      ..contentType = Headers.jsonContentType;
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) {
          if (token != null) o.headers['Authorization'] = 'Bearer $token';
          h.next(o);
        },
        onError: (e, h) {
          if (e.response?.statusCode == 401 && !e.requestOptions.path.startsWith('/auth/')) {
            onUnauthorized?.call();
          }
          h.next(e);
        },
      ),
    );
  }

  final Dio _dio;
  String? token;
  void Function()? onUnauthorized;

  Future<ConsoleSession> login(String email, String password) => _call(() async {
    final res = await _dio.post<Map<String, dynamic>>('/auth/login', data: {'email': email, 'password': password});
    return ConsoleSession.fromJson(res.data!);
  });

  Map<String, Object> get _clock => {'utc_offset': DateTime.now().timeZoneOffset.inMinutes};

  Future<Overview> overview() => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/overview', queryParameters: _clock);
    return Overview.fromJson(res.data!);
  });

  Future<List<Installation>> installations() => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/installations');
    return (res.data!['items'] as List).map((e) => Installation.fromJson(e as Map<String, dynamic>)).toList();
  });

  Future<ShopDetail> shop(String id) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/installations/$id', queryParameters: _clock);
    return ShopDetail.fromJson(res.data!);
  });

  /// Registers a shop. Its sign-up code is returned once: it can't be read again.
  /// [business] puts it under an owner's business: an existing one's name
  /// adds it there, a new name makes one.
  Future<(Installation, NewSignupCode)> createShop(String name, String contact, {String business = ''}) =>
      _call(() async {
        final res = await _dio.post<Map<String, dynamic>>(
          '/installations',
          data: {'name': name, 'contact': contact, 'business': business},
        );
        return (
          Installation.fromJson(res.data!['installation'] as Map<String, dynamic>),
          NewSignupCode.fromJson(res.data!),
        );
      });

  /// A new sign-up code for a shop. Earlier unused codes stop working; when
  /// this one is used, the server the shop had before is disconnected.
  Future<NewSignupCode> newSignupCode(String id) => _call(() async {
    final res = await _dio.post<Map<String, dynamic>>('/installations/$id/signup-code');
    return NewSignupCode.fromJson(res.data!);
  });

  /// A one-time code that lets [id]'s owner, who forgot their password, choose
  /// a new one on the sign-in screen within 24 hours. Earlier unused codes stop
  /// working.
  Future<NewSignupCode> newOwnerReset(String id) => _call(() async {
    final res = await _dio.post<Map<String, dynamic>>('/installations/$id/owner-reset');
    return NewSignupCode(
      code: res.data!['reset_code'] as String,
      expiresAt: DateTime.parse(res.data!['expires_at'] as String),
    );
  });

  Future<void> dismissCopyWarning(String id) => _call(() async {
    await _dio.post<void>('/installations/$id/dismiss-copy-warning');
  });

  /// An empty [business] takes the shop out of its business.
  Future<void> updateShop(String id, String name, String contact, {String business = ''}) => _call(() async {
    await _dio.patch<void>('/installations/$id', data: {'name': name, 'contact': contact, 'business': business});
  });

  /// Renames a business, for all its shops.
  Future<void> renameBusiness(String id, String name) => _call(() async {
    await _dio.patch<void>('/businesses/$id', data: {'name': name});
  });

  Future<void> deleteShop(String id) => _call(() async {
    await _dio.delete<void>('/installations/$id');
  });

  Future<String> rotateToken(String id) => _call(() async {
    final res = await _dio.post<Map<String, dynamic>>('/installations/$id/token');
    return res.data!['token'] as String;
  });

  Future<PlanCatalog> plans() => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/plans');
    return PlanCatalog.fromJson(res.data!);
  });

  /// Replaces a shop's plan, switches and billing; the shop picks it up
  /// within a minute.
  Future<Installation> setSubscription(String id, Subscription sub) => _call(() async {
    final res = await _dio.put<Map<String, dynamic>>('/installations/$id/subscription', data: sub.toJson());
    return Installation.fromJson(res.data!);
  });

  /// Extends the paid period by [months] and lifts a suspension.
  Future<DateTime> recordPayment(String id, int months, String note) => _call(() async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/installations/$id/payments',
      data: {'months': months, 'note': note},
    );
    return DateTime.parse(res.data!['paid_until'] as String);
  });

  Future<List<ErrorGroup>> errors({String? kind, String? app, int days = 7}) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/errors',
      queryParameters: {'days': days, 'kind': ?kind, 'app': ?app},
    );
    return (res.data!['items'] as List).map((e) => ErrorGroup.fromJson(e as Map<String, dynamic>)).toList();
  });

  /// Where alerts go: empty when no channel is set up.
  Future<String> alertChannel() => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/alerts');
    return res.data!['channel'] as String? ?? '';
  });

  Future<void> testAlert() => _call(() async {
    await _dio.post<void>('/alerts/test');
  });

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }
}
