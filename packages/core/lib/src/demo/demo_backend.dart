import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// In-memory stand-in for the Go API, used when the apps run with
/// `--dart-define=DEMO=true`. It plugs into Dio as an [HttpClientAdapter],
/// so the real `ApiClient`, `ProductsApi` and auth flow run unchanged.
///
/// Sign in with any email and password. The email picks the role:
/// `cashier@…` → cashier, `clerk@…` → stock_clerk, `manager@…` → manager,
/// anything else → owner. Data resets when the app restarts.
///
/// Stock lives at one location, seeded with opening stock so some products
/// are low or out.
///
/// The live event stream works too: sales and stock changes made through
/// the demo are announced, and while a dashboard is connected a simulated
/// walk-in customer buys something every [walkInEvery].
class DemoBackend implements HttpClientAdapter {
  DemoBackend({
    this.latency = const Duration(milliseconds: 250),
    this.walkInEvery = const Duration(seconds: 20),
    this.plan,
    this.billing = 'active',
  }) {
    for (final p in _seed) {
      final product = _create(p);
      final opening = (p['opening'] as num).toDouble();
      if (opening > 0) _move(product['id'] as String, 'receive', opening, 'Opening stock', 'owner');
    }
    _seedSalesHistory();
    _pendingLow.clear();
  }

  final Duration latency;
  final Duration walkInEvery;

  /// `basic` or `pro` to act as a shop on that plan; null for an unmanaged
  /// shop with everything on.
  String? plan;

  /// `active`, `grace`, `locked` or `suspended`.
  String billing;

  /// Devices set up for scanning: device id → name.
  final captureDevices = <String, String>{};
  final _products = <String, Map<String, dynamic>>{};
  final _barcodes = <String, String>{}; // barcode → product id
  final _movements = <Map<String, dynamic>>[]; // oldest first
  /// Reports the apps sent to POST /telemetry, newest last (for tests).
  final telemetryReports = <Map<String, dynamic>>[];

  final _sales = <Map<String, dynamic>>[]; // oldest first; created_at kept as DateTime
  var _receiptNo = 1000;
  final _rng = Random();
  final _pendingLow = <Map<String, dynamic>>[]; // stock.low payloads, sent after the change
  Timer? _walkIn;
  late final _live = StreamController<String>.broadcast(
    onListen: () => _walkIn = Timer.periodic(walkInEvery, (_) => _simulateWalkIn()),
    onCancel: () => _walkIn?.cancel(),
  );
  var _nextId = 1;

  static const _location = {'id': 'demo-loc-1', 'name': 'Main Store', 'kind': 'store'};

  /// A second till with no stock of its own, so sales can be split by location.
  static const _kiosk = {'id': 'demo-loc-2', 'name': 'Market Kiosk', 'kind': 'kiosk'};
  static const _locations = [_location, _kiosk];

  /// Barcodes in the demo catalog, handy for typing into the scan field.
  static List<String> get sampleBarcodes => [for (final p in _seed) ...(p['barcodes'] as List).cast<String>()];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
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
    if (method == 'GET' && path == '/license') return _json(200, _license(options.headers['X-Device-Id']?.toString()));
    if (path == '/devices' || path.startsWith('/devices/')) {
      if (role != 'owner' && role != 'admin' && role != 'manager') return _forbidden();
      final device = options.headers['X-Device-Id']?.toString() ?? '';
      if (method == 'POST') {
        if (!captureDevices.containsKey(device) && _maxDevices > 0 && captureDevices.length >= _maxDevices) {
          return _error(
            409,
            'device_limit',
            'Basic allows 1 scanning device. Remove one first, or upgrade to add more.',
          );
        }
        captureDevices[device] = body['name']?.toString() ?? 'Device';
      } else if (method == 'DELETE') {
        captureDevices.remove(path.substring('/devices/'.length));
        return ResponseBody.fromString('', 204);
      }
      return _json(200, {
        'max': _maxDevices,
        'items': [
          for (final MapEntry(:key, :value) in captureDevices.entries)
            {
              'id': key,
              'name': value,
              'platform': 'windows',
              'created_at': '2026-10-01T08:00:00Z',
              'last_seen_at': DateTime.now().toUtc().toIso8601String(),
            },
        ],
      });
    }
    final locked = billing == 'locked' || billing == 'suspended';
    if (locked && ((method == 'POST' && path == '/sales') || segments.firstOrNull == 'reports')) {
      return _error(402, 'subscription_locked', "This shop's Dukaflow subscription has expired. Call 0712 345 678.");
    }
    if (method == 'POST' && path == '/telemetry') {
      telemetryReports.add(body);
      return _json(202, {'accepted': ((body['events'] as List?) ?? const []).length});
    }

    if (path == '/events/stream' || path == '/events/token') {
      if (role == 'stock_clerk' || role == 'cashier') return _forbidden();
      if (method == 'POST') {
        return _json(200, {
          'token': 'demo-stream',
          'expires_at': DateTime.now().add(const Duration(minutes: 1)).toUtc().toIso8601String(),
        });
      }
      return ResponseBody(
        _sse(),
        200,
        headers: {
          Headers.contentTypeHeader: ['text/event-stream'],
        },
      );
    }

    if (method == 'GET' && path == '/locations') {
      return _json(200, {'items': _locations});
    }
    if (path == '/inventory/levels' && method == 'GET') return _levels(options.uri.queryParameters);
    if (path == '/inventory/movements') {
      if (method == 'GET') return _history(options.uri.queryParameters);
      if (method == 'POST') return role == 'cashier' ? _forbidden() : _record(body, role);
    }

    if (segments.isNotEmpty && segments.first == 'sales') {
      if (role == 'stock_clerk') return _forbidden();
      final q = options.uri.queryParameters;
      final mine = role == 'cashier' ? 'demo-$role' : null;
      switch ((method, segments.length)) {
        case ('POST', 1):
          return _sell(body, role);
        case ('GET', 1):
          return _json(200, {
            'items': [
              for (final x in _salesIn(q, mine).toList().reversed.take(int.tryParse(q['limit'] ?? '') ?? 50))
                _saleJson(x, withLines: false),
            ],
          });
        case ('GET', 2) when segments[1] == 'summary':
          return _json(200, _summary(_salesIn(q, mine), withCost: mine == null));
        case ('GET', 2):
          final x = _sales.where((x) => x['id'] == segments[1] && (mine == null || x['cashier_id'] == mine));
          return x.isEmpty ? _error(404, 'not_found', 'sale not found') : _json(200, _saleJson(x.first));
      }
    }
    if (segments.isNotEmpty && segments.first == 'sync') {
      if (role == 'stock_clerk') return _forbidden();
      switch ((method, segments.elementAtOrNull(1))) {
        case ('GET', 'catalog'):
          return _catalog(options.uri.queryParameters['since'] ?? '');
        case ('GET', 'stock'):
          return _json(200, {
            'items': [
              for (final p in _products.values.where((p) => p['track_stock'] == true))
                {'product_id': p['id'], 'qty': p['stock_qty']},
            ],
          });
        case ('POST', 'sales'):
          return _upload(body, role);
      }
    }
    if (segments.isNotEmpty && segments.first == 'reports') {
      if (role == 'stock_clerk' || role == 'cashier') return _forbidden();
      final q = options.uri.queryParameters;
      final offset = int.tryParse(q['utc_offset'] ?? '') ?? 0;
      switch (segments.elementAtOrNull(1)) {
        case 'daily':
          return _daily(int.tryParse(q['days'] ?? '') ?? 14, offset, _salesBy(q, null));
        case 'hourly':
          return _hourly(_salesIn(q, null), offset);
        case 'by-cashier':
          return _breakdown(_salesIn(q, null), 'cashier');
        case 'by-location':
          return _breakdown(_salesIn(q, null), 'location');
        case 'top-products':
          return _top(_salesIn(q, null), int.tryParse(q['limit'] ?? '') ?? 10);
        case 'stock-value':
          return _stockValue();
        case 'forecast':
          return _forecast(int.tryParse(q['days'] ?? '') ?? 28, int.tryParse(q['cover'] ?? '') ?? 14);
      }
    }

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
    final items =
        _products.values
            .where(
              (p) =>
                  q.isEmpty ||
                  (p['name'] as String).toLowerCase().contains(q) ||
                  (p['sku'] as String).toLowerCase() == q ||
                  (p['barcodes'] as List).contains(query['q']),
            )
            .toList()
          ..sort((a, b) {
            final pa = q.isNotEmpty && (a['name'] as String).toLowerCase().startsWith(q);
            final pb = q.isNotEmpty && (b['name'] as String).toLowerCase().startsWith(q);
            if (pa != pb) return pa ? -1 : 1;
            return (a['name'] as String).toLowerCase().compareTo((b['name'] as String).toLowerCase());
          });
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
      'reorder_level': (body['reorder_level'] as num?)?.toDouble() ?? 0.0,
      'stock_qty': 0.0,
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
    p['updated_at'] = DateTime.now().toUtc().toIso8601String();
    return _json(200, p);
  }

  ResponseBody _removeBarcode(String id, String code) {
    final p = _products[id];
    if (p == null || _barcodes[code] != id) return _error(404, 'not_found', 'barcode not found on this product');
    _barcodes.remove(code);
    p['barcodes'] = (p['barcodes'] as List).where((c) => c != code).toList();
    p['updated_at'] = DateTime.now().toUtc().toIso8601String();
    return _json(200, p);
  }

  // Stock -------------------------------------------------------------------

  Map<String, dynamic> _move(String productId, String type, double delta, String note, String role) {
    final p = _products[productId]!;
    final after = _round((p['stock_qty'] as num).toDouble() + delta);
    final reorder = (p['reorder_level'] as num).toDouble();
    final was = _stockRank((p['stock_qty'] as num).toDouble(), reorder);
    final now = _stockRank(after, reorder);
    if (now > was) {
      _pendingLow.add({
        'product_id': productId,
        'name': p['name'],
        'qty': after,
        'reorder_level': reorder,
        'status': now == 2 ? 'out' : 'low',
      });
    }
    p['stock_qty'] = after;
    final user = _user(role);
    final m = {
      'id': 'demo-m${_movements.length + 1}',
      'product_id': productId,
      'product_name': p['name'],
      'location_id': _location['id'],
      'type': type,
      'delta': delta,
      'qty_after': after,
      'note': note,
      'user_id': user['id'],
      'user_name': user['name'],
      'created_at': DateTime.now().toUtc().toIso8601String(),
    };
    _movements.add(m);
    return m;
  }

  static double _round(double v) => (v * 1000).round() / 1000;

  /// 0 fine, 1 low, 2 out: the server's rule.
  static int _stockRank(double qty, double reorder) => qty <= 0 ? 2 : (qty <= reorder ? 1 : 0);

  // Live events ---------------------------------------------------------------

  Stream<Uint8List> _sse() async* {
    yield utf8.encode('retry: 3000\nevent: ready\ndata: {}\n\n');
    yield* _live.stream.map(utf8.encode);
  }

  void _emit(String type, Map<String, dynamic> data) {
    if (_live.hasListener) _live.add('event: $type\ndata: ${jsonEncode(data)}\n\n');
  }

  void _flushLow() {
    for (final x in _pendingLow) {
      _emit('stock.low', x);
    }
    _pendingLow.clear();
  }

  /// A customer buys one to three things off the shelf.
  void _simulateWalkIn() {
    final shelf = _products.values
        .where((p) => p['active'] == true && (p['track_stock'] != true || (p['stock_qty'] as num) > 1))
        .toList();
    if (shelf.isEmpty) return;
    shelf.shuffle(_rng);
    final items = [
      for (final p in shelf.take(1 + _rng.nextInt(3))) {'product_id': p['id'], 'qty': 1 + _rng.nextInt(2)},
    ];
    final total = items.fold<int>(
      0,
      (a, it) => a + (_products[it['product_id']]!['price_cents'] as int) * (it['qty'] as int),
    );
    _sell({
      'client_sale_id': 'walk-in-${DateTime.now().microsecondsSinceEpoch}',
      if (_rng.nextInt(3) == 0) 'location_id': _kiosk['id'],
      'items': items,
      'payments': [
        {
          'method': ['cash', 'mobile', 'card'][_rng.nextInt(3)],
          'amount_cents': total,
        },
      ],
    }, 'cashier');
  }

  ResponseBody _record(Map<String, dynamic> body, String role) {
    final type = body['type'];
    if (type != 'receive' && type != 'adjust') return _error(400, 'bad_request', 'type must be "receive" or "adjust"');
    final items = ((body['items'] as List?) ?? const []).cast<Map<String, dynamic>>();
    if (items.isEmpty) return _error(400, 'bad_request', 'items must contain between 1 and 200 entries');
    final note = (body['note'] ?? '').toString().trim();

    // Validate everything first so a failing batch changes nothing.
    final deltas = <String, double>{};
    for (final it in items) {
      final id = it['product_id']?.toString() ?? '';
      final p = _products[id];
      if (p == null) return _error(400, 'bad_request', 'product $id not found');
      if (p['track_stock'] != true) return _error(400, 'bad_request', '${p['name']} does not track stock');
      if (deltas.containsKey(id)) return _error(400, 'bad_request', 'each product may appear only once per batch');
      final current = (p['stock_qty'] as num).toDouble();
      final double delta;
      if (type == 'receive') {
        final q = (it['quantity'] as num?)?.toDouble() ?? 0;
        if (q <= 0) return _error(400, 'bad_request', 'receive quantity must be greater than 0');
        delta = q;
      } else if (it['counted'] != null) {
        delta = _round((it['counted'] as num).toDouble() - current);
      } else {
        delta = (it['delta'] as num?)?.toDouble() ?? 0;
        if (delta == 0) return _error(400, 'bad_request', 'delta cannot be 0');
      }
      if (current + delta < 0) {
        return _error(400, 'bad_request', 'this would leave ${p['name']} with negative stock');
      }
      deltas[id] = _round(delta);
    }
    final moved = [for (final MapEntry(:key, :value) in deltas.entries) _move(key, type as String, value, note, role)];
    _flushLow();
    return _json(201, {'items': moved});
  }

  ResponseBody _levels(Map<String, String> query) {
    final q = (query['q'] ?? '').toLowerCase();
    final status = query['status'] ?? '';
    bool isOut(Map<String, dynamic> p) => (p['stock_qty'] as num) <= 0;
    bool isLow(Map<String, dynamic> p) => isOut(p) || (p['stock_qty'] as num) <= (p['reorder_level'] as num);
    final tracked = _products.values.where((p) => p['track_stock'] == true && p['active'] == true).toList()
      ..sort((a, b) => (a['name'] as String).toLowerCase().compareTo((b['name'] as String).toLowerCase()));
    final items = tracked.where((p) {
      final matches =
          q.isEmpty ||
          (p['name'] as String).toLowerCase().contains(q) ||
          (p['sku'] as String).toLowerCase() == q ||
          (p['barcodes'] as List).contains(query['q']);
      final inStatus = switch (status) {
        'low' => isLow(p),
        'out' => isOut(p),
        _ => true,
      };
      return matches && inStatus;
    });
    String? lastMoved(String id) => _movements.lastWhere((m) => m['product_id'] == id, orElse: () => {})['created_at'];
    return _json(200, {
      'location_id': _location['id'],
      'summary': {'tracked': tracked.length, 'low': tracked.where(isLow).length, 'out': tracked.where(isOut).length},
      'items': [
        for (final p in items)
          {
            'product_id': p['id'],
            'sku': p['sku'],
            'name': p['name'],
            'location_id': _location['id'],
            'qty': p['stock_qty'],
            'reorder_level': p['reorder_level'],
            'updated_at': lastMoved(p['id'] as String),
          },
      ],
    });
  }

  ResponseBody _history(Map<String, String> query) {
    final id = query['product_id'];
    final limit = int.tryParse(query['limit'] ?? '') ?? 50;
    return _json(200, {
      'items': _movements.reversed.where((m) => id == null || m['product_id'] == id).take(limit).toList(),
    });
  }

  // Sales -------------------------------------------------------------------

  /// Two weeks of plausible past sales so charts and forecasts have data.
  /// They don't touch stock: opening stock is what's left after them.
  void _seedSalesHistory() {
    final rng = Random(7);
    final products = _products.values.where((p) => p['active'] == true).toList();
    final today = DateTime.now();
    for (var d = 13; d >= 1; d--) {
      final day = DateTime(today.year, today.month, today.day).subtract(Duration(days: d));
      final count = 6 + rng.nextInt(9) + (day.weekday >= DateTime.friday ? 4 : 0);
      for (var i = 0; i < count; i++) {
        final atKiosk = rng.nextInt(10) < 3;
        final at = day.add(Duration(hours: 8 + rng.nextInt(11), minutes: rng.nextInt(60)));
        final lines = <Map<String, dynamic>>[];
        for (final p in (products.toList()..shuffle(rng)).take(1 + rng.nextInt(3))) {
          lines.add(_line(p, (1 + rng.nextInt(3)).toDouble()));
        }
        final gross = lines.fold<int>(0, (a, l) => a + (l['line_total_cents'] as int));
        final discount = rng.nextInt(10) == 0 ? (gross * 0.05).round() : 0;
        _storeSale(
          clientId: 'seed-$d-$i',
          lines: lines,
          discount: discount,
          payments: [
            {
              'method': ['cash', 'cash', 'mobile', 'card'][rng.nextInt(4)],
              'amount_cents': gross - discount,
              'reference': '',
            },
          ],
          role: atKiosk || rng.nextBool() ? 'cashier' : 'manager',
          at: at.toUtc(),
          locationId: atKiosk ? _kiosk['id'] : null,
        );
      }
    }
  }

  Map<String, dynamic> _line(Map<String, dynamic> p, double qty) => {
    'product_id': p['id'],
    'name': p['name'],
    'qty': qty,
    'unit_price_cents': p['price_cents'],
    'unit_cost_cents': p['cost_cents'],
    'tax_rate_bp': p['tax_rate_bp'],
    'line_total_cents': ((p['price_cents'] as int) * qty).round(),
  };

  Map<String, dynamic> _storeSale({
    required String clientId,
    required List<Map<String, dynamic>> lines,
    required int discount,
    required List<Map<String, dynamic>> payments,
    required String role,
    required DateTime at,
    String? locationId,
  }) {
    final gross = lines.fold<int>(0, (a, l) => a + (l['line_total_cents'] as int));
    final total = gross - discount;
    var tax = 0, remaining = discount;
    for (final (i, l) in lines.indexed) {
      final lt = l['line_total_cents'] as int;
      final share = gross == 0 ? 0 : (i == lines.length - 1 ? remaining : (discount * lt / gross).round());
      if (i != lines.length - 1) remaining -= share;
      final bp = l['tax_rate_bp'] as int;
      tax += ((lt - share) * bp / (10000 + bp)).round();
    }
    final user = _user(role);
    final sale = <String, dynamic>{
      'id': 'demo-s${_sales.length + 1}',
      'client_sale_id': clientId,
      'receipt_no': ++_receiptNo,
      'location_id': _locations.any((l) => l['id'] == locationId) ? locationId : _location['id'],
      'cashier_id': user['id'],
      'cashier_name': user['name'],
      'subtotal_cents': total - tax,
      'tax_cents': tax,
      'discount_cents': discount,
      'total_cents': total,
      'status': 'completed',
      'needs_review': false,
      'created_at': at,
      'item_count': lines.fold<double>(0, (a, l) => a + (l['qty'] as double)),
      'items': lines,
      'payments': payments,
    };
    _sales.add(sale);
    return sale;
  }

  Map<String, dynamic> _saleJson(Map<String, dynamic> x, {bool withLines = true}) => {
    ...x,
    'created_at': (x['created_at'] as DateTime).toIso8601String(),
    'items': withLines ? x['items'] : const [],
    'payments': withLines ? x['payments'] : const [],
  };

  // Offline sync --------------------------------------------------------------

  /// Every product changed after [since] (an ISO time); the demo has no
  /// deletes and fits in one page.
  ResponseBody _catalog(String since) {
    final after = DateTime.tryParse(since);
    final items = [
      for (final p in _products.values)
        if (after == null || DateTime.parse(p['updated_at'] as String).isAfter(after)) {...p, 'deleted': false},
    ]..sort((a, b) => (a['updated_at'] as String).compareTo(b['updated_at'] as String));
    return _json(200, {
      'items': items,
      'next_cursor': items.isEmpty ? since : items.last['updated_at'],
      'has_more': false,
    });
  }

  Future<ResponseBody> _upload(Map<String, dynamic> body, String role) async {
    final results = <Map<String, dynamic>>[];
    for (final x in ((body['sales'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
      var seller = role;
      final cashierId = x['cashier_id']?.toString();
      if (cashierId != null && cashierId != 'demo-$role') {
        if (role == 'cashier') {
          results.add({
            'client_sale_id': x['client_sale_id'],
            'status': 'rejected',
            'error': "only managers can upload another cashier's sales",
          });
          continue;
        }
        seller = cashierId.replaceFirst('demo-', '');
      }
      final res = _sell(x, seller, offline: true);
      final json = jsonDecode(await utf8.decodeStream(res.stream)) as Map<String, dynamic>;
      results.add({
        'client_sale_id': x['client_sale_id'],
        if (res.statusCode >= 400) ...{
          'status': 'rejected',
          'error': (json['error'] as Map)['message'],
        } else ...{
          'status': res.statusCode == 201 ? 'created' : 'duplicate',
          'sale': json,
        },
      });
    }
    final created = results.where((r) => r['status'] == 'created').length;
    final rejected = results.where((r) => r['status'] == 'rejected').length;
    if (created + rejected > 0) {
      _emit('sync.completed', {'user_id': 'demo-$role', 'created': created, 'rejected': rejected});
    }
    return _json(200, {'results': results});
  }

  /// Records a sale. An [offline] sale (uploaded later by a till) keeps the
  /// prices it was sold at, may include retired products, and is flagged for
  /// review rather than refused when its payments don't add up.
  ResponseBody _sell(Map<String, dynamic> body, String role, {bool offline = false}) {
    final clientId = body['client_sale_id']?.toString() ?? '';
    if (clientId.isEmpty) return _error(400, 'bad_request', 'client_sale_id is required');
    final existing = _sales.where((x) => x['client_sale_id'] == clientId);
    if (existing.isNotEmpty) return _json(200, {..._saleJson(existing.first), 'duplicate': true});

    final qtyById = <String, double>{};
    final snapshots = <String, Map<String, dynamic>>{};
    for (final it in ((body['items'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
      final q = (it['qty'] as num?)?.toDouble() ?? 0;
      if (q <= 0) return _error(400, 'bad_request', 'item quantities must be greater than 0');
      final id = it['product_id']?.toString() ?? '';
      qtyById[id] = (qtyById[id] ?? 0) + q;
      snapshots.putIfAbsent(id, () => it);
    }
    if (qtyById.isEmpty) return _error(400, 'bad_request', 'a sale needs between 1 and 500 items');
    final lines = <Map<String, dynamic>>[];
    for (final MapEntry(:key, :value) in qtyById.entries) {
      final p = _products[key];
      if (p == null) return _error(400, 'bad_request', 'product $key not found');
      if (p['active'] != true && !offline) return _error(400, 'bad_request', '${p['name']} is not for sale');
      final snap = offline ? snapshots[key]! : const <String, dynamic>{};
      lines.add(
        _line({
          ...p,
          if (snap['unit_price_cents'] != null) 'price_cents': snap['unit_price_cents'],
          if (snap['tax_rate_bp'] != null) 'tax_rate_bp': snap['tax_rate_bp'],
          if ((snap['name'] ?? '') != '') 'name': snap['name'],
        }, value),
      );
    }
    final gross = lines.fold<int>(0, (a, l) => a + (l['line_total_cents'] as int));
    final discount = (body['discount_cents'] as num?)?.toInt() ?? 0;
    if (discount < 0) return _error(400, 'bad_request', 'discount_cents cannot be negative');
    if (discount > gross) return _error(400, 'bad_request', 'the discount is larger than the sale');
    final total = gross - discount;

    final pays = ((body['payments'] as List?) ?? const []).cast<Map<String, dynamic>>();
    final paid = pays.fold<int>(0, (a, p) => a + ((p['amount_cents'] as num?)?.toInt() ?? 0));
    final cash = pays
        .where((p) => p['method'] == 'cash')
        .fold<int>(0, (a, p) => a + (p['amount_cents'] as num).toInt());
    var change = paid - total;
    if (offline) {
      change = max(0, min(change, cash));
    } else {
      if (paid < total) return _error(400, 'bad_request', "payments don't cover the total");
      if (change > cash) return _error(400, 'bad_request', 'only cash payments can exceed the total');
    }
    final unsettled = paid - change != total;
    final changeDue = change;
    final stored = <Map<String, dynamic>>[];
    for (final p in pays) {
      var amount = (p['amount_cents'] as num).toInt();
      if (p['method'] == 'cash' && change > 0) {
        final d = min(change, amount);
        amount -= d;
        change -= d;
      }
      if (amount > 0) stored.add({'method': p['method'], 'amount_cents': amount, 'reference': p['reference'] ?? ''});
    }

    final sale = _storeSale(
      clientId: clientId,
      lines: lines,
      discount: discount,
      payments: stored,
      role: role,
      at: (offline ? DateTime.tryParse(body['created_at']?.toString() ?? '')?.toUtc() : null) ?? DateTime.now().toUtc(),
      locationId: body['location_id']?.toString(),
    );
    if (unsettled) sale['needs_review'] = true;
    final after = <Map<String, dynamic>>[];
    for (final l in lines) {
      final p = _products[l['product_id']]!;
      if (p['track_stock'] != true) continue;
      final m = _move(p['id'] as String, 'sale', -(l['qty'] as double), 'Receipt #${sale['receipt_no']}', role);
      if ((m['qty_after'] as double) < 0) sale['needs_review'] = true;
      after.add({'product_id': p['id'], 'qty': m['qty_after'], 'reorder_level': p['reorder_level']});
    }
    _emit('sale.created', {
      'sale_id': sale['id'],
      'receipt_no': sale['receipt_no'],
      'location_id': sale['location_id'],
      'cashier_id': sale['cashier_id'],
      'cashier_name': sale['cashier_name'],
      'total_cents': sale['total_cents'],
      'item_count': sale['item_count'],
      'offline': offline,
      'created_at': (sale['created_at'] as DateTime).toIso8601String(),
    });
    _flushLow();
    return _json(201, {..._saleJson(sale), 'change_cents': changeDue, 'stock_after': after});
  }

  /// Sales within the query's from/to (default: the last 24 hours) that also
  /// pass [_salesBy].
  Iterable<Map<String, dynamic>> _salesIn(Map<String, String> q, String? cashierId) {
    final now = DateTime.now();
    final from = DateTime.tryParse(q['from'] ?? '') ?? now.subtract(const Duration(days: 1));
    final to = DateTime.tryParse(q['to'] ?? '') ?? now.add(const Duration(minutes: 1));
    return _salesBy(q, cashierId).where((x) {
      final at = x['created_at'] as DateTime;
      return !at.isBefore(from) && at.isBefore(to);
    });
  }

  /// Sales by the query's cashier_id and location_id, at any time. [cashierId]
  /// (the caller, when they're a cashier) overrides the query.
  Iterable<Map<String, dynamic>> _salesBy(Map<String, String> q, String? cashierId) {
    final cashier = cashierId ?? q['cashier_id'];
    final location = q['location_id'];
    return _sales.where(
      (x) => (cashier == null || x['cashier_id'] == cashier) && (location == null || x['location_id'] == location),
    );
  }

  Map<String, dynamic> _summary(Iterable<Map<String, dynamic>> sales, {required bool withCost}) {
    final byMethod = <String, (int, int)>{};
    var cost = 0;
    var items = 0.0;
    for (final x in sales) {
      for (final p in (x['payments'] as List).cast<Map<String, dynamic>>()) {
        final (a, c) = byMethod[p['method']] ?? (0, 0);
        byMethod[p['method'] as String] = (a + (p['amount_cents'] as int), c + 1);
      }
      for (final l in (x['items'] as List).cast<Map<String, dynamic>>()) {
        cost += ((l['unit_cost_cents'] as int) * (l['qty'] as double)).round();
        items += l['qty'] as double;
      }
    }
    int sum(String k) => sales.fold<int>(0, (a, x) => a + (x[k] as int));
    return {
      'sale_count': sales.length,
      'item_count': items,
      'gross_cents': sum('total_cents') + sum('discount_cents'),
      'discount_cents': sum('discount_cents'),
      'total_cents': sum('total_cents'),
      'tax_cents': sum('tax_cents'),
      if (withCost) 'cost_cents': cost,
      'by_method': [
        for (final MapEntry(:key, :value) in byMethod.entries.toList()..sort((a, b) => b.value.$1 - a.value.$1))
          {'method': key, 'amount_cents': value.$1, 'count': value.$2},
      ],
    };
  }

  ResponseBody _daily(int days, int offsetMinutes, Iterable<Map<String, dynamic>> sales) {
    final local = DateTime.now().toUtc().add(Duration(minutes: offsetMinutes));
    final today = DateTime.utc(local.year, local.month, local.day);
    String key(DateTime d) => d.toIso8601String().substring(0, 10);
    final totals = <String, (int, int)>{};
    for (final x in sales) {
      final k = key((x['created_at'] as DateTime).toUtc().add(Duration(minutes: offsetMinutes)));
      final (t, c) = totals[k] ?? (0, 0);
      totals[k] = (t + (x['total_cents'] as int), c + 1);
    }
    return _json(200, {
      'items': [
        for (var i = days - 1; i >= 0; i--)
          () {
            final k = key(today.subtract(Duration(days: i)));
            final (t, c) = totals[k] ?? (0, 0);
            return {'date': k, 'total_cents': t, 'sale_count': c};
          }(),
      ],
    });
  }

  ResponseBody _hourly(Iterable<Map<String, dynamic>> sales, int offsetMinutes) {
    final totals = List.filled(24, (0, 0));
    for (final x in sales) {
      final h = (x['created_at'] as DateTime).toUtc().add(Duration(minutes: offsetMinutes)).hour;
      final (t, c) = totals[h];
      totals[h] = (t + (x['total_cents'] as int), c + 1);
    }
    return _json(200, {
      'items': [
        for (final (h, (t, c)) in totals.indexed) {'hour': h, 'total_cents': t, 'sale_count': c},
      ],
    });
  }

  /// Sales split per cashier or per location, biggest first.
  ResponseBody _breakdown(Iterable<Map<String, dynamic>> sales, String by) {
    final groups = <String, (String, int, int, double)>{};
    for (final x in sales) {
      final id = x['${by}_id'] as String;
      final name = by == 'cashier' ? x['cashier_name'] as String : _locations.firstWhere((l) => l['id'] == id)['name']!;
      final (n, t, c, q) = groups[id] ?? (name, 0, 0, 0.0);
      groups[id] = (n, t + (x['total_cents'] as int), c + 1, q + (x['item_count'] as double));
    }
    final rows = groups.entries.toList()..sort((a, b) => b.value.$2 - a.value.$2);
    return _json(200, {
      'by': by,
      'items': [
        for (final MapEntry(:key, :value) in rows)
          {'id': key, 'name': value.$1, 'total_cents': value.$2, 'sale_count': value.$3, 'item_count': value.$4},
      ],
    });
  }

  int get _maxDevices => switch (plan) {
    'basic' => 1,
    'pro' => 4,
    _ => 0,
  };

  Map<String, dynamic> _license(String? device) {
    final managed = plan != null;
    final pro = plan != 'basic';
    final today = DateTime.now();
    String day(DateTime d) => d.toIso8601String().substring(0, 10);
    final paid = switch (billing) {
      'grace' => today.subtract(const Duration(days: 3)),
      'locked' => today.subtract(const Duration(days: 20)),
      _ => today.add(const Duration(days: 18)),
    };
    final lockDay = paid.add(const Duration(days: 8));
    return {
      'license': {
        'v': 1,
        'plan': plan ?? 'unmanaged',
        'shop_name': 'Demo Shop',
        'features': {
          for (final f in [
            'charts',
            'low_stock_push',
            'staff_performance',
            'product_insights',
            'expiry_tracking',
            'receipt_archive',
          ])
            f: pro,
        },
        'max_capture_devices': _maxDevices,
        'paid_until': managed ? day(paid) : null,
        'grace_days': 7,
        'suspended': billing == 'suspended',
        'support': 'Call or WhatsApp 0712 345 678',
        'billing': billing,
        'days_left': switch (billing) {
          'grace' => lockDay.difference(today).inDays,
          'locked' || 'suspended' => 0,
          _ => paid.difference(today).inDays,
        },
        'locks_on': managed ? day(lockDay) : null,
        'locked': billing == 'locked' || billing == 'suspended',
        'managed': managed,
      },
      'catalog': [
        {'key': 'charts', 'label': 'Dashboard charts'},
        {'key': 'low_stock_push', 'label': 'Low-stock phone alerts'},
        {'key': 'staff_performance', 'label': 'Staff & customer performance'},
        {'key': 'product_insights', 'label': 'Product insights'},
        {'key': 'expiry_tracking', 'label': 'Expiry tracking'},
        {'key': 'receipt_archive', 'label': 'Receipt archive'},
      ],
      'device': {'id': device, 'capture': _maxDevices == 0 || captureDevices.containsKey(device)},
      'devices': {'used': captureDevices.length, 'max': _maxDevices},
    };
  }

  ResponseBody _top(Iterable<Map<String, dynamic>> sales, int limit) {
    final byProduct = <String, (String, double, int)>{};
    for (final x in sales) {
      for (final l in (x['items'] as List).cast<Map<String, dynamic>>()) {
        final (n, q, r) = byProduct[l['product_id']] ?? (l['name'] as String, 0.0, 0);
        byProduct[l['product_id'] as String] = (n, q + (l['qty'] as double), r + (l['line_total_cents'] as int));
      }
    }
    final rows = byProduct.entries.toList()..sort((a, b) => b.value.$3 - a.value.$3);
    return _json(200, {
      'items': [
        for (final MapEntry(:key, :value) in rows.take(limit))
          {'product_id': key, 'name': value.$1, 'qty': value.$2, 'revenue_cents': value.$3},
      ],
    });
  }

  ResponseBody _stockValue() {
    var cost = 0, retail = 0, products = 0;
    var units = 0.0;
    for (final p in _products.values.where((p) => p['active'] == true && p['track_stock'] == true)) {
      final q = max(0.0, (p['stock_qty'] as num).toDouble());
      if (q > 0) products++;
      units += q;
      cost += ((p['cost_cents'] as int) * q).round();
      retail += ((p['price_cents'] as int) * q).round();
    }
    return _json(200, {'cost_cents': cost, 'retail_cents': retail, 'units': units, 'products': products});
  }

  ResponseBody _forecast(int window, int cover) {
    final since = DateTime.now().toUtc().subtract(Duration(days: window));
    final sold = <String, double>{};
    for (final x in _sales.where((x) => (x['created_at'] as DateTime).isAfter(since))) {
      for (final l in (x['items'] as List).cast<Map<String, dynamic>>()) {
        sold[l['product_id'] as String] = (sold[l['product_id']] ?? 0) + (l['qty'] as double);
      }
    }
    final items = [
      for (final p in _products.values.where((p) => p['active'] == true && p['track_stock'] == true))
        () {
          final qty = (p['stock_qty'] as num).toDouble();
          final reorder = (p['reorder_level'] as num).toDouble();
          final avg = ((sold[p['id']] ?? 0) / window * 1000).round() / 1000;
          final left = avg > 0 ? (max(0.0, qty) / avg * 10).round() / 10 : null;
          return {
            'product_id': p['id'],
            'name': p['name'],
            'sku': p['sku'],
            'qty': qty,
            'reorder_level': reorder,
            'sold_in_window': sold[p['id']] ?? 0.0,
            'avg_daily': avg,
            'days_left': left,
            'stockout_date': left == null
                ? null
                : DateTime.now().add(Duration(minutes: (left * 24 * 60).round())).toIso8601String().substring(0, 10),
            'suggested_order': max(0.0, (avg * cover + reorder - qty).ceilToDouble()),
          };
        }(),
    ];
    (int, double) rank(Map<String, dynamic> f) => f['days_left'] != null
        ? (0, f['days_left'] as double)
        : ((f['qty'] as double) <= (f['reorder_level'] as double) ? (1, f['qty'] as double) : (2, 0));
    items.sort((a, b) {
      final (ga, va) = rank(a);
      final (gb, vb) = rank(b);
      return ga != gb ? ga - gb : (va != vb ? va.compareTo(vb) : (a['name'] as String).compareTo(b['name'] as String));
    });
    return _json(200, {'items': items, 'window_days': window, 'cover_days': cover});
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

Map<String, dynamic> _p(
  String sku,
  String name,
  int price,
  int cost,
  List<String> barcodes, {
  int tax = 1600,
  double opening = 0,
  double reorder = 0,
}) => {
  'sku': sku,
  'name': name,
  'price_cents': price,
  'cost_cents': cost,
  'tax_rate_bp': tax,
  'barcodes': barcodes,
  'opening': opening,
  'reorder_level': reorder,
};

final _seed = [
  _p('MILK-500', 'Fresh Milk 500ml', 6500, 5200, ['6161100110012'], tax: 0, opening: 36, reorder: 12),
  _p('BREAD-400', 'White Bread 400g', 6000, 4800, ['6164001234561'], tax: 0, opening: 8, reorder: 10),
  _p('SUGAR-1KG', 'Sugar 1kg', 18500, 16000, ['6161100220011'], opening: 40, reorder: 10),
  _p('RICE-2KG', 'Basmati Rice 2kg', 42000, 36000, ['6161100330010'], opening: 15, reorder: 5),
  _p('OIL-1L', 'Cooking Oil 1L', 39500, 34000, ['6161100440019'], opening: 3, reorder: 6),
  _p('TEA-100', 'Tea Leaves 100g', 12000, 9500, ['6161100550018'], opening: 24, reorder: 6),
  _p('SODA-500', 'Soda 500ml', 8000, 6000, ['5449000000996', '5449000131805'], opening: 96, reorder: 24),
  _p('WATER-1L', 'Mineral Water 1L', 7000, 4500, ['6161100660017'], opening: 48, reorder: 12),
  _p('SOAP-175', 'Bar Soap 175g', 9000, 7000, ['6001087357005'], reorder: 10),
  _p('TP-4', 'Toilet Paper 4-pack', 26000, 21000, ['6161100770016'], opening: 20, reorder: 5),
  _p('EGGS-12', 'Eggs (tray of 12)', 22000, 18500, ['2000000000121'], tax: 0, opening: 10, reorder: 4),
  _p('FLOUR-2KG', 'Maize Flour 2kg', 21000, 18000, ['6161100880015'], tax: 0, opening: 30, reorder: 8),
];
