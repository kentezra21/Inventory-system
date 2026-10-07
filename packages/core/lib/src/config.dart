import 'package:flutter/foundation.dart';

abstract final class ApiConfig {
  /// `--dart-define=DEMO=true` runs against the built-in `DemoBackend`
  /// instead of the real API, for UI work without Docker.
  static const demoMode = bool.fromEnvironment('DEMO');

  /// `--dart-define=SERVED_BY_SHOP=true`: a web build the shop's own server
  /// hands out (the Windows installer's). It talks to the server it was
  /// opened from, whatever its address on the shop's network.
  static const servedByShop = bool.fromEnvironment('SERVED_BY_SHOP');

  static const _fromEnv = String.fromEnvironment('API_BASE_URL');

  /// True when the address is fixed by the build, so the app doesn't offer
  /// to change it.
  static bool get fixedBaseUrl => _fromEnv.isNotEmpty || (kIsWeb && servedByShop);

  /// Set with `--dart-define=API_BASE_URL=http://192.168.1.10:8080`.
  ///
  /// Default: the address the web app was opened from when [servedByShop];
  /// otherwise `localhost`, except the Android emulator, which reaches the
  /// host machine at `10.0.2.2`. Phones choose the shop's server on the
  /// sign-in screen (see `ServerAddress`).
  static String get baseUrl {
    if (_fromEnv.isNotEmpty) return _fromEnv;
    if (kIsWeb && servedByShop) return Uri.base.origin;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) return 'http://10.0.2.2:8080';
    return 'http://localhost:8080';
  }
}
