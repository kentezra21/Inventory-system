import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/providers.dart';

/// Which app is running; each app overrides [clientAppProvider] with its own.
enum ClientApp { pos, inventory }

/// Null (the default) turns telemetry off, e.g. in widget tests.
final clientAppProvider = Provider<ClientApp?>((ref) => null);

/// The app's reporter, or null when telemetry is off.
final Provider<TelemetryReporter?> telemetryProvider = Provider<TelemetryReporter?>((ref) {
  final app = ref.watch(clientAppProvider);
  if (app == null) return null;
  final reporter = TelemetryReporter(
    app: app,
    send: (body) => ref
        .read(apiClientProvider)
        .dio
        .post<void>(
          '/telemetry',
          data: body,
          options: Options(extra: {TelemetryReporter.ownRequest: true}),
        ),
    signedIn: () => ref.read(sessionStoreProvider).current != null,
  );
  ref.onDispose(reporter.dispose);
  return reporter;
});

/// Collects network failures and crashes, and tells the shop's server the
/// app is in use. The server passes it all on to the developer's console.
///
/// Reports are buffered: while the device is offline or signed out they wait,
/// the same problem is counted rather than stored twice, and the buffer is
/// capped so a long outage can't grow it without bound.
class TelemetryReporter {
  TelemetryReporter({
    required this.app,
    required this.send,
    required this.signedIn,
    this.flushEvery = const Duration(minutes: 1),
    this.pingEvery = const Duration(minutes: 5),
    this.maxPending = 100,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final ClientApp app;
  final Duration flushEvery;
  final Duration pingEvery;
  final int maxPending;

  /// Posts one report to the shop's server.
  final Future<void> Function(Map<String, Object?> body) send;

  /// Whether someone is signed in; reports need a session.
  final bool Function() signedIn;
  final DateTime Function() _clock;

  /// Marks the reporter's own requests, so a failed report isn't reported.
  static const ownRequest = 'telemetry';

  static const version = String.fromEnvironment('APP_VERSION', defaultValue: '1.0.0');

  /// "android", "ios", "windows", "web" and so on.
  static String get platform => kIsWeb ? 'web' : defaultTargetPlatform.name;

  final _pending = <String, _Pending>{}; // insertion-ordered: oldest first
  Timer? _flushTimer;
  Timer? _pingTimer;
  AppLifecycleListener? _lifecycle;
  var _pingDue = true;
  var _sending = false;
  var _dropped = 0;

  /// Problems waiting to be sent, for tests and diagnostics.
  int get pendingCount => _pending.length;

  /// Starts the timers. Call once, after the app's bindings exist.
  void start() {
    _flushTimer ??= Timer.periodic(flushEvery, (_) => flush());
    _pingTimer ??= Timer.periodic(pingEvery, (_) {
      _pingDue = true;
      flush();
    });
    // Send what we have when the app goes to the background: it may be killed.
    _lifecycle ??= AppLifecycleListener(onPause: flush, onHide: flush, onResume: () => _pingDue = true);
    unawaited(flush());
  }

  void dispose() {
    _flushTimer?.cancel();
    _pingTimer?.cancel();
    _lifecycle?.dispose();
  }

  /// Hooks Flutter's and the platform's error handlers. Earlier handlers
  /// (like the red error screen in debug) still run.
  void captureErrors() {
    final previousFlutter = FlutterError.onError;
    FlutterError.onError = (details) {
      recordException(details.exception, details.stack);
      previousFlutter?.call(details);
    };
    final dispatcher = PlatformDispatcher.instance;
    final previousPlatform = dispatcher.onError;
    dispatcher.onError = (error, stack) {
      recordException(error, stack);
      return previousPlatform?.call(error, stack) ?? false;
    };
  }

  /// A Dio interceptor that records failed requests.
  Interceptor get interceptor => InterceptorsWrapper(
    onError: (e, handler) {
      recordNetwork(e);
      handler.next(e);
    },
  );

  /// Records a request that failed for network reasons or a server error.
  /// Client errors (4xx) are the app's normal flow and are not recorded.
  void recordNetwork(DioException e) {
    if (e.requestOptions.extra[ownRequest] == true) return;
    final message = describeNetworkError(e);
    if (message != null) _add('network_error', message);
  }

  void recordException(Object error, StackTrace? stack) {
    try {
      _add('exception', describeException(error, stack));
    } catch (_) {
      // Reporting must never be the thing that crashes the app.
    }
  }

  /// Sends something a person typed, at once. True when the shop's server
  /// has it; false when it's kept to send once the device is connected.
  Future<bool> reportIssue(String text) async {
    final message = text.length > 500 ? text.substring(0, 500) : text;
    _add('user_report', message);
    await flush();
    return !_pending.containsKey('user_report|$message');
  }

  void _add(String kind, String message) {
    final now = _clock().toUtc();
    final key = '$kind|$message';
    final existing = _pending.remove(key);
    if (existing != null) {
      existing
        ..count += 1
        ..lastAt = now;
      _pending[key] = existing; // most recent last
      return;
    }
    if (_pending.length >= maxPending) {
      _pending.remove(_pending.keys.first);
      _dropped++;
    }
    _pending[key] = _Pending(kind, message, now);
  }

  /// Sends the buffer (and a usage ping when one is due). Failures keep the
  /// buffer for the next attempt.
  Future<void> flush() async {
    if (_sending || !signedIn()) return;
    if (_pending.isEmpty && _dropped == 0 && !_pingDue) return;
    _sending = true;
    final batch = _pending.values.toList();
    final dropped = _dropped;
    final ping = _pingDue;
    try {
      await send({
        'app': app.name,
        'ping': ping,
        'events': [
          for (final p in batch) p.toJson(),
          if (dropped > 0)
            {
              'kind': 'exception',
              'message': 'Telemetry buffer full: $dropped older reports dropped while offline',
              'count': 1,
              'platform': platform,
              'app_version': version,
            },
        ],
      });
      // Remove only what was sent; new reports may have arrived meanwhile.
      for (final p in batch) {
        final now = _pending['${p.kind}|${p.message}'];
        if (now == null) continue;
        if (now.count == p.sentCount) {
          _pending.remove('${p.kind}|${p.message}');
        } else {
          now
            ..count -= p.sentCount
            ..firstAt = now.lastAt;
        }
      }
      _dropped -= dropped;
      if (ping) _pingDue = false;
    } catch (_) {
      // Offline or the server is down: keep everything and try again later.
    } finally {
      _sending = false;
    }
  }

  /// A short, stable description of a failed request, or null when it isn't
  /// worth reporting. Ids in the path are replaced so repeats group together.
  static String? describeNetworkError(DioException e) {
    final status = e.response?.statusCode;
    final what = switch (e.type) {
      DioExceptionType.connectionTimeout => 'Connection timed out',
      DioExceptionType.sendTimeout => 'Upload timed out',
      DioExceptionType.receiveTimeout => 'Server too slow to answer',
      DioExceptionType.transformTimeout => 'Response too slow to read',
      DioExceptionType.connectionError => 'Cannot reach the server',
      DioExceptionType.badCertificate => 'Bad TLS certificate',
      DioExceptionType.badResponse when status != null && status >= 500 => 'Server error $status',
      DioExceptionType.badResponse => null,
      DioExceptionType.cancel => null,
      DioExceptionType.unknown => 'Network error (${e.error?.runtimeType ?? 'unknown'})',
    };
    if (what == null) return null;
    return '$what · ${e.requestOptions.method} ${normalizePath(e.requestOptions.path)}';
  }

  static final _idSegment = RegExp(
    r'^([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}|\d+|demo-[\w-]+)$',
  );

  /// `/products/7c9e…/barcodes/6161100110012` → `/products/:id/barcodes/:id`.
  static String normalizePath(String path) {
    final uri = Uri.tryParse(path);
    final p = (uri?.path ?? path).replaceFirst(RegExp(r'^.*/api/v1'), '');
    return p.split('/').map((s) => _idSegment.hasMatch(s) ? ':id' : s).join('/');
  }

  /// The error's type and first line, plus the first frame in our own code.
  static String describeException(Object error, StackTrace? stack) {
    final first = error.toString().split('\n').first.trim();
    var text = first.startsWith('${error.runtimeType}') ? first : '${error.runtimeType}: $first';
    final frame = stack
        ?.toString()
        .split('\n')
        .map((l) => l.trim())
        .firstWhere(
          (l) => l.contains('package:core/') || l.contains('package:pos_app/') || l.contains('package:inventory_app/'),
          orElse: () => '',
        );
    if (frame != null && frame.isNotEmpty) {
      final at = RegExp(r'\((package:[^)]+)\)').firstMatch(frame)?.group(1) ?? frame;
      text = '$text · at $at';
    }
    return text.length > 480 ? '${text.substring(0, 480)}…' : text;
  }
}

class _Pending {
  _Pending(this.kind, this.message, DateTime at) : firstAt = at, lastAt = at;

  final String kind;
  final String message;
  int count = 1;
  DateTime firstAt;
  DateTime lastAt;

  /// The count included in the batch being sent.
  int sentCount = 0;

  Map<String, Object?> toJson() {
    sentCount = count;
    return {
      'kind': kind,
      'message': message,
      'count': count,
      'platform': TelemetryReporter.platform,
      'app_version': TelemetryReporter.version,
      'first_at': firstAt.toIso8601String(),
      'last_at': lastAt.toIso8601String(),
    };
  }
}
