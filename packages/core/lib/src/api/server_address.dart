import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/session_store.dart';
import '../config.dart';

/// Turns what someone types or scans into a server origin:
/// "192.168.1.20" → "http://192.168.1.20:8080";
/// "http://192.168.1.20:8080/pos/" (the QR code on the shop's PC) → "http://192.168.1.20:8080";
/// "duka.example.com" (a hosted shop) → "https://duka.example.com".
/// Null when it isn't an address.
String? normalizeServerUrl(String input) {
  var s = input.trim();
  if (s.isEmpty) return null;
  if (!s.contains('://')) s = '${_looksHosted(s) ? 'https' : 'http'}://$s';
  final uri = Uri.tryParse(s);
  if (uri == null || uri.host.isEmpty || (uri.scheme != 'http' && uri.scheme != 'https')) return null;
  // Host names and IP addresses only: a typed sentence isn't an address.
  if (!RegExp(r'^[A-Za-z0-9.:\[\]-]+$').hasMatch(uri.host)) return null;
  // Uri drops a typed default port (":80"), so read it from the text.
  final typed = RegExp(r'://[^/?#@]*:(\d+)').firstMatch(s)?.group(1);
  final port = typed != null ? int.parse(typed) : (uri.scheme == 'https' ? 443 : 8080);
  final defaultPort = (uri.scheme == 'http' && port == 80) || (uri.scheme == 'https' && port == 443);
  return '${uri.scheme}://${uri.host}${defaultPort ? '' : ':$port'}';
}

/// Whether a typed address without http:// or https:// names a hosted shop
/// (a domain on the internet, reached over HTTPS) rather than a computer on
/// the shop's network: no port, not an IP address, and not a local name.
bool _looksHosted(String typed) {
  final host = typed.split(RegExp(r'[/?#]')).first.toLowerCase();
  if (host.contains(':') || !host.contains('.')) return false;
  if (RegExp(r'^\d+(\.\d+){3}$').hasMatch(host)) return false;
  const local = ['.local', '.lan', '.home', '.internal', '.localhost', '.home.arpa'];
  return !local.any(host.endsWith);
}

/// Where this device keeps the shop server's address.
final serverAddressStorageProvider = Provider<TokenStorage?>(
  (ref) => SecureTokenStorage(key: ApiConfig.demoMode ? 'demo_server_address' : 'server_address'),
);

/// The shop server this app talks to. Web apps served by the shop's server
/// use the address they were opened from; phones and PCs keep the address
/// they were set up with (typed, or scanned from the shop's PC).
final serverAddressProvider = NotifierProvider<ServerAddress, String>(ServerAddress.new);

class ServerAddress extends Notifier<String> {
  @override
  String build() => ApiConfig.baseUrl;

  /// Whether the person may change the address here.
  static bool get changeable => !kIsWeb && !ApiConfig.demoMode && !ApiConfig.fixedBaseUrl;

  /// Reads the saved address; call once at start-up.
  Future<void> load() async {
    if (!changeable) return;
    try {
      final saved = await ref.read(serverAddressStorageProvider)?.read();
      if (saved != null && normalizeServerUrl(saved) != null) state = normalizeServerUrl(saved)!;
    } catch (_) {
      // No secure storage: keep the default.
    }
  }

  /// Checks a server answers at [input], then switches to it. Throws a
  /// [ServerAddressException] saying what's wrong.
  Future<String> change(String input, {Dio? dio}) async {
    final url = normalizeServerUrl(input);
    if (url == null) {
      throw const ServerAddressException('Enter the address shown on the shop’s computer, like 192.168.1.20.');
    }
    final client =
        dio ?? Dio(BaseOptions(connectTimeout: const Duration(seconds: 5), receiveTimeout: const Duration(seconds: 5)));
    try {
      final res = await client.get<dynamic>('$url/healthz');
      if (res.statusCode != 200) {
        throw const ServerAddressException('That address answered, but isn’t an NK Flow server.');
      }
    } on DioException {
      throw ServerAddressException(
        url.startsWith('https://')
            ? 'Couldn’t reach an NK Flow server at $url. Check this device is online and the address is right.'
            : 'Couldn’t reach an NK Flow server at $url. Check this device is on the shop’s Wi-Fi and the shop’s computer is on.',
      );
    }
    await switchTo(url);
    return url;
  }

  /// Switches to a shop already set up on this device, without checking it
  /// answers first (it may be offline; the till still works).
  Future<void> switchTo(String url) async {
    state = url;
    try {
      await ref.read(serverAddressStorageProvider)?.write(url);
    } catch (_) {}
  }
}

class ServerAddressException implements Exception {
  const ServerAddressException(this.message);

  final String message;

  @override
  String toString() => message;
}
