import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

DioException _fail(DioExceptionType type, String path, {int? status, String method = 'GET'}) {
  final options = RequestOptions(path: path, method: method);
  return DioException(
    requestOptions: options,
    type: type,
    response: status == null ? null : Response<void>(requestOptions: options, statusCode: status),
  );
}

void main() {
  late List<Map<String, Object?>> sent;
  late bool online;
  late bool signedIn;
  late TelemetryReporter reporter;

  setUp(() {
    sent = [];
    online = true;
    signedIn = true;
    reporter = TelemetryReporter(
      app: ClientApp.pos,
      maxPending: 3,
      signedIn: () => signedIn,
      send: (body) async {
        if (!online) throw _fail(DioExceptionType.connectionError, '/telemetry');
        sent.add(body);
      },
    );
  });

  List<Map<String, Object?>> events(Map<String, Object?> body) => (body['events']! as List).cast();

  test('repeats are counted and reports wait until the device is back online', () async {
    online = false;
    for (var i = 0; i < 3; i++) {
      reporter.recordNetwork(_fail(DioExceptionType.connectionTimeout, '/products/42'));
    }
    reporter.recordNetwork(_fail(DioExceptionType.badResponse, '/sales', status: 503, method: 'POST'));
    await reporter.flush();
    expect(sent, isEmpty);
    expect(reporter.pendingCount, 2);

    online = true;
    await reporter.flush();
    expect(sent.single['app'], 'pos');
    expect(sent.single['ping'], isTrue);
    final byMessage = {for (final e in events(sent.single)) e['message']: e['count']};
    expect(byMessage, {'Connection timed out · GET /products/:id': 3, 'Server error 503 · POST /sales': 1});
    expect(reporter.pendingCount, 0);

    // Nothing new and no ping due: nothing is sent.
    await reporter.flush();
    expect(sent, hasLength(1));
  });

  test('client errors, cancels and its own requests are not reported', () {
    reporter
      ..recordNetwork(_fail(DioExceptionType.badResponse, '/products', status: 404))
      ..recordNetwork(_fail(DioExceptionType.cancel, '/products'));
    final own = _fail(DioExceptionType.connectionError, '/telemetry');
    own.requestOptions.extra[TelemetryReporter.ownRequest] = true;
    reporter.recordNetwork(own);
    expect(reporter.pendingCount, 0);
  });

  test('nothing is sent while signed out', () async {
    signedIn = false;
    reporter.recordException(StateError('boom'), StackTrace.current);
    await reporter.flush();
    expect(sent, isEmpty);
    signedIn = true;
    await reporter.flush();
    expect(events(sent.single).single['message'], startsWith('StateError: Bad state: boom'));
  });

  test('a full buffer drops the oldest reports and says so', () async {
    for (var i = 0; i < 5; i++) {
      reporter.recordException(Exception('problem $i'), null);
    }
    expect(reporter.pendingCount, 3);
    await reporter.flush();
    final messages = events(sent.single).map((e) => e['message']).toList();
    expect(messages.first, contains('problem 2'));
    expect(messages.last, 'Telemetry buffer full: 2 older reports dropped while offline');
  });

  test('paths group by route and messages stay short', () {
    expect(
      TelemetryReporter.normalizePath(
        'http://shop:8080/api/v1/products/7c9e6679-7425-40de-944b-e07fc1f90ae7/barcodes/6161100110012?x=1',
      ),
      '/products/:id/barcodes/:id',
    );
    expect(TelemetryReporter.describeException(Exception('x' * 1000), null).length, lessThanOrEqualTo(481));
  });

  test('slow and missing networks give different messages', () {
    final slow = ApiException.fromDio(_fail(DioExceptionType.receiveTimeout, '/sales'));
    final offline = ApiException.fromDio(_fail(DioExceptionType.connectionError, '/sales'));
    expect(slow.isTimeout, isTrue);
    expect(slow.isNetworkError, isTrue);
    expect(slow.message, contains('too slow'));
    expect(offline.isTimeout, isFalse);
    expect(offline.message, contains('Cannot reach the server'));
    final server = ApiException.fromDio(_fail(DioExceptionType.badResponse, '/sales', status: 502));
    expect(server.message, contains('server had a problem (502)'));
  });

  test('the demo server accepts reports through the real API client', () async {
    final demo = DemoBackend(latency: Duration.zero);
    final sessions = SessionStore(InMemoryTokenStorage());
    final client = ApiClient(
      baseUrl: 'http://demo',
      sessions: sessions,
      dio: Dio()..httpClientAdapter = demo,
      plainDio: Dio()..httpClientAdapter = demo,
    );
    await sessions.save(await AuthApi(client.dio).login('cashier@shop.com', 'x'));
    final real = TelemetryReporter(
      app: ClientApp.inventory,
      signedIn: () => sessions.current != null,
      send: (body) => client.dio.post<void>('/telemetry', data: body),
    );
    client.dio.interceptors.add(real.interceptor);
    real.recordException(ArgumentError('bad qty'), null);
    await real.flush();
    expect(demo.telemetryReports.single['app'], 'inventory');
    expect(real.pendingCount, 0);
  });
}
