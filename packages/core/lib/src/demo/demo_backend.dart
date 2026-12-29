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
    _datePerishables();
    // Hardware sold by a measure, added after the sales history so it
    // doesn't change it.
    for (final p in _measured) {
      final product = _create(p);
      final opening = (p['opening'] as num).toDouble();
      if (opening > 0) _move(product['id'] as String, 'receive', opening, 'Opening stock', 'owner');
    }
    _pendingLow.clear();
  }

  /// Opening stock of fresh food gets expiry dates, so the expiry report has
  /// something to show.
  void _datePerishables() {
    final today = DateTime.now();
    var n = 0;
    for (final m in _movements) {
      final name = (m['product_name'] as String).toLowerCase();
      if (m['type'] == 'receive' && (name.contains('milk') || name.contains('bread') || name.contains('yog'))) {
        m['expiry_date'] = _day(today.add(Duration(days: [2, 5, 9, 1][n++ % 4])));
      }
    }
  }

  String _day(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

  final Duration latency;
  final Duration walkInEvery;

  /// `basic` or `pro` to act as a shop on that plan; null for an unmanaged
  /// shop with everything on.
  String? plan;

  /// `active`, `grace`, `locked`, `suspended`, `not_activated` or `offline`.
  String billing;

  /// Devices set up for scanning: device id → name.
  final captureDevices = <String, String>{};

  /// Staff a manager allowed to scan: user id → allowed. They share the slots.
  final scanStaff = <String, bool>{};
  int get _slotsUsed => captureDevices.length + scanStaff.values.where((v) => v).length;

  /// Phones registered for alerts.
  final pushDevices = <String>{};

  /// Each registered phone's choice of sales alerts: token → on.
  final pushSales = <String, bool>{};

  /// The shop's remote address (opens it away from its Wi-Fi), if it has one.
  String? remoteUrl;

  /// Staff whose password a manager reset, in order: user ids.
  final passwordResets = <String>[];

  /// Stock capture mode. On by default for an unmanaged demo so stock can be
  /// entered straight away; off when acting as a shop on a plan.
  late bool captureOn = plan == null;
  DateTime? _captureUntil;
  String _captureBy = '';

  /// The receipt header and footer set in Settings.
  var _receipt = <String, dynamic>{
    'shop_name': 'Mama Njeri Supermarket',
    'address': 'Moi Avenue, Nairobi',
    'phone': '0712 345 678',
    'email': 'hello@mamanjeri.co.ke',
    'website': '',
    'tax_pin': 'P051234567X',
    'footer': 'Goods once sold are not returnable',
  };

  /// Inventory access a manager gave employees: user id → on.
  final inventoryAccess = <String, bool>{'demo-cashier': false};
  final _activeStaff = <String, bool>{};
  final _invites = <Map<String, dynamic>>[];

  /// Receipt copies opened: sale id → entries.
  final _copies = <String, List<Map<String, dynamic>>>{};

  /// Worker hours: every shift, oldest first (started_at/ended_at as DateTime).
  final shifts = <Map<String, dynamic>>[];

  bool get _pro => plan != 'basic';

  ResponseBody _proOnly(String label) =>
      _error(403, 'plan_feature', '$label is part of NK Flow Pro. Call or WhatsApp 0712 345 678.');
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
    if (method == 'POST' && path == '/auth/join') {
      final code = (body['code'] ?? '').toString().toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
      if (code.length != 8 || code == 'AAAAAAAA') {
        return _error(
          400,
          'invalid_code',
          'That join code isn’t right, or has been used. Ask your manager for a new one.',
        );
      }
      return _session('cashier');
    }

    // Demo owners reset with any 12-character code except AAAA-AAAA-AAAA.
    if (method == 'POST' && path == '/auth/owner-reset') {
      final code = (body['code'] ?? '').toString().toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
      final local = (body['email'] ?? '').toString().split('@').first.toLowerCase();
      if ((body['new_password'] ?? '').toString().length < 8) {
        return _error(400, 'bad_request', 'Choose a password of at least 8 characters.');
      }
      if (local == 'cashier' || local == 'clerk' || local == 'manager') {
        return _error(400, 'not_owner', 'That email isn’t the owner’s account in this shop.');
      }
      if (code.length != 12 || code == 'AAAAAAAAAAAA') {
        return _error(400, 'invalid_code', 'That reset code isn’t right, or has been used. Ask NK Flow for a new one.');
      }
      return _session('owner');
    }

    final role = _roleFromToken(options.headers['Authorization']?.toString().replaceFirst('Bearer ', ''));
    if (role == null) return _error(401, 'unauthorized', 'missing or invalid token');

    if (method == 'GET' && path == '/me') return _json(200, _user(role));
    // Demo sign-in takes any password, so any current password is right.
    if (method == 'POST' && path == '/auth/password') {
      final next = (body['new_password'] ?? '').toString();
      if (next.length < 8) return _error(400, 'bad_request', 'Choose a password of at least 8 characters.');
      if (next == body['current_password']) {
        return _error(400, 'bad_request', 'Choose a password different from your current one.');
      }
      return _session(role);
    }
    if (method == 'GET' && path == '/license') {
      return _json(200, _license(options.headers['X-Device-Id']?.toString(), role));
    }
    if (path == '/activation') {
      if (method == 'POST') {
        if (role != 'owner' && role != 'admin') return _forbidden();
        final code = (body['code'] ?? '').toString().toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
        if (code.length != 12 || code == 'AAAAAAAAAAAA') {
          return _error(400, 'invalid_code', 'That sign-up code isn’t right. Check it, or ask NK Flow for a new one.');
        }
        billing = 'active';
      }
      return _json(200, {
        'state': plan == null ? 'unmanaged' : (billing == 'not_activated' ? 'needs_activation' : 'activated'),
        'shop_name': 'Demo Shop',
      });
    }
    if (path == '/devices' || path.startsWith('/devices/')) {
      if (role != 'owner' && role != 'admin' && role != 'manager') return _forbidden();
      final device = options.headers['X-Device-Id']?.toString() ?? '';
      if (method == 'POST') {
        if (!captureDevices.containsKey(device) && _maxDevices > 0 && _slotsUsed >= _maxDevices) {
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
        'used': _slotsUsed,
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
    final locked = billing != 'active' && billing != 'grace';
    if (locked && ((method == 'POST' && path == '/sales') || segments.firstOrNull == 'reports')) {
      return _error(402, 'subscription_locked', "This shop's NK Flow subscription has expired. Call 0712 345 678.");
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
    if (method == 'GET' && path == '/connect') {
      return _json(200, {
        'urls': ['http://192.168.1.20:8080', 'http://10.0.0.5:8080'],
        'port': '8080',
        'remote_url': ?remoteUrl,
      });
    }
    if (path == '/push/devices') {
      if (role != 'owner' && role != 'admin' && role != 'manager') return _forbidden();
      final token = body['token'] as String? ?? '';
      if (method == 'DELETE') {
        pushDevices.remove(token);
        return ResponseBody.fromString('', 204);
      }
      pushDevices.add(token);
      final sales = body['sales'] as bool? ?? pushSales[token] ?? (role == 'owner' || role == 'admin');
      pushSales[token] = sales;
      return _json(200, {'sales': sales});
    }
    if (path == '/staff' || path.startsWith('/staff/')) {
      if (role != 'owner' && role != 'admin' && role != 'manager') return _forbidden();
      return _staffAdmin(method, segments, body, role);
    }
    if (path == '/settings/receipt') {
      if (method == 'PUT') {
        if (role != 'owner' && role != 'admin' && role != 'manager') return _forbidden();
        if (!_pro) return _proOnly('Company information');
        _receipt = {
          for (final k in ['shop_name', 'address', 'phone', 'email', 'website', 'tax_pin', 'footer'])
            k: (body[k] ?? '').toString().trim(),
        };
      }
      return _json(200, _receipt);
    }
    if (path == '/inventory/capture-mode') {
      if (method == 'PUT') {
        if (role != 'owner' && role != 'admin' && role != 'manager') return _forbidden();
        captureOn = body['on'] == true;
        final hours = (body['hours'] as num?)?.toInt();
        _captureUntil = captureOn && hours != null ? DateTime.now().add(Duration(hours: hours)) : null;
        _captureBy = _user(role)['name'] as String;
      }
      if (_captureUntil != null && DateTime.now().isAfter(_captureUntil!)) {
        captureOn = false;
        _captureUntil = null;
      }
      return _json(200, {
        'on': captureOn,
        'since': captureOn ? DateTime.now().toUtc().toIso8601String() : null,
        'until': _captureUntil?.toUtc().toIso8601String(),
        'changed_by': _captureBy,
      });
    }
    if (path == '/inventory/expiring' && method == 'GET') {
      if (!_pro) return _proOnly('Expiry tracking');
      return _expiring(int.tryParse(options.uri.queryParameters['days'] ?? '') ?? 30);
    }
    if (path == '/inventory/movements') {
      if (method == 'GET') return _history(options.uri.queryParameters);
      if (method == 'POST') {
        if (role == 'cashier' && !(inventoryAccess['demo-cashier'] ?? false)) {
          return _error(
            403,
            'no_inventory_access',
            'Your account is for the till. Ask a manager to give you Inventory access.',
          );
        }
        if (!captureOn) {
          return _error(
            403,
            'capture_mode_off',
            'Stock entry is off. A manager can turn on stock capture from the dashboard.',
          );
        }
        final dated = ((body['items'] as List?) ?? const []).any((i) => (i as Map)['expiry_date'] != null);
        if (dated && !_pro) return _proOnly('Expiry tracking');
        return _record(body, role);
      }
    }

    if (path == '/credit' && method == 'GET') {
      if (role == 'stock_clerk') return _forbidden();
      if (!_pro) return _proOnly('Credit sales');
      return _creditList(options.uri.queryParameters);
    }
    if (segments.firstOrNull == 'shifts') {
      if (!_pro) return _proOnly('Worker hours');
      return _shifts(method, segments, options.uri.queryParameters, body, role);
    }
    if (segments.isNotEmpty && segments.first == 'sales') {
      if (role == 'stock_clerk') return _forbidden();
      final q = options.uri.queryParameters;
      final mine = role == 'cashier' ? 'demo-$role' : null;
      switch ((method, segments.length)) {
        case ('POST', 1):
          return _sell(body, role);
        case ('GET', 1):
          final from = DateTime.tryParse(q['from'] ?? '');
          if (!_pro && from != null && from.isBefore(DateTime.now().subtract(const Duration(hours: 48)))) {
            return _error(403, 'plan_feature', 'Older receipts are kept in the receipt archive, part of NK Flow Pro.');
          }
          final search = (q['q'] ?? '').trim().replaceFirst('#', '').toLowerCase();
          final phone = search.replaceAll(RegExp(r'[^0-9+]'), '');
          bool matches(Map<String, dynamic> x) =>
              search.isEmpty ||
              '${x['receipt_no']}' == search ||
              (x['customer_name'] as String? ?? '').toLowerCase().contains(search) ||
              (x['cashier_name'] as String).toLowerCase().contains(search) ||
              (phone.isNotEmpty && (x['customer_phone'] as String? ?? '').contains(phone));
          return _json(200, {
            'items': [
              for (final x
                  in _salesIn(q, mine)
                      .where(matches)
                      .toList()
                      .reversed
                      .skip(int.tryParse(q['offset'] ?? '') ?? 0)
                      .take(int.tryParse(q['limit'] ?? '') ?? 50))
                _saleJson(x, withLines: false),
            ],
          });
        case ('POST', 3) when segments[2] == 'credit-payments':
          if (!_pro) return _proOnly('Credit sales');
          return _payCredit(segments[1], body, role);
        case ('POST', 3) when segments[2] == 'copies':
          final x = _sales.where((x) => x['id'] == segments[1]);
          if (x.isEmpty) return _error(404, 'not_found', 'sale not found');
          (_copies[segments[1]] ??= []).insert(0, {
            'user_name': _user(role)['name'],
            'reason': body['reason'] ?? '',
            'created_at': DateTime.now().toUtc().toIso8601String(),
          });
          return _json(201, {'items': _copies[segments[1]]});
        case ('GET', 3) when segments[2] == 'copies':
          if (!_pro) return _proOnly('Receipt archive');
          return _json(200, {'items': _copies[segments[1]] ?? const []});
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
        case 'period':
          if (!_pro) return _proOnly('Weekly & monthly reports');
          return _period(q, offset);
        case 'forecast':
          return _forecast(int.tryParse(q['days'] ?? '') ?? 28, int.tryParse(q['cover'] ?? '') ?? 14);
        case 'staff':
          if (!_pro) return _proOnly('Staff & customer performance');
          return _staff(_salesIn(q, null), offset);
        case 'customers':
          if (!_pro) return _proOnly('Staff & customer performance');
          return _customers(_salesIn(q, null));
        case 'products' when segments.length == 2:
          if (!_pro) return _proOnly('Product insights');
          return _productInsights(int.tryParse(q['days'] ?? '') ?? 30);
        case 'products' when segments.length == 4 && segments[3] == 'deliveries':
          if (!_pro) return _proOnly('Product insights');
          final p = _products[segments[2]];
          if (p == null) return _error(404, 'not_found', 'product not found');
          return _json(200, {'name': p['name'], 'items': _fifo(segments[2]).reversed.toList()});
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
    'active': _activeStaff['demo-$role'] ?? true,
    'created_at': '2026-01-01T00:00:00Z',
    'inventory_access': inventoryAccess['demo-$role'] ?? false,
    'can_scan': scanStaff['demo-$role'] ?? false,
  };

  // Staff -------------------------------------------------------------------

  ResponseBody _staffAdmin(String method, List<String> segments, Map<String, dynamic> body, String by) {
    final owner = by == 'owner' || by == 'admin';
    if (method == 'GET' && segments.length == 1) {
      return _json(200, {
        'staff': [
          for (final r in ['owner', 'manager', 'stock_clerk', 'cashier']) _user(r),
        ],
        'invites': _invites,
      });
    }
    if (method == 'POST' && segments.length == 2 && segments[1] == 'invites') {
      final manager = body['role'] == 'manager';
      if (manager && !owner) return _error(403, 'forbidden', 'Only the owner can add managers.');
      const alphabet = '346789ABCDEFGHJKMNPQRTUVWXY';
      final raw = List.generate(8, (_) => alphabet[_rng.nextInt(alphabet.length)]).join();
      final code = '${raw.substring(0, 4)}-${raw.substring(4)}';
      final invite = {
        'id': 'demo-invite-${_nextId++}',
        'hint': raw.substring(4),
        'role': manager ? 'manager' : 'cashier',
        'inventory_access': !manager && body['inventory_access'] == true,
        'created_by': 'Demo Owner',
        'created_at': DateTime.now().toUtc().toIso8601String(),
        'expires_at': DateTime.now().add(const Duration(days: 7)).toUtc().toIso8601String(),
      };
      _invites.insert(0, invite);
      return _json(201, {'code': code, 'invite': invite});
    }
    if (method == 'DELETE' && segments.length == 3 && segments[1] == 'invites') {
      _invites.removeWhere((i) => i['id'] == segments[2]);
      return ResponseBody.fromString('', 204);
    }
    if (method == 'PATCH' && segments.length == 2) {
      final id = segments[1];
      final role = id.replaceFirst('demo-', '');
      final allowed = role == 'cashier' || role == 'stock_clerk' || (role == 'manager' && owner);
      if (role == by) return _error(400, 'bad_request', 'You can’t change your own account here.');
      if (!allowed) return _error(403, 'forbidden', 'Only the owner can change a manager’s account.');
      if (body['inventory_access'] is bool && role == 'cashier') inventoryAccess[id] = body['inventory_access'] as bool;
      if (body['can_scan'] is bool) {
        final on = body['can_scan'] as bool;
        if (on && !(scanStaff[id] ?? false) && _maxDevices > 0 && _slotsUsed >= _maxDevices) {
          return _error(
            409,
            'device_limit',
            'All scanning slots are in use. Turn scanning off for someone else, remove a device, or upgrade to add more.',
          );
        }
        scanStaff[id] = on;
      }
      if (body['active'] is bool) _activeStaff[id] = body['active'] as bool;
      return _json(200, _user(role));
    }
    if (method == 'POST' && segments.length == 3 && segments[2] == 'password') {
      final role = segments[1].replaceFirst('demo-', '');
      if (role == by) return _error(400, 'bad_request', 'Change your own password from your account menu.');
      final allowed = role == 'cashier' || role == 'stock_clerk' || (role == 'manager' && owner);
      if (!allowed) return _error(403, 'forbidden', 'Only the owner can reset a manager’s password.');
      if ((body['new_password'] ?? '').toString().length < 8) {
        return _error(400, 'bad_request', 'Choose a password of at least 8 characters.');
      }
      passwordResets.add(segments[1]);
      return ResponseBody.fromString('', 204);
    }
    return _error(404, 'not_found', 'not found');
  }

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
      'unit': body['unit'] ?? 'pcs',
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
    final expiry = {
      for (final it in items)
        if (it['expiry_date'] != null) it['product_id'].toString(): it['expiry_date'].toString(),
    };
    final moved = [
      for (final MapEntry(:key, :value) in deltas.entries)
        _move(key, type as String, value, note, role)..addAll({if (expiry[key] != null) 'expiry_date': expiry[key]}),
    ];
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
        const regulars = [
          ('Wanjiku', '0712000111'),
          ('Otieno', '0722000222'),
          ('Achieng', '0733000333'),
          ('Kamau', '0711000444'),
        ];
        final regular = rng.nextInt(10) < 4 ? regulars[rng.nextInt(regulars.length)] : null;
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
          customerName: regular == null ? '' : regular.$1,
          customerPhone: regular == null ? '' : regular.$2,
        );
      }
    }
    // Two regulars bought on credit: Achieng has paid part of hers back.
    for (final (i, (name, phone, repaid)) in [('Achieng', '0733000333', 30000), ('Kamau', '0711000444', 0)].indexed) {
      final lines = [for (final p in products.take(2 + i)) _line(p, 2)];
      final total = lines.fold<int>(0, (a, l) => a + (l['line_total_cents'] as int));
      final at = DateTime(today.year, today.month, today.day).subtract(Duration(days: 5 - i * 2, hours: -11));
      final sale = _storeSale(
        clientId: 'seed-credit-$i',
        lines: lines,
        discount: 0,
        payments: [
          {'method': 'credit', 'amount_cents': total, 'reference': ''},
        ],
        role: 'cashier',
        at: at.toUtc(),
        customerName: name,
        customerPhone: phone,
      );
      if (repaid > 0) {
        sale['credit_payments'] = [
          {
            'id': 'demo-cp-seed-$i',
            'method': 'mobile',
            'amount_cents': min(repaid, total - 100),
            'reference': '',
            'received_by': 'Grace',
            'created_at': at.add(const Duration(days: 2)).toUtc().toIso8601String(),
          },
        ];
      }
    }
  }

  Map<String, dynamic> _line(Map<String, dynamic> p, double qty) => {
    'product_id': p['id'],
    'name': p['name'],
    'qty': qty,
    'unit': p['unit'] ?? 'pcs',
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
    String customerName = '',
    String customerPhone = '',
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
      'customer_name': customerName,
      'customer_phone': customerPhone,
      'item_count': lines.fold<double>(0, (a, l) => a + (l['qty'] as double)),
      'items': lines,
      'payments': payments,
    };
    _sales.add(sale);
    return sale;
  }

  Map<String, dynamic> _saleJson(Map<String, dynamic> x, {bool withLines = true}) {
    final credit = (x['payments'] as List)
        .cast<Map<String, dynamic>>()
        .where((p) => p['method'] == 'credit')
        .fold<int>(0, (a, p) => a + (p['amount_cents'] as int));
    final repaid = _repaid(x);
    final balance = max(0, credit - repaid);
    return {
      ...x,
      'created_at': (x['created_at'] as DateTime).toIso8601String(),
      'items': withLines ? x['items'] : const [],
      'payments': withLines ? x['payments'] : const [],
      'credit_cents': credit,
      'repaid_cents': repaid,
      'balance_cents': balance,
      'payment_status': balance <= 0 ? 'paid' : (balance >= (x['total_cents'] as int) ? 'unpaid' : 'partial'),
      'credit_payments': withLines ? (x['credit_payments'] ?? const []) : const [],
    };
  }

  int _repaid(Map<String, dynamic> x) => ((x['credit_payments'] as List?) ?? const [])
      .cast<Map<String, dynamic>>()
      .fold<int>(0, (a, p) => a + (p['amount_cents'] as int));

  // Credit sales ----------------------------------------------------------------

  ResponseBody _creditList(Map<String, String> q) {
    final status = q['status'] ?? 'open';
    final search = (q['q'] ?? '').trim().toLowerCase();
    bool keep(Map<String, dynamic> j) {
      final s = j['payment_status'];
      final ok = switch (status) {
        'open' => s != 'paid',
        'all' => true,
        _ => s == status,
      };
      return ok &&
          (search.isEmpty ||
              '${j['receipt_no']}' == search ||
              (j['customer_name'] as String).toLowerCase().contains(search) ||
              (j['customer_phone'] as String).contains(search));
    }

    final credit = [
      for (final x in _sales.reversed)
        if ((x['payments'] as List).any((p) => (p as Map)['method'] == 'credit')) _saleJson(x, withLines: false),
    ];
    final open = credit.where((j) => (j['balance_cents'] as int) > 0);
    return _json(200, {
      'items': credit.where(keep).toList(),
      'totals': {
        'outstanding_cents': open.fold<int>(0, (a, j) => a + (j['balance_cents'] as int)),
        'open_sales': open.length,
        'customers': open.map((j) => j['customer_phone']).toSet().length,
      },
    });
  }

  ResponseBody _payCredit(String id, Map<String, dynamic> body, String role) {
    final x = _sales.where((x) => x['id'] == id).firstOrNull;
    if (x == null) return _error(404, 'not_found', 'sale not found');
    final j = _saleJson(x);
    final balance = j['balance_cents'] as int;
    final amount = (body['amount_cents'] as num?)?.toInt() ?? 0;
    final method = body['method']?.toString() ?? '';
    if (!['cash', 'card', 'mobile', 'other'].contains(method)) {
      return _error(400, 'bad_request', 'payment method must be cash, card, mobile or other');
    }
    if ((j['credit_cents'] as int) == 0) return _error(400, 'bad_request', "this sale wasn't on credit");
    if (balance <= 0) return _error(409, 'already_paid', 'This sale is already paid in full.');
    if (amount <= 0) return _error(400, 'bad_request', 'the amount must be greater than 0');
    if (amount > balance) {
      return _error(400, 'more_than_owed', "That's more than is owed: ${(balance / 100).toStringAsFixed(2)}.");
    }
    (x['credit_payments'] ??= <Map<String, dynamic>>[]).add({
      'id': 'demo-cp${_nextId++}',
      'method': method,
      'amount_cents': amount,
      'reference': body['reference'] ?? '',
      'received_by': _user(role)['name'],
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    return _json(201, _saleJson(x));
  }

  // Weekly and monthly reports -------------------------------------------------

  ResponseBody _period(Map<String, String> q, int offset) {
    final from = DateTime.parse(q['from']!);
    final to = DateTime.parse(q['to']!);
    final sales = _salesIn(q, null).toList();
    Map<String, dynamic> decode(ResponseBody r) => jsonDecode(utf8.decode(_bodies[r]!)) as Map<String, dynamic>;
    final days = <Map<String, dynamic>>[];
    for (
      var d = from.toUtc().add(Duration(minutes: offset));
      d.isBefore(to.toUtc().add(Duration(minutes: offset)));
      d = d.add(const Duration(days: 1))
    ) {
      final key =
          '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-'
          '${d.day.toString().padLeft(2, '0')}';
      final those = sales.where((x) {
        final l = (x['created_at'] as DateTime).toUtc().add(Duration(minutes: offset));
        return l.year == d.year && l.month == d.month && l.day == d.day;
      });
      days.add({
        'date': key,
        'total_cents': those.fold<int>(0, (a, x) => a + (x['total_cents'] as int)),
        'sale_count': those.length,
      });
    }
    var given = 0, collected = 0;
    for (final x in sales) {
      for (final p in (x['payments'] as List).cast<Map<String, dynamic>>()) {
        if (p['method'] == 'credit') given += p['amount_cents'] as int;
      }
    }
    for (final x in _sales) {
      for (final c in ((x['credit_payments'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
        final at = DateTime.parse(c['created_at'] as String);
        if (!at.isBefore(from) && at.isBefore(to)) collected += c['amount_cents'] as int;
      }
    }
    final totals = decode(_creditList(const {'status': 'open'}))['totals'] as Map<String, dynamic>;
    return _json(200, {
      'from': from.toUtc().toIso8601String(),
      'to': to.toUtc().toIso8601String(),
      'summary': _summary(sales, withCost: true),
      'days': days,
      'top_products': decode(_top(sales, 20))['items'],
      'by_cashier': decode(_breakdown(sales, 'cashier'))['items'],
      'credit': {
        'given_cents': given,
        'collected_cents': collected,
        'outstanding_cents': totals['outstanding_cents'],
        'open_sales': totals['open_sales'],
      },
    });
  }

  // Worker hours -----------------------------------------------------------------

  Map<String, dynamic> _shiftJson(Map<String, dynamic> s, DateTime now) => {
    'id': s['id'],
    'user_id': s['user_id'],
    'user_name': s['user_name'],
    'started_at': (s['started_at'] as DateTime).toUtc().toIso8601String(),
    'ended_at': (s['ended_at'] as DateTime?)?.toUtc().toIso8601String(),
    'ended_by': s['ended_by'] ?? '',
    'seconds': ((s['ended_at'] as DateTime? ?? now).difference(s['started_at'] as DateTime)).inSeconds.toDouble(),
  };

  ResponseBody _shifts(
    String method,
    List<String> segments,
    Map<String, String> q,
    Map<String, dynamic> body,
    String role,
  ) {
    final now = DateTime.now();
    final me = _user(role);
    Map<String, dynamic>? openOf(String user) =>
        shifts.where((s) => s['user_id'] == user && s['ended_at'] == null).firstOrNull;
    final manager = role == 'owner' || role == 'admin' || role == 'manager';
    switch ((method, segments.elementAtOrNull(1))) {
      case ('GET', 'me'):
        final open = openOf(me['id'] as String);
        return _json(200, {'shift': open == null ? null : _shiftJson(open, now)});
      case ('POST', 'clock-in'):
        if (openOf(me['id'] as String) != null) {
          return _error(409, 'already_clocked_in', "You're already clocked in.");
        }
        final s = {'id': 'demo-shift-${_nextId++}', 'user_id': me['id'], 'user_name': me['name'], 'started_at': now};
        shifts.add(s);
        return _json(201, {'shift': _shiftJson(s, now)});
      case ('POST', 'clock-out'):
        final open = openOf(me['id'] as String);
        if (open == null) return _error(409, 'not_clocked_in', "You aren't clocked in.");
        open['ended_at'] = now;
        return _json(200, {'shift': _shiftJson(open, now)});
      case ('POST', final id?) when segments.elementAtOrNull(2) == 'end':
        if (!manager) return _forbidden();
        final s = shifts.where((s) => s['id'] == id && s['ended_at'] == null).firstOrNull;
        if (s == null) return _error(404, 'not_found', 'no open shift with that id');
        s['ended_at'] = now;
        s['ended_by'] = me['name'];
        return _json(200, {'shift': _shiftJson(s, now)});
      case ('GET', null):
        if (!manager) return _forbidden();
        final from = DateTime.tryParse(q['from'] ?? '') ?? now.subtract(const Duration(days: 7));
        final to = DateTime.tryParse(q['to'] ?? '') ?? now;
        final inRange = shifts
            .where(
              (s) => (s['started_at'] as DateTime).isBefore(to) && (s['ended_at'] as DateTime? ?? now).isAfter(from),
            )
            .toList();
        final people = <String, Map<String, dynamic>>{};
        for (final s in inRange) {
          final start = (s['started_at'] as DateTime).isBefore(from) ? from : s['started_at'] as DateTime;
          final endRaw = s['ended_at'] as DateTime? ?? now;
          final end = endRaw.isAfter(to) ? to : endRaw;
          final p = people.putIfAbsent(s['user_id'] as String, () {
            final r = (s['user_id'] as String).replaceFirst('demo-', '');
            return {'user_id': s['user_id'], 'name': s['user_name'], 'role': r, 'seconds': 0.0, 'shifts': 0};
          });
          p['seconds'] = (p['seconds'] as double) + end.difference(start).inSeconds;
          p['shifts'] = (p['shifts'] as int) + 1;
          p['on_shift'] = openOf(s['user_id'] as String) != null;
        }
        return _json(200, {
          'from': from.toUtc().toIso8601String(),
          'to': to.toUtc().toIso8601String(),
          'people': people.values.toList()..sort((a, b) => (b['seconds'] as double).compareTo(a['seconds'] as double)),
          'shifts': [for (final s in inRange.reversed) _shiftJson(s, now)],
        });
    }
    return _error(404, 'not_found', 'no demo route for $method /${segments.join('/')}');
  }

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
    if (pays.any((p) => p['method'] == 'credit') && !offline) {
      if (!_pro) return _proOnly('Credit sales');
      final named = (body['customer_name'] ?? '').toString().trim().isNotEmpty;
      final phoned = (body['customer_phone'] ?? '').toString().trim().isNotEmpty;
      if (!named || !phoned) {
        return _error(400, 'bad_request', "a sale on credit needs the customer's name and phone number");
      }
    }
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
      customerName: (body['customer_name'] ?? '').toString().trim(),
      customerPhone: (body['customer_phone'] ?? '').toString().replaceAll(RegExp(r'[^0-9+]'), ''),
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

  // Pro reports ---------------------------------------------------------------

  ResponseBody _staff(Iterable<Map<String, dynamic>> sales, int offsetMinutes) {
    final byCashier = <String, List<Map<String, dynamic>>>{};
    for (final x in sales) {
      (byCashier[x['cashier_id'] as String] ??= []).add(x);
    }
    String key(DateTime d) => d.toUtc().add(Duration(minutes: offsetMinutes)).toIso8601String().substring(0, 10);
    final days = <String>{for (final x in sales) key(x['created_at'] as DateTime)}.toList()..sort();
    final rows = [
      for (final MapEntry(:key, :value) in byCashier.entries)
        () {
          final total = value.fold<int>(0, (a, x) => a + (x['total_cents'] as int));
          final items = value.fold<double>(0, (a, x) => a + (x['item_count'] as double));
          final worked = {for (final x in value) key0(x['created_at'] as DateTime, offsetMinutes)}.length;
          final perDay = <String, (int, int)>{};
          for (final x in value) {
            final k = key0(x['created_at'] as DateTime, offsetMinutes);
            final (t, c) = perDay[k] ?? (0, 0);
            perDay[k] = (t + (x['total_cents'] as int), c + 1);
          }
          return {
            'id': key,
            'name': value.first['cashier_name'],
            'role': key.replaceFirst('demo-', ''),
            'sale_count': value.length,
            'total_cents': total,
            'discount_cents': value.fold<int>(0, (a, x) => a + (x['discount_cents'] as int)),
            'items': items,
            'avg_ticket_cents': total ~/ value.length,
            'items_per_sale': (items / value.length * 10).round() / 10,
            'days_worked': worked,
            'per_day_cents': worked == 0 ? 0 : total ~/ worked,
            'customers': value.where((x) => (x['customer_phone'] as String? ?? '').isNotEmpty).length,
            'last_sale': (value.last['created_at'] as DateTime).toIso8601String(),
            'daily': [
              for (final d in days) {'date': d, 'total_cents': perDay[d]?.$1 ?? 0, 'sale_count': perDay[d]?.$2 ?? 0},
            ],
          };
        }(),
    ]..sort((a, b) => (b['total_cents'] as int) - (a['total_cents'] as int));
    return _json(200, {'items': rows});
  }

  static String key0(DateTime d, int offsetMinutes) =>
      d.toUtc().add(Duration(minutes: offsetMinutes)).toIso8601String().substring(0, 10);

  ResponseBody _customers(Iterable<Map<String, dynamic>> sales) {
    final byPhone = <String, List<Map<String, dynamic>>>{};
    for (final x in sales.where((x) => (x['customer_phone'] as String? ?? '').isNotEmpty)) {
      (byPhone[x['customer_phone'] as String] ??= []).add(x);
    }
    final first = sales.isEmpty ? null : sales.first['created_at'] as DateTime;
    final rows = [
      for (final MapEntry(:key, :value) in byPhone.entries)
        {
          'phone': key,
          'name': value.last['customer_name'],
          'visits': value.length,
          'total_cents': value.fold<int>(0, (a, x) => a + (x['total_cents'] as int)),
          'avg_ticket_cents': value.fold<int>(0, (a, x) => a + (x['total_cents'] as int)) ~/ value.length,
          'first_visit': (value.first['created_at'] as DateTime).toIso8601String(),
          'last_visit': (value.last['created_at'] as DateTime).toIso8601String(),
          'returning': _sales.any(
            (x) => x['customer_phone'] == key && first != null && (x['created_at'] as DateTime).isBefore(first),
          ),
        },
    ]..sort((a, b) => (b['total_cents'] as int) - (a['total_cents'] as int));
    final identified = byPhone.values.expand((v) => v);
    return _json(200, {
      'items': rows,
      'summary': {
        'customers': rows.length,
        'returning': rows.where((r) => r['returning'] == true || (r['visits'] as int) > 1).length,
        'identified_sales': identified.length,
        'identified_cents': identified.fold<int>(0, (a, x) => a + (x['total_cents'] as int)),
        'all_sales': sales.length,
        'all_cents': sales.fold<int>(0, (a, x) => a + (x['total_cents'] as int)),
      },
    });
  }

  /// Deliveries of a product, oldest first, sold oldest-first.
  List<Map<String, dynamic>> _fifo(String productId) {
    final out = <Map<String, dynamic>>[];
    var first = 0;
    var debt = 0.0;
    for (final m in _movements.where((m) => m['product_id'] == productId)) {
      final delta = (m['delta'] as num).toDouble();
      final at = m['created_at'] as String;
      if (m['type'] == 'receive' && delta > 0) {
        final repay = min(debt, delta);
        debt -= repay;
        out.add({
          'received_at': at,
          'qty': delta,
          'remaining': _round(delta - repay),
          'expiry_date': m['expiry_date'],
          'sold_out_at': delta - repay <= 0 ? at : null,
          'opening': m['note'] == 'Opening stock',
        });
      } else if (delta > 0 && out.isNotEmpty) {
        out.last['qty'] = _round((out.last['qty'] as double) + delta);
        out.last['remaining'] = _round((out.last['remaining'] as double) + delta);
        out.last['sold_out_at'] = null;
        first = min(first, out.length - 1);
      } else if (delta < 0) {
        var need = -delta;
        while (need > 0 && first < out.length) {
          final d = out[first];
          final take = min(need, d['remaining'] as double);
          d['remaining'] = _round((d['remaining'] as double) - take);
          need = _round(need - take);
          if (d['remaining'] == 0) {
            d['sold_out_at'] ??= at;
            first++;
          }
        }
        debt += need;
      }
    }
    return out;
  }

  ResponseBody _expiring(int days) {
    final today = DateTime.now();
    final start = DateTime(today.year, today.month, today.day);
    final rows = <Map<String, dynamic>>[];
    for (final id in {
      for (final m in _movements)
        if (m['expiry_date'] != null) m['product_id'] as String,
    }) {
      final p = _products[id]!;
      for (final d in _fifo(id)) {
        if (d['expiry_date'] == null || (d['remaining'] as double) <= 0) continue;
        final left = DateTime.parse(d['expiry_date'] as String).difference(start).inDays;
        if (left > days) continue;
        rows.add({
          'product_id': id,
          'name': p['name'],
          'sku': p['sku'],
          'expiry_date': d['expiry_date'],
          'days_left': left,
          'remaining': d['remaining'],
          'received_at': d['received_at'],
          'price_cents': p['price_cents'],
          'cost_cents': p['cost_cents'],
        });
      }
    }
    rows.sort((a, b) => (a['days_left'] as int) - (b['days_left'] as int));
    return _json(200, {'items': rows});
  }

  ResponseBody _productInsights(int window) {
    final since = DateTime.now().subtract(Duration(days: window));
    final units = <String, double>{};
    final revenue = <String, int>{};
    final last = <String, DateTime>{};
    for (final x in _sales) {
      final at = x['created_at'] as DateTime;
      for (final l in (x['items'] as List).cast<Map<String, dynamic>>()) {
        final id = l['product_id'] as String;
        if (last[id] == null || at.isAfter(last[id]!)) last[id] = at;
        if (at.isBefore(since)) continue;
        units[id] = (units[id] ?? 0) + (l['qty'] as double);
        revenue[id] = (revenue[id] ?? 0) + (l['line_total_cents'] as int);
      }
    }
    final rates = [for (final u in units.values) u / window]..sort();
    double q(double p) => rates.isEmpty ? 0 : rates[min(rates.length - 1, (p * rates.length).floor())];
    final rows = <Map<String, dynamic>>[];
    for (final p in _products.values.where((p) => p['active'] == true && p['track_stock'] == true)) {
      final id = p['id'] as String;
      final u = units[id] ?? 0;
      final perDay = (u / window * 100).round() / 100;
      final onHand = (p['stock_qty'] as num).toDouble();
      final deliveries = _fifo(id).where((d) => d['opening'] != true).toList();
      final timed = deliveries.where((d) => d['sold_out_at'] != null).toList();
      final current = deliveries.where((d) => (d['remaining'] as double) > 0).firstOrNull;
      rows.add({
        'id': id,
        'name': p['name'],
        'sku': p['sku'],
        'on_hand': onHand,
        'units': u,
        'revenue_cents': revenue[id] ?? 0,
        'per_day': perDay,
        'days_of_cover': u == 0 ? null : (max(onHand, 0) / (u / window) * 10).round() / 10,
        'last_sale': last[id]?.toIso8601String(),
        'days_since_sale': last[id] == null
            ? null
            : (DateTime.now().difference(last[id]!).inHours / 24 * 10).round() / 10,
        'pace': u == 0
            ? (onHand > 0 ? 'not_selling' : 'idle')
            : rates.length >= 4 && perDay >= q(0.75)
            ? 'fast'
            : rates.length >= 4 && perDay <= q(0.25)
            ? 'slow'
            : 'steady',
        'avg_days_to_sell': timed.isEmpty
            ? null
            : timed
                      .map(
                        (d) =>
                            DateTime.parse(
                              d['sold_out_at'] as String,
                            ).difference(DateTime.parse(d['received_at'] as String)).inHours /
                            24,
                      )
                      .reduce((a, b) => a + b) /
                  timed.length,
        'deliveries_timed': timed.length,
        'current_sold_share': current == null
            ? null
            : (((current['qty'] as double) - (current['remaining'] as double)) / (current['qty'] as double) * 100)
                      .round() /
                  100,
        'current_days': current == null
            ? null
            : DateTime.now().difference(DateTime.parse(current['received_at'] as String)).inHours / 24,
      });
    }
    rows.sort((a, b) => ((b['per_day'] as double) - (a['per_day'] as double)).sign.toInt());
    return _json(200, {'items': rows, 'window_days': window});
  }

  int get _maxDevices => switch (plan) {
    'basic' => 1,
    'pro' => 4,
    _ => 0,
  };

  Map<String, dynamic> _license(String? device, String role) {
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
            'sales_push',
            'staff_performance',
            'product_insights',
            'expiry_tracking',
            'receipt_archive',
            'credit_sales',
            'company_info',
            'period_reports',
            'staff_hours',
            'barcode_labels',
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
          'not_activated' || 'offline' => null,
          _ => paid.difference(today).inDays,
        },
        'locks_on': managed ? day(lockDay) : null,
        'locked': billing != 'active' && billing != 'grace',
        'managed': managed,
      },
      'catalog': [
        {'key': 'charts', 'label': 'Dashboard charts'},
        {'key': 'low_stock_push', 'label': 'Low-stock phone alerts'},
        {'key': 'sales_push', 'label': 'Sales phone alerts'},
        {'key': 'staff_performance', 'label': 'Staff & customer performance'},
        {'key': 'product_insights', 'label': 'Product insights'},
        {'key': 'expiry_tracking', 'label': 'Expiry tracking'},
        {'key': 'receipt_archive', 'label': 'Receipt archive'},
        {'key': 'credit_sales', 'label': 'Credit sales'},
        {'key': 'company_info', 'label': 'Company information'},
        {'key': 'period_reports', 'label': 'Weekly & monthly reports'},
        {'key': 'staff_hours', 'label': 'Worker hours'},
        {'key': 'barcode_labels', 'label': 'Barcode labels'},
      ],
      'device': {
        'id': device,
        'capture': _maxDevices == 0 || captureDevices.containsKey(device) || (scanStaff['demo-$role'] ?? false),
      },
      'devices': {'used': _slotsUsed, 'max': _maxDevices},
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

  ResponseBody _json(int status, Object? body) {
    final text = jsonEncode(body);
    final res = ResponseBody.fromString(
      text,
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
    _bodies[res] = utf8.encode(text);
    return res;
  }

  /// What each response carries, so one demo route can reuse another's.
  final _bodies = Expando<List<int>>();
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
  String unit = 'pcs',
}) => {
  'unit': unit,
  'sku': sku,
  'name': name,
  'price_cents': price,
  'cost_cents': cost,
  'tax_rate_bp': tax,
  'barcodes': barcodes,
  'opening': opening,
  'reorder_level': reorder,
};

/// Hardware sold by the metre, kilogram and litre, for showing units.
final _measured = [
  _p('CAB-CU-2.5', 'Copper cable 2.5mm', 8500, 6000, ['2000000002507'], opening: 100, reorder: 20, unit: 'm'),
  _p('PIPE-PVC-20', 'PVC pipe 20mm', 12000, 8500, ['2000000002002'], opening: 60, reorder: 12, unit: 'm'),
  _p('NAIL-3IN', 'Wire nails 3 inch', 25000, 19000, ['2000000003000'], opening: 25, reorder: 5, unit: 'kg'),
  _p('PAINT-WHT', 'White emulsion paint', 45000, 36000, ['2000000004007'], opening: 40, reorder: 8, unit: 'l'),
];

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
