/// What the control plane returns. Small hand-written classes: the console
/// only reads them.
library;

DateTime? _time(Object? v) => v == null ? null : DateTime.parse(v as String).toLocal();
double? _double(Object? v) => (v as num?)?.toDouble();
int _int(Object? v) => (v as num?)?.toInt() ?? 0;
Map<String, dynamic> _map(Object? v) => (v as Map?)?.cast<String, dynamic>() ?? const {};
List<Map<String, dynamic>> _list(Object? v) => ((v as List?) ?? const []).cast<Map<String, dynamic>>();

enum ShopStatus {
  up,
  down,
  pending;

  static ShopStatus parse(Object? v) => switch (v) {
    'up' => up,
    'down' => down,
    _ => pending,
  };
}

class Usage {
  const Usage({
    this.activePos = 0,
    this.activeInventory = 0,
    this.todayPos = 0,
    this.todayInventory = 0,
    this.pingsToday = 0,
    this.usersPos = 0,
    this.usersInventory = 0,
    this.salesToday = 0,
  });

  factory Usage.fromJson(Map<String, dynamic> j) => Usage(
    activePos: _int(j['active_pos']),
    activeInventory: _int(j['active_inventory']),
    todayPos: _int(j['today_pos']),
    todayInventory: _int(j['today_inventory']),
    pingsToday: _int(j['pings_today']),
    usersPos: _int(j['users_pos']),
    usersInventory: _int(j['users_inventory']),
    salesToday: _int(j['sales_today']),
  );

  /// Signed in within the last 15 minutes.
  final int activePos;
  final int activeInventory;

  /// Used the app today.
  final int todayPos;
  final int todayInventory;

  /// One ping per open app every 5 minutes: roughly minutes of use / 5.
  final int pingsToday;

  /// Accounts that can sign in.
  final int usersPos;
  final int usersInventory;
  final int salesToday;
}

class Incident {
  const Incident({
    required this.id,
    required this.installationId,
    required this.installationName,
    required this.reason,
    required this.startedAt,
    required this.duration,
    this.endedAt,
  });

  factory Incident.fromJson(Map<String, dynamic> j) => Incident(
    id: _int(j['id']),
    installationId: j['installation_id'] as String,
    installationName: j['installation_name'] as String? ?? '',
    reason: j['reason'] as String,
    startedAt: _time(j['started_at'])!,
    endedAt: _time(j['ended_at']),
    duration: Duration(milliseconds: ((_double(j['duration_seconds']) ?? 0) * 1000).round()),
  );

  final int id;
  final String installationId;
  final String installationName;

  /// `no_heartbeat` or `database_down`.
  final String reason;
  final DateTime startedAt;
  final DateTime? endedAt;
  final Duration duration;

  bool get open => endedAt == null;

  String get reasonText => reason == 'database_down' ? 'Database unreachable' : 'No heartbeat';
}

class Installation {
  const Installation({
    required this.id,
    required this.name,
    required this.status,
    required this.statusSince,
    required this.createdAt,
    this.contact = '',
    this.version = '',
    this.usage = const Usage(),
    this.firstSeenAt,
    this.lastSeenAt,
    this.startedAt,
    this.dbOk,
    this.dbLatencyMs,
    this.uptime24h,
    this.uptime30d,
    this.errors24h = 0,
    this.openIncident,
  });

  factory Installation.fromJson(Map<String, dynamic> j) => Installation(
    id: j['id'] as String,
    name: j['name'] as String,
    contact: j['contact'] as String? ?? '',
    status: ShopStatus.parse(j['status']),
    statusSince: _time(j['status_since'])!,
    firstSeenAt: _time(j['first_seen_at']),
    lastSeenAt: _time(j['last_seen_at']),
    version: j['version'] as String? ?? '',
    startedAt: _time(j['started_at']),
    dbOk: j['db_ok'] as bool?,
    dbLatencyMs: _double(j['db_latency_ms']),
    usage: Usage.fromJson(_map(j['usage'])),
    createdAt: _time(j['created_at'])!,
    uptime24h: _double(j['uptime_24h']),
    uptime30d: _double(j['uptime_30d']),
    errors24h: _int(j['errors_24h']),
    openIncident: j['open_incident'] == null ? null : Incident.fromJson(_map(j['open_incident'])),
  );

  final String id;
  final String name;
  final String contact;
  final ShopStatus status;
  final DateTime statusSince;
  final DateTime? firstSeenAt;
  final DateTime? lastSeenAt;
  final String version;
  final DateTime? startedAt;
  final bool? dbOk;
  final double? dbLatencyMs;
  final Usage usage;
  final DateTime createdAt;

  /// 0..1; null until the first heartbeat.
  final double? uptime24h;
  final double? uptime30d;
  final int errors24h;
  final Incident? openIncident;
}

class DayUsage {
  const DayUsage({
    required this.date,
    this.peakPos = 0,
    this.peakInventory = 0,
    this.usersPos = 0,
    this.usersInventory = 0,
    this.pings = 0,
    this.sales = 0,
    this.uptime,
  });

  factory DayUsage.fromJson(Map<String, dynamic> j) => DayUsage(
    date: DateTime.parse(j['date'] as String),
    peakPos: _int(j['peak_pos']),
    peakInventory: _int(j['peak_inventory']),
    usersPos: _int(j['users_pos']),
    usersInventory: _int(j['users_inventory']),
    pings: _int(j['pings']),
    sales: _int(j['sales']),
    uptime: _double(j['uptime']),
  );

  final DateTime date;
  final int peakPos;
  final int peakInventory;
  final int usersPos;
  final int usersInventory;
  final int pings;
  final int sales;

  /// Null before the shop's first heartbeat.
  final double? uptime;
}

class ErrorGroup {
  const ErrorGroup({
    required this.app,
    required this.kind,
    required this.message,
    required this.count,
    required this.installations,
    required this.firstAt,
    required this.lastAt,
    this.installationName = '',
    this.platforms = const [],
    this.versions = const [],
  });

  factory ErrorGroup.fromJson(Map<String, dynamic> j) => ErrorGroup(
    app: j['app'] as String,
    kind: j['kind'] as String,
    message: j['message'] as String,
    count: _int(j['count']),
    installations: _int(j['installations']),
    installationName: j['installation_name'] as String? ?? '',
    platforms: ((j['platforms'] as List?) ?? const []).cast<String>(),
    versions: ((j['versions'] as List?) ?? const []).cast<String>(),
    firstAt: _time(j['first_at'])!,
    lastAt: _time(j['last_at'])!,
  );

  /// `pos` or `inventory`.
  final String app;

  /// `network_error` or `exception`.
  final String kind;
  final String message;
  final int count;
  final int installations;
  final String installationName;
  final List<String> platforms;
  final List<String> versions;
  final DateTime firstAt;
  final DateTime lastAt;

  bool get isNetwork => kind == 'network_error';
  String get appName => app == 'pos' ? 'POS' : 'Inventory';
}

class Overview {
  const Overview({
    required this.total,
    required this.up,
    required this.down,
    required this.pending,
    required this.users,
    required this.accountsPos,
    required this.accountsInventory,
    required this.networkErrors24h,
    required this.crashes24h,
    required this.daily,
    required this.open,
    required this.recent,
    required this.topErrors,
    this.uptime30d,
  });

  factory Overview.fromJson(Map<String, dynamic> j) {
    final inst = _map(j['installations']);
    final users = _map(j['users']);
    final errors = _map(j['errors_24h']);
    return Overview(
      total: _int(inst['total']),
      up: _int(inst['up']),
      down: _int(inst['down']),
      pending: _int(inst['pending']),
      users: Usage(
        activePos: _int(users['active_pos']),
        activeInventory: _int(users['active_inventory']),
        todayPos: _int(users['today_pos']),
        todayInventory: _int(users['today_inventory']),
        salesToday: _int(users['sales_today']),
      ),
      accountsPos: _int(users['accounts_pos']),
      accountsInventory: _int(users['accounts_inventory']),
      networkErrors24h: _int(errors['network']),
      crashes24h: _int(errors['exception']),
      uptime30d: _double(j['uptime_30d']),
      daily: _list(j['daily']).map(DayUsage.fromJson).toList(),
      open: _list(j['open_incidents']).map(Incident.fromJson).toList(),
      recent: _list(j['recent_incidents']).map(Incident.fromJson).toList(),
      topErrors: _list(j['top_errors']).map(ErrorGroup.fromJson).toList(),
    );
  }

  final int total;
  final int up;
  final int down;
  final int pending;
  final Usage users;
  final int accountsPos;
  final int accountsInventory;
  final int networkErrors24h;
  final int crashes24h;
  final double? uptime30d;
  final List<DayUsage> daily;
  final List<Incident> open;
  final List<Incident> recent;
  final List<ErrorGroup> topErrors;
}

class Uptime {
  const Uptime({this.h24, this.d7, this.d30, this.d90, this.downtime30d = Duration.zero});

  factory Uptime.fromJson(Map<String, dynamic> j) => Uptime(
    h24: _double(j['24h']),
    d7: _double(j['7d']),
    d30: _double(j['30d']),
    d90: _double(j['90d']),
    downtime30d: Duration(seconds: (_double(j['downtime_30d_seconds']) ?? 0).round()),
  );

  final double? h24;
  final double? d7;
  final double? d30;
  final double? d90;
  final Duration downtime30d;
}

class ShopDetail {
  const ShopDetail({
    required this.shop,
    required this.uptime,
    required this.daily,
    required this.incidents,
    required this.errors,
  });

  factory ShopDetail.fromJson(Map<String, dynamic> j) => ShopDetail(
    shop: Installation.fromJson(_map(j['installation'])),
    uptime: Uptime.fromJson(_map(j['uptime'])),
    daily: _list(j['daily']).map(DayUsage.fromJson).toList(),
    incidents: _list(j['incidents']).map(Incident.fromJson).toList(),
    errors: _list(j['errors']).map(ErrorGroup.fromJson).toList(),
  );

  final Installation shop;
  final Uptime uptime;
  final List<DayUsage> daily;
  final List<Incident> incidents;
  final List<ErrorGroup> errors;
}

/// The signed-in developer.
class ConsoleSession {
  const ConsoleSession({required this.token, required this.expiresAt, required this.email, required this.name});

  factory ConsoleSession.fromJson(Map<String, dynamic> j) => ConsoleSession(
    token: j['access_token'] as String,
    expiresAt: DateTime.parse(j['expires_at'] as String),
    email: _map(j['developer'])['email'] as String? ?? '',
    name: _map(j['developer'])['name'] as String? ?? '',
  );

  final String token;
  final DateTime expiresAt;
  final String email;
  final String name;

  Map<String, dynamic> toJson() => {
    'access_token': token,
    'expires_at': expiresAt.toUtc().toIso8601String(),
    'developer': {'email': email, 'name': name},
  };

  bool get expired => DateTime.now().isAfter(expiresAt);
}
