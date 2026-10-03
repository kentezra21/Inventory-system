import 'package:flutter/foundation.dart';

abstract final class ApiConfig {
  /// `--dart-define=DEMO=true` runs against the built-in `DemoBackend`
  /// instead of the real API, for UI work without Docker.
  static const demoMode = bool.fromEnvironment('DEMO');

  /// Set with `--dart-define=API_BASE_URL=http://192.168.1.10:8080`.
  ///
  /// Default: `localhost` everywhere except the Android emulator, which
  /// reaches the host machine at `10.0.2.2`. Physical phones need the PC's
  /// LAN IP.
  static String get baseUrl {
    const fromEnv = String.fromEnvironment('API_BASE_URL');
    if (fromEnv.isNotEmpty) return fromEnv;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) return 'http://10.0.2.2:8080';
    return 'http://localhost:8080';
  }
}
