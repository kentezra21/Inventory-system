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
    this.business,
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
    this.subscription = const Subscription(),
    this.license = const LicenseState(),
    this.devicesInUse = 0,
    this.activatedAt,
    this.activatedFrom = '',
    this.remoteUrl = '',
    this.signupCode,
    this.cloneSuspectedAt,
  });

  factory Installation.fromJson(Map<String, dynamic> j) => Installation(
    id: j['id'] as String,
    name: j['name'] as String,
    contact: j['contact'] as String? ?? '',
    business: j['business'] == null ? null : ShopBusiness.fromJson(_map(j['business'])),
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
    subscription: Subscription.fromJson(_map(j['subscription'])),
    license: LicenseState.fromJson(_map(j['license'])),
    devicesInUse: _int(j['devices_in_use']),
    activatedAt: _time(j['activated_at']),
    activatedFrom: j['activated_from'] as String? ?? '',
    remoteUrl: j['remote_url'] as String? ?? '',
    signupCode: j['signup_code'] == null ? null : SignupCodeInfo.fromJson(_map(j['signup_code'])),
    cloneSuspectedAt: _time(j['clone_suspected_at']),
  );

  final String id;
  final String name;
  final String contact;

  /// The owner's business, shared by all their shops; null for a shop on its own.
  final ShopBusiness? business;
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
  final Subscription subscription;

  /// The plan as it applies now: effective features, billing state.
  final LicenseState license;

  /// Scanning devices the shop has set up, as it last reported.
  final int devicesInUse;

  /// When the shop's server used its sign-up code; null until then.
  final DateTime? activatedAt;

  /// The address it activated from.
  final String activatedFrom;

  /// Where the shop's apps open away from its Wi-Fi, e.g.
  /// https://mama-duka.nkflow.tech; empty until it has one.
  final String remoteUrl;

  /// The latest sign-up code (never the code itself).
  final SignupCodeInfo? signupCode;

  /// Set when two servers seem to be using this shop's licence.
  final DateTime? cloneSuspectedAt;

  bool get activated => activatedAt != null;
}

/// An owner with several shops: the business their shops share. Each shop
/// keeps its own server, plan and billing.
class ShopBusiness {
  const ShopBusiness({required this.id, required this.name});

  factory ShopBusiness.fromJson(Map<String, dynamic> j) =>
      ShopBusiness(id: j['id'] as String, name: j['name'] as String? ?? '');

  final String id;
  final String name;
}

/// What the console knows about a sign-up code after showing it once.
class SignupCodeInfo {
  const SignupCodeInfo({required this.hint, required this.createdAt, required this.expiresAt, this.usedAt});

  factory SignupCodeInfo.fromJson(Map<String, dynamic> j) => SignupCodeInfo(
    hint: j['hint'] as String? ?? '',
    createdAt: _time(j['created_at'])!,
    expiresAt: _time(j['expires_at'])!,
    usedAt: _time(j['used_at']),
  );

  /// The last four characters.
  final String hint;
  final DateTime createdAt;
  final DateTime expiresAt;
  final DateTime? usedAt;

  bool expiredAt(DateTime now) => usedAt == null && !now.isBefore(expiresAt);
}

/// A sign-up code as created: shown once.
class NewSignupCode {
  const NewSignupCode({required this.code, required this.expiresAt});

  factory NewSignupCode.fromJson(Map<String, dynamic> j) =>
      NewSignupCode(code: j['signup_code'] as String, expiresAt: _time(j['expires_at'])!);

  final String code;
  final DateTime expiresAt;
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

  /// `network_error`, `exception` or `user_report` (typed by a person).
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
  bool get isReport => kind == 'user_report';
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
    this.pro = 0,
    this.basic = 0,
    this.inGrace = 0,
    this.locked = 0,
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
      pro: _int(_map(j['billing'])['pro']),
      basic: _int(_map(j['billing'])['basic']),
      inGrace: _int(_map(j['billing'])['grace']),
      locked: _int(_map(j['billing'])['locked']),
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

  /// Shops per plan, and how many are overdue or locked.
  final int pro;
  final int basic;
  final int inGrace;
  final int locked;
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
    this.payments = const [],
  });

  factory ShopDetail.fromJson(Map<String, dynamic> j) => ShopDetail(
    shop: Installation.fromJson(_map(j['installation'])),
    uptime: Uptime.fromJson(_map(j['uptime'])),
    daily: _list(j['daily']).map(DayUsage.fromJson).toList(),
    incidents: _list(j['incidents']).map(Incident.fromJson).toList(),
    errors: _list(j['errors']).map(ErrorGroup.fromJson).toList(),
    payments: _list(j['payments']).map(Payment.fromJson).toList(),
  );

  final Installation shop;
  final Uptime uptime;
  final List<DayUsage> daily;
  final List<Incident> incidents;
  final List<ErrorGroup> errors;
  final List<Payment> payments;
}

/// A shop's plan and billing as the developer set them.
class Subscription {
  const Subscription({
    this.plan = 'basic',
    this.overrides = const {},
    this.maxDevices,
    this.paidUntil,
    this.graceDays = 7,
    this.suspended = false,
    this.note = '',
  });

  factory Subscription.fromJson(Map<String, dynamic> j) => Subscription(
    plan: j['plan'] as String? ?? 'basic',
    overrides: _map(j['overrides']).map((k, v) => MapEntry(k, v == true)),
    maxDevices: (j['max_devices'] as num?)?.toInt(),
    paidUntil: j['paid_until'] == null ? null : DateTime.parse(j['paid_until'] as String),
    graceDays: _int(j['grace_days'] ?? 7),
    suspended: j['suspended'] as bool? ?? false,
    note: j['note'] as String? ?? '',
  );

  /// `basic` or `pro`.
  final String plan;

  /// Features switched away from the plan's default.
  final Map<String, bool> overrides;

  /// Scanning-device limit; null follows the plan.
  final int? maxDevices;

  /// Last paid day; null means billing isn't enforced.
  final DateTime? paidUntil;
  final int graceDays;
  final bool suspended;
  final String note;

  static String _day(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

  Map<String, dynamic> toJson() => {
    'plan': plan,
    'overrides': overrides,
    'max_devices': maxDevices,
    'paid_until': paidUntil == null ? null : _day(paidUntil!),
    'grace_days': graceDays,
    'suspended': suspended,
    'note': note,
  };

  Subscription copyWith({
    String? plan,
    Map<String, bool>? overrides,
    int? Function()? maxDevices,
    DateTime? Function()? paidUntil,
    int? graceDays,
    bool? suspended,
  }) => Subscription(
    plan: plan ?? this.plan,
    overrides: overrides ?? this.overrides,
    maxDevices: maxDevices == null ? this.maxDevices : maxDevices(),
    paidUntil: paidUntil == null ? this.paidUntil : paidUntil(),
    graceDays: graceDays ?? this.graceDays,
    suspended: suspended ?? this.suspended,
    note: note,
  );
}

/// The effective entitlement, evaluated now.
class LicenseState {
  const LicenseState({
    this.plan = 'basic',
    this.features = const {},
    this.maxDevices = 1,
    this.billing = 'active',
    this.daysLeft,
    this.locksOn,
  });

  factory LicenseState.fromJson(Map<String, dynamic> j) => LicenseState(
    plan: j['plan'] as String? ?? 'basic',
    features: _map(j['features']).map((k, v) => MapEntry(k, v == true)),
    maxDevices: _int(j['max_capture_devices']),
    billing: j['billing'] as String? ?? 'active',
    daysLeft: (j['days_left'] as num?)?.toInt(),
    locksOn: j['locks_on'] == null ? null : DateTime.parse(j['locks_on'] as String),
  );

  final String plan;
  final Map<String, bool> features;
  final int maxDevices;

  /// `active`, `grace`, `locked` or `suspended`.
  final String billing;
  final int? daysLeft;
  final DateTime? locksOn;

  bool get locked => billing == 'locked' || billing == 'suspended';
}

class Payment {
  const Payment({required this.months, required this.paidUntil, required this.note, required this.createdAt});

  factory Payment.fromJson(Map<String, dynamic> j) => Payment(
    months: _int(j['months']),
    paidUntil: DateTime.parse(j['paid_until'] as String),
    note: j['note'] as String? ?? '',
    createdAt: _time(j['created_at'])!,
  );

  final int months;
  final DateTime paidUntil;
  final String note;
  final DateTime createdAt;
}

/// The features a plan can switch, and each plan's defaults.
class PlanCatalog {
  const PlanCatalog({
    required this.features,
    required this.defaults,
    required this.maxDevices,
    this.publicKey = '',
    this.support = '',
  });

  factory PlanCatalog.fromJson(Map<String, dynamic> j) {
    final plans = _map(j['plans']);
    return PlanCatalog(
      features: [
        for (final f in _list(j['catalog']))
          (key: f['key'] as String, label: f['label'] as String, about: f['about'] as String? ?? ''),
      ],
      defaults: {
        for (final MapEntry(:key, :value) in plans.entries)
          key: _map(_map(value)['features']).map((k, v) => MapEntry(k, v == true)),
      },
      maxDevices: {for (final MapEntry(:key, :value) in plans.entries) key: _int(_map(value)['max_devices'])},
      publicKey: j['public_key'] as String? ?? '',
      support: j['support'] as String? ?? '',
    );
  }

  final List<({String key, String label, String about})> features;

  /// plan → feature → on.
  final Map<String, Map<String, bool>> defaults;
  final Map<String, int> maxDevices;

  /// What each shop server needs as CONTROL_PUBLIC_KEY.
  final String publicKey;
  final String support;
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
