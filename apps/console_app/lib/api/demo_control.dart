import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// An in-memory control plane with six sample shops, so the console can be
/// tried (and tested) without a server. Any email and password sign in.
class DemoControl implements HttpClientAdapter {
  DemoControl({DateTime? now}) : _now = now ?? DateTime.now() {
    _seed();
  }

  final DateTime _now;
  final _rng = Random(11);
  final _shops = <Map<String, dynamic>>[];
  var _nextBusiness = 1;

  /// Puts a shop under the business called [name] (made if new), or none.
  void _setBusiness(Map<String, dynamic> shop, String? name) {
    name = (name ?? '').trim();
    if (name.isEmpty) {
      shop['business'] = null;
      return;
    }
    final existing = _shops
        .map((s) => s['business'] as Map<String, dynamic>?)
        .where((b) => b != null && (b['name'] as String).toLowerCase() == name!.toLowerCase())
        .firstOrNull;
    shop['business'] = existing ?? {'id': 'demo-business-${_nextBusiness++}', 'name': name};
  }

  final _incidents = <Map<String, dynamic>>[];
  final _errors = <Map<String, dynamic>>[];
  var _tokens = 0;
  var _incidentId = 0;

  /// Alerts "sent" by the test-alert button.
  int testAlerts = 0;

  /// Shops an owner reset code was made for, in order.
  final ownerResets = <String>[];

  String _iso(DateTime t) => t.toUtc().toIso8601String();

  /// A sign-up code for [shop], recorded on it the way the control plane does.
  Map<String, dynamic> _newCode(Map<String, dynamic> shop) {
    const alphabet = '346789ABCDEFGHJKMNPQRTUVWXY';
    final chars = List.generate(12, (_) => alphabet[_rng.nextInt(alphabet.length)]).join();
    final code = '${chars.substring(0, 4)}-${chars.substring(4, 8)}-${chars.substring(8)}';
    final expires = _iso(DateTime.now().add(const Duration(days: 7)));
    shop['signup_code'] = {
      'hint': chars.substring(8),
      'created_at': _iso(DateTime.now()),
      'expires_at': expires,
      'used_at': null,
    };
    return {'signup_code': code, 'expires_at': expires, 'hint': chars.substring(8)};
  }

  String _day(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

  final _payments = <String, List<Map<String, dynamic>>>{};

  static const _catalog = [
    {'key': 'charts', 'label': 'Dashboard charts', 'about': 'Sales, hourly and staff charts. Without it, tables.'},
    {'key': 'low_stock_push', 'label': 'Low-stock phone alerts', 'about': 'Notifications on the manager’s phone.'},
    {'key': 'staff_performance', 'label': 'Staff & customer performance', 'about': 'How each employee performs.'},
    {'key': 'product_insights', 'label': 'Product insights', 'about': 'Fast and slow movers, time to sell out.'},
    {'key': 'expiry_tracking', 'label': 'Expiry tracking', 'about': 'Expiry dates on stock.'},
    {'key': 'receipt_archive', 'label': 'Receipt archive', 'about': 'Copies of receipts for auditing.'},
    {'key': 'credit_sales', 'label': 'Credit sales', 'about': 'Sell on credit; track unpaid, partly paid and paid.'},
    {'key': 'company_info', 'label': 'Company information', 'about': 'Company details at the top of receipts.'},
    {'key': 'period_reports', 'label': 'Weekly & monthly reports', 'about': 'Reports to read or download.'},
    {'key': 'staff_hours', 'label': 'Worker hours', 'about': 'Clock in and out; hours per person.'},
    {'key': 'barcode_labels', 'label': 'Barcode labels', 'about': 'Make barcodes and print labels.'},
  ];

  /// Adds the evaluated license to a shop, the way the control plane does.
  Map<String, dynamic> _withLicense(Map<String, dynamic> s) {
    final sub = (s['subscription'] as Map).cast<String, dynamic>();
    final pro = sub['plan'] == 'pro';
    final overrides = (sub['overrides'] as Map).cast<String, bool>();
    final paidRaw = sub['paid_until'] as String?;
    var billing = 'active';
    int? left;
    String? locksOn;
    if (sub['suspended'] == true) {
      billing = 'suspended';
    } else if (paidRaw != null) {
      final paid = DateTime.parse(paidRaw);
      final today = DateTime(_now.year, _now.month, _now.day);
      final lock = paid.add(Duration(days: (sub['grace_days'] as int) + 1));
      locksOn = _day(lock);
      if (!today.isAfter(paid)) {
        left = paid.difference(today).inDays;
      } else if (today.isBefore(lock)) {
        billing = 'grace';
        left = lock.difference(today).inDays;
      } else {
        billing = 'locked';
        left = 0;
      }
    }
    return {
      ...s,
      'license': {
        'plan': sub['plan'],
        'features': {for (final f in _catalog) f['key']!: overrides[f['key']] ?? pro},
        'max_capture_devices': sub['max_devices'] ?? (pro ? 4 : 1),
        'billing': billing,
        'days_left': left,
        'locks_on': locksOn,
      },
    };
  }

  void _seed() {
    final shops = [
      ('Mama Mboga Groceries', 'Jane · 0712 345 678', 'up', 6, 2, 0.9991),
      ('Kilimani Minimart', 'Peter · 0722 111 222', 'down', 0, 0, 0.962),
      ('Westlands Wines & Spirits', 'Aisha · 0733 444 555', 'up', 3, 1, 1.0),
      ('Nyali Pharmacy', 'Dr. Otieno · 0701 999 000', 'up', 2, 1, 0.9978),
      ('Thika Road Hardware', 'Sam · 0745 123 987', 'up', 4, 0, 0.9894),
      ('Karen Butchery', 'Lucy · 0711 222 333', 'pending', 0, 0, null),
    ];
    for (final (i, (name, contact, status, pos, inv, uptime)) in shops.indexed) {
      final id = 'demo-shop-${i + 1}';
      // Peter owns two of the shops.
      final business = i == 1 || i == 4 ? {'id': 'demo-business-0', 'name': 'Kamau Traders'} : null;
      final seen = status == 'pending' ? null : _now.subtract(Duration(seconds: status == 'down' ? 1260 : 25));
      final plan = i.isEven ? 'pro' : 'basic';
      final paid = switch (i) {
        3 => _now.subtract(const Duration(days: 3)), // overdue, in grace
        _ => _now.add(Duration(days: 5 + i * 4)),
      };
      _shops.add({
        'id': id,
        'name': name,
        'contact': contact,
        'business': business,
        'subscription': {
          'plan': plan,
          'overrides': <String, bool>{},
          'max_devices': null,
          'paid_until': i == 5 ? null : _day(paid),
          'grace_days': 7,
          'suspended': false,
          'note': '',
        },
        'devices_in_use': plan == 'pro' ? 3 : 1,
        'status': status,
        'status_since': _iso(status == 'down' ? seen! : _now.subtract(Duration(days: 3 + i))),
        'first_seen_at': status == 'pending' ? null : _iso(_now.subtract(const Duration(days: 60))),
        'last_seen_at': seen == null ? null : _iso(seen),
        'version': status == 'pending' ? '' : (i == 4 ? '1.0.0' : '1.1.0'),
        'started_at': seen == null ? null : _iso(_now.subtract(Duration(hours: 5 + i * 7))),
        'db_ok': status == 'pending' ? null : true,
        'db_latency_ms': status == 'pending' ? null : 0.8 + i * 0.4,
        'usage': {
          'active_pos': pos,
          'active_inventory': inv,
          'today_pos': pos + 1,
          'today_inventory': inv + 1,
          'pings_today': (pos + inv) * 40,
          'users_pos': pos + 2,
          'users_inventory': inv + 2,
          'sales_today': status == 'up' ? 40 + i * 23 : (status == 'down' ? 12 : 0),
        },
        'created_at': _iso(_now.subtract(Duration(days: 90 - i * 10))),
        'uptime_24h': uptime == null ? null : (status == 'down' ? 0.985 : min(1.0, uptime + 0.0008)),
        'uptime_30d': uptime,
        'errors_24h': 0,
        'open_incident': null,
        'activated_at': status == 'pending' ? null : _iso(_now.subtract(const Duration(days: 60))),
        'activated_from': status == 'pending' ? '' : '41.90.${10 + i}.${20 + i}',
        // The new butchery has been sent its code; the wines shop looks shared.
        'signup_code': status == 'pending'
            ? {
                'hint': 'Q9XP',
                'created_at': _iso(_now.subtract(const Duration(hours: 3))),
                'expires_at': _iso(_now.add(const Duration(days: 7)).subtract(const Duration(hours: 3))),
                'used_at': null,
              }
            : null,
        'clone_suspected_at': i == 2 ? _iso(_now.subtract(const Duration(hours: 2))) : null,
      });
    }
    // Outages: the minimart is down right now; a few short ones in the past.
    _incident('demo-shop-2', 'no_heartbeat', _now.subtract(const Duration(minutes: 21)), null);
    _incident(
      'demo-shop-2',
      'no_heartbeat',
      _now.subtract(const Duration(days: 4, hours: 3)),
      const Duration(hours: 2, minutes: 10),
    );
    _incident(
      'demo-shop-5',
      'database_down',
      _now.subtract(const Duration(days: 2, hours: 6)),
      const Duration(minutes: 47),
    );
    _incident('demo-shop-1', 'no_heartbeat', _now.subtract(const Duration(days: 9)), const Duration(minutes: 38));
    _incident('demo-shop-4', 'no_heartbeat', _now.subtract(const Duration(days: 12)), const Duration(minutes: 95));

    _error('demo-shop-2', 'pos', 'network_error', 'Cannot reach the server · POST /sales', 41, 'android');
    _error('demo-shop-1', 'pos', 'network_error', 'Server too slow to answer · GET /sync/catalog', 17, 'android');
    _error(
      'demo-shop-5',
      'inventory',
      'exception',
      "RangeError: Invalid value: Not in inclusive range 0..3: 4 · at package:inventory_app/features/stock/stock_page.dart:212:18",
      6,
      'windows',
    );
    _error('demo-shop-3', 'pos', 'network_error', 'Connection timed out · GET /products/by-barcode/:id', 9, 'web');
    _error('demo-shop-4', 'inventory', 'network_error', 'Server error 503 · POST /inventory/movements', 3, 'android');
    _error(
      'demo-shop-1',
      'pos',
      'exception',
      "StateError: Bad state: No element · at package:pos_app/features/till/till_page.dart:88:12",
      2,
      'android',
    );
  }

  void _incident(String shop, String reason, DateTime start, Duration? length) {
    final s = _shops.firstWhere((x) => x['id'] == shop);
    final end = length == null ? null : start.add(length);
    final x = {
      'id': ++_incidentId,
      'installation_id': shop,
      'installation_name': s['name'],
      'reason': reason,
      'started_at': _iso(start),
      'ended_at': end == null ? null : _iso(end),
      'duration_seconds': ((end ?? _now).difference(start)).inSeconds.toDouble(),
    };
    _incidents.add(x);
    if (end == null) s['open_incident'] = x;
  }

  void _error(String shop, String app, String kind, String message, int count, String platform) {
    final s = _shops.firstWhere((x) => x['id'] == shop);
    s['errors_24h'] = (s['errors_24h'] as int) + count;
    _errors.add({
      'shop': shop,
      'app': app,
      'kind': kind,
      'message': message,
      'count': count,
      'installations': 1,
      'installation_name': s['name'],
      'platforms': [platform],
      'versions': ['1.1.0'],
      'first_at': _iso(_now.subtract(Duration(hours: 6 + count))),
      'last_at': _iso(_now.subtract(Duration(minutes: count * 3))),
    });
  }

  List<Map<String, dynamic>> _daily(String? shop, int days) {
    final today = DateTime(_now.year, _now.month, _now.day);
    final shops = shop == null ? _shops.where((s) => s['status'] != 'pending') : _shops.where((s) => s['id'] == shop);
    return [
      for (var d = days - 1; d >= 0; d--)
        () {
          final day = today.subtract(Duration(days: d));
          var peakPos = 0, peakInv = 0, usersPos = 0, usersInv = 0, sales = 0, pings = 0;
          double? uptime;
          for (final s in shops) {
            if (s['status'] == 'pending') continue;
            final busy = day.weekday >= DateTime.friday ? 1.3 : 1.0;
            final u = s['usage'] as Map<String, dynamic>;
            final base = max(1, (u['users_pos'] as int) - 1);
            peakPos += (base * busy).round() + _rng.nextInt(2);
            peakInv += _rng.nextInt(2) + 1;
            usersPos += base + 1;
            usersInv += 1 + _rng.nextInt(2);
            sales += ((30 + _rng.nextInt(60)) * busy).round();
            pings += 150 + _rng.nextInt(120);
            final down = _incidents
                .where((x) => x['installation_id'] == s['id'])
                .map((x) => DateTime.parse(x['started_at'] as String).toLocal())
                .any((t) => t.year == day.year && t.month == day.month && t.day == day.day);
            final dayUp = down ? 0.9 + _rng.nextDouble() * 0.08 : 1.0;
            uptime = uptime == null ? dayUp : (uptime + dayUp) / 2;
          }
          return {
            'date': '${day.year}-${'${day.month}'.padLeft(2, '0')}-${'${day.day}'.padLeft(2, '0')}',
            'peak_pos': peakPos,
            'peak_inventory': peakInv,
            'users_pos': usersPos,
            'users_inventory': usersInv,
            'pings': pings,
            'sales': sales,
            'uptime': uptime,
          };
        }(),
    ];
  }

  Map<String, dynamic> _overview() {
    int count(String status) => _shops.where((s) => s['status'] == status).length;
    int sum(String k) => _shops.fold(0, (a, s) => a + ((s['usage'] as Map)[k] as int));
    final reported = _shops.where((s) => s['uptime_30d'] != null).map((s) => s['uptime_30d'] as double).toList();
    return {
      'installations': {'total': _shops.length, 'up': count('up'), 'down': count('down'), 'pending': count('pending')},
      'users': {
        'active_pos': sum('active_pos'),
        'active_inventory': sum('active_inventory'),
        'today_pos': sum('today_pos'),
        'today_inventory': sum('today_inventory'),
        'accounts_pos': sum('users_pos'),
        'accounts_inventory': sum('users_inventory'),
        'sales_today': sum('sales_today'),
      },
      'billing': {
        'pro': _shops.where((s) => (s['subscription'] as Map)['plan'] == 'pro').length,
        'basic': _shops.where((s) => (s['subscription'] as Map)['plan'] != 'pro').length,
        'grace': _shops.map(_withLicense).where((s) => (s['license'] as Map)['billing'] == 'grace').length,
        'locked': _shops
            .map(_withLicense)
            .where((s) => ['locked', 'suspended'].contains((s['license'] as Map)['billing']))
            .length,
      },
      'errors_24h': {
        'network': _errors.where((e) => e['kind'] == 'network_error').fold<int>(0, (a, e) => a + (e['count'] as int)),
        'exception': _errors.where((e) => e['kind'] == 'exception').fold<int>(0, (a, e) => a + (e['count'] as int)),
      },
      'uptime_30d': reported.isEmpty ? null : reported.reduce((a, b) => a + b) / reported.length,
      'daily': _daily(null, 14),
      'open_incidents': _incidents.where((x) => x['ended_at'] == null).toList(),
      'recent_incidents':
          (_incidents.toList()..sort((a, b) => (b['started_at'] as String).compareTo(a['started_at'] as String)))
              .take(8)
              .toList(),
      'top_errors': (_errors.toList()..sort((a, b) => (b['count'] as int) - (a['count'] as int))).take(5).toList(),
    };
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await Future<void>.delayed(const Duration(milliseconds: 1));
    final path = options.uri.path.replaceFirst(RegExp(r'^.*/control/v1'), '');
    final seg = path.split('/').where((s) => s.isNotEmpty).toList();
    final body = options.data is Map ? (options.data as Map).cast<String, dynamic>() : const <String, dynamic>{};
    final q = options.uri.queryParameters;

    if (options.method == 'POST' && path == '/auth/login') {
      final email = (body['email'] as String? ?? '').trim();
      if (email.isEmpty || (body['password'] as String? ?? '').isEmpty) return _err(401, 'wrong email or password');
      return _json(200, {
        'access_token': 'demo-token',
        'expires_at': _iso(DateTime.now().add(const Duration(hours: 12))),
        'developer': {'email': email, 'name': 'Developer'},
      });
    }
    if (options.headers['Authorization'] != 'Bearer demo-token') return _err(401, 'sign in to the developer console');

    switch ((options.method, seg)) {
      case ('GET', ['overview']):
        return _json(200, _overview());
      case ('GET', ['installations']):
        return _json(200, {'items': _sortedShops().map(_withLicense).toList()});
      case ('POST', ['installations']):
        final name = (body['name'] as String? ?? '').trim();
        if (name.isEmpty) return _err(400, 'name is required (up to 120 characters)');
        final shop = {
          'id': 'demo-shop-${_shops.length + 1}',
          'name': name,
          'contact': body['contact'] ?? '',
          'status': 'pending',
          'status_since': _iso(DateTime.now()),
          'subscription': {
            'plan': 'basic',
            'overrides': <String, bool>{},
            'max_devices': null,
            'paid_until': null,
            'grace_days': 7,
            'suspended': false,
            'note': '',
          },
          'devices_in_use': 0,
          'version': '',
          'usage': {
            for (final k in [
              'active_pos',
              'active_inventory',
              'today_pos',
              'today_inventory',
              'pings_today',
              'users_pos',
              'users_inventory',
              'sales_today',
            ])
              k: 0,
          },
          'created_at': _iso(DateTime.now()),
          'errors_24h': 0,
        };
        _setBusiness(shop, body['business'] as String?);
        final code = _newCode(shop);
        _shops.add(shop);
        return _json(201, {'installation': _withLicense(shop), ...code});
      case ('POST', ['installations', final id, 'signup-code']):
        final s = _shops.where((s) => s['id'] == id).firstOrNull;
        if (s == null) return _err(404, 'installation not found');
        return _json(200, _newCode(s));
      case ('POST', ['installations', final id, 'owner-reset']):
        final s = _shops.where((s) => s['id'] == id).firstOrNull;
        if (s == null) return _err(404, 'installation not found');
        final code = _newCode({})['signup_code'] as String;
        ownerResets.add(id);
        return _json(200, {
          'reset_code': code,
          'expires_at': _iso(DateTime.now().add(const Duration(hours: 24))),
          'hint': code.substring(code.length - 4),
        });
      case ('POST', ['installations', final id, 'dismiss-copy-warning']):
        final s = _shops.where((s) => s['id'] == id).firstOrNull;
        if (s == null) return _err(404, 'installation not found');
        s['clone_suspected_at'] = null;
        return ResponseBody.fromString('', 204);
      case ('GET', ['installations', final id]):
        final s = _shops.where((s) => s['id'] == id).firstOrNull;
        if (s == null) return _err(404, 'installation not found');
        return _json(200, {
          'installation': _withLicense(s),
          'payments': _payments[id] ?? const [],
          'uptime': {
            '24h': s['uptime_24h'],
            '7d': s['uptime_30d'] == null ? null : min(1.0, (s['uptime_30d'] as double) + 0.002),
            '30d': s['uptime_30d'],
            '90d': s['uptime_30d'] == null ? null : (s['uptime_30d'] as double) - 0.001,
            'downtime_30d_seconds': _incidents
                .where((x) => x['installation_id'] == id)
                .fold<double>(0, (a, x) => a + (x['duration_seconds'] as double)),
          },
          'daily': s['status'] == 'pending'
              ? _daily(id, 30).map((d) => {...d, 'uptime': null}).toList()
              : _daily(id, 30),
          'incidents': _incidents.where((x) => x['installation_id'] == id).toList().reversed.toList(),
          'errors': _errors.where((e) => e['shop'] == id).toList(),
        });
      case ('PATCH', ['installations', final id]):
        final s = _shops.where((s) => s['id'] == id).firstOrNull;
        if (s == null) return _err(404, 'installation not found');
        s
          ..['name'] = body['name']
          ..['contact'] = body['contact'];
        _setBusiness(s, body['business'] as String?);
        return _json(200, s);
      case ('PATCH', ['businesses', final id]):
        final name = (body['name'] as String? ?? '').trim();
        if (name.isEmpty) return _err(400, 'name is required');
        for (final s in _shops) {
          final b = s['business'] as Map<String, dynamic>?;
          if (b != null && b['id'] == id) s['business'] = {...b, 'name': name};
        }
        return _json(200, {'id': id, 'name': name});
      case ('DELETE', ['installations', final id]):
        _shops.removeWhere((s) => s['id'] == id);
        return ResponseBody.fromString('', 204);
      case ('PUT', ['installations', final id, 'subscription']):
        final s = _shops.where((s) => s['id'] == id).firstOrNull;
        if (s == null) return _err(404, 'installation not found');
        if (body['plan'] != 'basic' && body['plan'] != 'pro') return _err(400, 'plan must be "basic" or "pro"');
        s['subscription'] = {...body, 'overrides': body['overrides'] ?? <String, bool>{}};
        return _json(200, _withLicense(s));
      case ('POST', ['installations', final id, 'payments']):
        final s = _shops.where((s) => s['id'] == id).firstOrNull;
        if (s == null) return _err(404, 'installation not found');
        final sub = (s['subscription'] as Map).cast<String, dynamic>();
        final months = body['months'] as int;
        final yesterday = DateTime(_now.year, _now.month, _now.day - 1);
        final current = sub['paid_until'] == null ? null : DateTime.parse(sub['paid_until'] as String);
        final from = current != null && current.isAfter(yesterday) ? current : yesterday;
        final until = _day(DateTime(from.year, from.month + months, from.day));
        sub
          ..['paid_until'] = until
          ..['suspended'] = false;
        (_payments[id] ??= []).insert(0, {
          'months': months,
          'paid_until': until,
          'note': body['note'] ?? '',
          'created_at': _iso(DateTime.now()),
        });
        return _json(200, {'paid_until': until, 'installation': _withLicense(s)});
      case ('GET', ['plans']):
        return _json(200, {
          'catalog': _catalog,
          'plans': {
            'basic': {
              'features': {for (final f in _catalog) f['key']!: false},
              'max_devices': 1,
            },
            'pro': {
              'features': {for (final f in _catalog) f['key']!: true},
              'max_devices': 4,
            },
          },
          'public_key': 'ZGVtby1wdWJsaWMta2V5LWZvci10aGUtY29uc29sZQ==',
          'support': 'Call or WhatsApp 0712 345 678',
        });
      case ('POST', ['installations', _, 'token']):
        return _json(200, {'token': 'dkf_demo${++_tokens}_${'y' * 36}'});
      case ('GET', ['errors']):
        final days = int.tryParse(q['days'] ?? '') ?? 7;
        final since = _now.subtract(Duration(days: days));
        return _json(200, {
          'items': _errors
              .where((e) => q['kind'] == null || e['kind'] == q['kind'])
              .where((e) => q['app'] == null || e['app'] == q['app'])
              .where((e) => DateTime.parse(e['last_at'] as String).isAfter(since))
              .toList(),
        });
      case ('GET', ['alerts']):
        return _json(200, {'configured': true, 'channel': 'ntfy · https://ntfy.sh/duka••••••'});
      case ('POST', ['alerts', 'test']):
        testAlerts++;
        return _json(200, {'sent': true});
    }
    return _err(404, 'not found');
  }

  List<Map<String, dynamic>> _sortedShops() {
    int rank(Map s) => switch (s['status']) {
      'down' => 0,
      'pending' => 2,
      _ => 1,
    };
    return _shops.toList()..sort((a, b) {
      final r = rank(a) - rank(b);
      return r != 0 ? r : (a['name'] as String).toLowerCase().compareTo((b['name'] as String).toLowerCase());
    });
  }

  ResponseBody _json(int status, Object body) => ResponseBody.fromString(
    jsonEncode(body),
    status,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );

  ResponseBody _err(int status, String message) => _json(status, {
    'error': {'code': status == 401 ? 'unauthorized' : 'bad_request', 'message': message},
  });

  @override
  void close({bool force = false}) {}
}
