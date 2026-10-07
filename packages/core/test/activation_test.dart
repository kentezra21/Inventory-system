import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sign-up codes are tidied as they are typed', () {
    expect(formatSignupCode('k7qm'), 'K7QM');
    expect(formatSignupCode('k7qm4'), 'K7QM-4');
    expect(formatSignupCode('k7qm 4xpt-9hdw'), 'K7QM-4XPT-9HDW');
    expect(formatSignupCode('K7QM-4XPT-9HDW-EXTRA'), 'K7QM-4XPT-9HDW');
  });

  test('activation states lock the apps', () {
    expect(Billing.parse('not_activated'), Billing.notActivated);
    expect(Billing.parse('offline'), Billing.offline);
    LicenseInfo info(Billing b) => LicenseInfo(plan: 'pro', features: const {}, billing: b, managed: true);
    expect(info(Billing.notActivated).locked, isTrue);
    expect(info(Billing.offline).locked, isTrue);
    expect(info(Billing.grace).locked, isFalse);
  });

  test('the owner activates a demo shop with a sign-up code', () async {
    final demo = DemoBackend(latency: Duration.zero, plan: 'pro', billing: 'not_activated');
    final sessions = SessionStore(InMemoryTokenStorage());
    final client = ApiClient(
      baseUrl: 'http://demo',
      sessions: sessions,
      dio: Dio()..httpClientAdapter = demo,
      plainDio: Dio()..httpClientAdapter = demo,
    );
    final api = LicenseApi(client.dio);

    await sessions.save(await AuthApi(client.dio).login('cashier@shop.com', 'x'));
    expect((await api.get()).billing, Billing.notActivated);
    await expectLater(api.activate('K7QM-4XPT-9HDW'), throwsA(isA<ApiException>()), reason: 'cashiers cannot activate');

    await sessions.save(await AuthApi(client.dio).login('owner@shop.com', 'x'));
    expect((await api.activation()).state, 'needs_activation');
    await expectLater(api.activate('AAAA-AAAA-AAAA'), throwsA(isA<ApiException>()));
    final st = await api.activate('k7qm-4xpt-9hdw');
    expect(st.activated, isTrue);
    expect((await api.get()).locked, isFalse);
  });
}
