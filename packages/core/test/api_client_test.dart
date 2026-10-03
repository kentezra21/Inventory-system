import 'dart:convert';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// Fake backend: `/products/by-barcode/*` accepts only token "fresh";
/// `/auth/refresh` accepts only refresh token "r1".
class FakeAdapter implements HttpClientAdapter {
  final requests = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add('${options.method} ${options.path}');
    if (options.path == '/auth/refresh') {
      final body = options.data as Map;
      if (body['refresh_token'] != 'r1') return _json(401, _error('unauthorized'));
      return _json(200, _session('fresh', 'r2'));
    }
    if (options.path.startsWith('/products/by-barcode/')) {
      if (options.headers['Authorization'] != 'Bearer fresh') return _json(401, _error('unauthorized'));
      if (options.path.endsWith('/unknown')) return _json(404, _error('not_found'));
      return _json(200, _product);
    }
    return _json(404, _error('not_found'));
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Object body) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
    );

Map<String, dynamic> _error(String code) => {
      'error': {'code': code, 'message': code},
    };

Map<String, dynamic> _session(String access, String refresh) => {
      'access_token': access,
      'refresh_token': refresh,
      'expires_at': '2026-01-01T00:00:00Z',
      'user': {
        'id': 'u1',
        'email': 'owner@example.com',
        'name': 'Owner',
        'role': 'owner',
        'active': true,
        'created_at': '2026-01-01T00:00:00Z',
      },
    };

const _product = {
  'id': 'p1',
  'sku': 'SKU-1',
  'name': 'Milk 500ml',
  'description': '',
  'category_id': null,
  'price_cents': 6500,
  'cost_cents': 5000,
  'tax_rate_bp': 1600,
  'track_stock': true,
  'active': true,
  'barcodes': ['5901234123457'],
  'created_at': '2026-01-01T00:00:00Z',
  'updated_at': '2026-01-01T00:00:00Z',
};

void main() {
  late FakeAdapter adapter;
  late SessionStore sessions;
  late ProductsApi products;

  ApiClient build() {
    return ApiClient(
      baseUrl: 'http://test',
      sessions: sessions,
      dio: Dio()..httpClientAdapter = adapter,
      plainDio: Dio()..httpClientAdapter = adapter,
    );
  }

  setUp(() {
    adapter = FakeAdapter();
    sessions = SessionStore(InMemoryTokenStorage());
  });

  test('expired access token is refreshed once and the request retried', () async {
    await sessions.save(AuthSession.fromJson(_session('stale', 'r1')));
    products = ProductsApi(build().dio);

    final p = await products.byBarcode('5901234123457');

    expect(p?.name, 'Milk 500ml');
    expect(sessions.current?.accessToken, 'fresh');
    expect(sessions.current?.refreshToken, 'r2');
    expect(adapter.requests.where((r) => r == 'POST /auth/refresh'), hasLength(1));
  });

  test('failed refresh clears the session (logout)', () async {
    await sessions.save(AuthSession.fromJson(_session('stale', 'revoked')));
    products = ProductsApi(build().dio);

    final loggedOut = expectLater(sessions.changes, emits(isNull));
    await expectLater(products.byBarcode('5901234123457'), throwsA(isA<ApiException>()));
    await loggedOut;
    expect(sessions.current, isNull);
  });

  test('unknown barcode returns null', () async {
    await sessions.save(AuthSession.fromJson(_session('fresh', 'r1')));
    products = ProductsApi(build().dio);
    expect(await products.byBarcode('unknown'), isNull);
  });
}
