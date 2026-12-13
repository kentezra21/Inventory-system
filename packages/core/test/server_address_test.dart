import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('addresses typed or scanned become a server origin', () {
    expect(normalizeServerUrl('192.168.1.20'), 'http://192.168.1.20:8080');
    expect(normalizeServerUrl(' 192.168.1.20:9000 '), 'http://192.168.1.20:9000');
    expect(normalizeServerUrl('http://192.168.1.20:8080/pos/'), 'http://192.168.1.20:8080');
    expect(normalizeServerUrl('https://shop.example.com/inventory/'), 'https://shop.example.com');
    expect(normalizeServerUrl('http://duka.local:80'), 'http://duka.local');
    // A hosted shop's domain, typed without https://.
    expect(normalizeServerUrl('duka.example.com'), 'https://duka.example.com');
    expect(normalizeServerUrl(' Duka.Example.com/pos/ '), 'https://duka.example.com');
    // Computers on the shop's network stay on http and port 8080.
    expect(normalizeServerUrl('duka.local'), 'http://duka.local:8080');
    expect(normalizeServerUrl('shop-pc'), 'http://shop-pc:8080');
    expect(normalizeServerUrl('duka.example.com:8080'), 'http://duka.example.com:8080');
    expect(normalizeServerUrl(''), isNull);
    expect(normalizeServerUrl('ftp://x'), isNull);
    expect(normalizeServerUrl('not an address'), isNull);
  });

  test('a new address is checked, then used and remembered', () async {
    final storage = InMemoryTokenStorage();
    final c = ProviderContainer(overrides: [serverAddressStorageProvider.overrideWithValue(storage)]);
    addTearDown(c.dispose);
    final up = Dio()..httpClientAdapter = _Healthz(up: true);
    final down = Dio()..httpClientAdapter = _Healthz(up: false);
    final before = c.read(apiBaseUrlProvider);

    await expectLater(
      c.read(serverAddressProvider.notifier).change('192.168.1.99', dio: down),
      throwsA(isA<ServerAddressException>().having((e) => e.message, 'message', contains('shop’s Wi-Fi'))),
    );
    expect(c.read(apiBaseUrlProvider), before, reason: 'an unreachable address is not used');

    await c.read(serverAddressProvider.notifier).change('http://192.168.1.20:8080/pos/', dio: up);
    expect(c.read(apiBaseUrlProvider), 'http://192.168.1.20:8080');
    expect(await storage.read(), 'http://192.168.1.20:8080');
  });
}

class _Healthz implements HttpClientAdapter {
  _Healthz({required this.up});

  final bool up;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (!up) throw DioException.connectionError(requestOptions: options, reason: 'unreachable');
    return ResponseBody.fromString(
      '{"status":"ok"}',
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
