import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// In-memory stand-in for the Go API, used when the apps run with
/// `--dart-define=DEMO=true`. It plugs into Dio as an [HttpClientAdapter],
/// so the real `ApiClient`, `ProductsApi` and auth flow run unchanged.
///
/// Sign in with any email and password. The email picks the role:
/// `cashier@…` → cashier, `clerk@…` → stock_clerk, `manager@…` → manager,
/// anything else → owner. Data resets when the app restarts.
class DemoBackend implements HttpClientAdapter {
  DemoBackend({this.latency = const Duration(milliseconds: 250)}) {
    for (final p in _seed) {
      _create(p);
    }
  }

  final Duration latency;
  final _products = <String, Map<String, dynamic>>{};
  final _barcodes = <String, String>{}; // barcode → product id
  var _nextId = 1;

  /// Barcodes in the demo catalog, handy for typing into the scan field.
  static List<String> get sampleBarcodes => [for (final p in _seed) ...(p['barcodes'] as List).cast<String>()];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    await Future<void>.delayed(latency);
    final path = options.uri.path.replaceFirst(RegExp(r'^/api/v1'), '');
    final method = options.method.toUpperCase();
    final body = options.data is Map ? (options.data as Map).cast<String, dynamic>() : const <String, dynamic>{};
    final segments = path.split('/').where((s) => s.isNotEmpty).map(Uri.decodeComponent).toList();

    if (method == 'POST' && path == '/auth/login') return _login(body['email']?.toString() ?? '');
    if (method == 'POST' && path == '/auth/refresh') return _session(_roleFromToken(body['refresh_token']));

    final role = _roleFromToken(options.headers['Authorization']?.toString().replaceFirst('Bearer ', ''));
    if (role == null) return _error(401, 'unauthorized', 'missing or invalid token');

    if (method == 'GET' && path == '/me') return _json(200, _user(role));

    if (segments.isNotEmpty && segments.first == 'products') {
      final canEdit = role != 'cashier';
      switch ((method, segments.length)) {
        case ('GET', 1):
          return _list(options.uri.queryParameters);
        case ('GET', 3) when segments[1] == 'by-barcode':
          final id = _barcodes[segments[2]];
          return id == null ? _error(404, 'not_found', 'product not found') : _json(200, _products[id]);
        case ('GET', 2):
          final p = _products[segments[1]];
          return p == null ? _error(404, 'not_found', 'product not found') : _json(200, p);
        case ('POST', 1):
          if (!canEdit) return _forbidden();
          return _createChecked(body);
        case ('PATCH', 2):
          if (!canEdit) return _forbidden();
          return _update(segments[1], body);
        case ('POST', 3) when segments[2] == 'barcodes':
          if (!canEdit) return _forbidden();
          return _addBarcode(segments[1], body['barcode']?.toString() ?? '');
        case ('DELETE', 4) when segments[2] == 'barcodes':
          if (!canEdit) return _forbidden();
          return _removeBarcode(segments[1], segments[3]);
      }
    }
    return _error(404, 'not_found', 'no demo route for $method $path');
  }

  @override
  void close({bool force = false}) {}

  // Auth --------------------------------------------------------------------

  ResponseBody _login(String email) {
    final local = email.split('@').first.toLowerCase();
    final role = switch (local) {
      'cashier' => 'cashier',
      'clerk' => 'stock_clerk',
      'manager' => 'manager',
      _ => 'owner',
    };
    return _session(role);
  }

  // Tokens just encode the role; there is nothing to protect in demo mode.
  String? _roleFromToken(Object? token) {
    final s = token?.toString() ?? '';
    return s.startsWith('demo.') ? s.substring(5) : null;
  }

  ResponseBody _session(String? role) {
    if (role == null) return _error(401, 'unauthorized', 'refresh token is invalid or expired');
    return _json(200, {
      'access_token': 'demo.$role',
      'refresh_token': 'demo.$role',
      'expires_at': DateTime.now().add(const Duration(days: 1)).toUtc().toIso8601String(),
      'user': _user(role),
    });
  }

  Map<String, dynamic> _user(String role) => {
        'id': 'demo-$role',
        'email': '$role@demo.local',
        'name': switch (role) {
          'cashier' => 'Grace (Cashier)',
          'stock_clerk' => 'Brian (Stock)',
          'manager' => 'Amina (Manager)',
          _ => 'Demo Owner',
        },
        'role': role,
        'active': true,
        'created_at': '2026-01-01T00:00:00Z',
      };

  // Products ----------------------------------------------------------------

  ResponseBody _list(Map<String, String> query) {
    final q = (query['q'] ?? '').toLowerCase();
    final limit = int.tryParse(query['limit'] ?? '') ?? 50;
    final offset = int.tryParse(query['offset'] ?? '') ?? 0;
    final items = _products.values
        .where((p) =>
            q.isEmpty ||
            (p['name'] as String).toLowerCase().contains(q) ||
            (p['sku'] as String).toLowerCase() == q ||
            (p['barcodes'] as List).contains(query['q']))
        .toList()
      ..sort((a, b) => (a['name'] as String).toLowerCase().compareTo((b['name'] as String).toLowerCase()));
    return _json(200, {'items': items.skip(offset).take(limit).toList()});
  }

  ResponseBody _createChecked(Map<String, dynamic> body) {
    final sku = body['sku']?.toString().trim() ?? '';
    final name = body['name']?.toString().trim() ?? '';
    if (sku.isEmpty || name.isEmpty) return _error(400, 'bad_request', 'sku and name are required');
    if (_products.values.any((p) => p['sku'] == sku)) {
      return _error(409, 'conflict', 'a product with this SKU already exists');
    }
    final codes = ((body['barcodes'] as List?) ?? const []).cast<String>();
    if (codes.any(_barcodes.containsKey)) {
      return _error(409, 'conflict', 'this barcode is already assigned to a product');
    }
    return _json(201, _create(body));
  }

  Map<String, dynamic> _create(Map<String, dynamic> body) {
    final id = 'demo-p${_nextId++}';
    final now = DateTime.now().toUtc().toIso8601String();
    final codes = ((body['barcodes'] as List?) ?? const []).cast<String>().toList()..sort();
    final p = <String, dynamic>{
      'id': id,
      'sku': body['sku'],
      'name': body['name'],
      'description': body['description'] ?? '',
      'category_id': body['category_id'],
      'price_cents': body['price_cents'] ?? 0,
      'cost_cents': body['cost_cents'] ?? 0,
      'tax_rate_bp': body['tax_rate_bp'] ?? 0,
      'track_stock': body['track_stock'] ?? true,
      'active': body['active'] ?? true,
      'barcodes': codes,
      'created_at': now,
      'updated_at': now,
    };
    _products[id] = p;
    for (final c in codes) {
      _barcodes[c] = id;
    }
    return p;
  }

  ResponseBody _update(String id, Map<String, dynamic> body) {
    final p = _products[id];
    if (p == null) return _error(404, 'not_found', 'product not found');
    final sku = body['sku'];
    if (sku != null && _products.values.any((o) => o['id'] != id && o['sku'] == sku)) {
      return _error(409, 'conflict', 'a product with this SKU already exists');
    }
    p
      ..addAll(body)
      ..['updated_at'] = DateTime.now().toUtc().toIso8601String();
    return _json(200, p);
  }

  ResponseBody _addBarcode(String id, String code) {
    final p = _products[id];
    if (p == null) return _error(404, 'not_found', 'product not found');
    final owner = _barcodes[code];
    if (owner != null && owner != id) return _error(409, 'conflict', 'this barcode is already assigned to a product');
    _barcodes[code] = id;
    p['barcodes'] = {...(p['barcodes'] as List).cast<String>(), code}.toList()..sort();
    return _json(200, p);
  }

  ResponseBody _removeBarcode(String id, String code) {
    final p = _products[id];
    if (p == null || _barcodes[code] != id) return _error(404, 'not_found', 'barcode not found on this product');
    _barcodes.remove(code);
    p['barcodes'] = (p['barcodes'] as List).where((c) => c != code).toList();
    return _json(200, p);
  }

  // Responses ---------------------------------------------------------------

  ResponseBody _forbidden() => _error(403, 'forbidden', 'your role cannot perform this action');

  ResponseBody _error(int status, String code, String message) => _json(status, {
        'error': {'code': code, 'message': message},
      });

  ResponseBody _json(int status, Object? body) => ResponseBody.fromString(
        jsonEncode(body),
        status,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
}

Map<String, dynamic> _p(String sku, String name, int price, int cost, List<String> barcodes, {int tax = 1600}) => {
      'sku': sku,
      'name': name,
      'price_cents': price,
      'cost_cents': cost,
      'tax_rate_bp': tax,
      'barcodes': barcodes,
    };

final _seed = [
  _p('MILK-500', 'Fresh Milk 500ml', 6500, 5200, ['6161100110012'], tax: 0),
  _p('BREAD-400', 'White Bread 400g', 6000, 4800, ['6164001234561'], tax: 0),
  _p('SUGAR-1KG', 'Sugar 1kg', 18500, 16000, ['6161100220011']),
  _p('RICE-2KG', 'Basmati Rice 2kg', 42000, 36000, ['6161100330010']),
  _p('OIL-1L', 'Cooking Oil 1L', 39500, 34000, ['6161100440019']),
  _p('TEA-100', 'Tea Leaves 100g', 12000, 9500, ['6161100550018']),
  _p('SODA-500', 'Soda 500ml', 8000, 6000, ['5449000000996', '5449000131805']),
  _p('WATER-1L', 'Mineral Water 1L', 7000, 4500, ['6161100660017']),
  _p('SOAP-175', 'Bar Soap 175g', 9000, 7000, ['6001087357005']),
  _p('TP-4', 'Toilet Paper 4-pack', 26000, 21000, ['6161100770016']),
  _p('EGGS-12', 'Eggs (tray of 12)', 22000, 18500, ['2000000000121'], tax: 0),
  _p('FLOUR-2KG', 'Maize Flour 2kg', 21000, 18000, ['6161100880015'], tax: 0),
];
