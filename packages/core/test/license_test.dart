import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// A signed-in license API for one device of a demo shop.
Future<LicenseApi> signedInOn(DemoBackend demo, String email, String device) async {
  final sessions = SessionStore(InMemoryTokenStorage());
  final client = ApiClient(
    baseUrl: 'http://demo',
    sessions: sessions,
    dio: Dio()..httpClientAdapter = demo,
    plainDio: Dio()..httpClientAdapter = demo,
    deviceId: () => device,
  );
  await sessions.save(await AuthApi(client.dio).login(email, 'x'));
  return LicenseApi(client.dio);
}

void main() {
  Future<(LicenseApi, DemoBackend, SessionStore)> signedIn(
    String email, {
    String? plan,
    String billing = 'active',
    String device = 'device-aaaa',
  }) async {
    final demo = DemoBackend(latency: Duration.zero, plan: plan, billing: billing);
    final sessions = SessionStore(InMemoryTokenStorage());
    final client = ApiClient(
      baseUrl: 'http://demo',
      sessions: sessions,
      dio: Dio()..httpClientAdapter = demo,
      plainDio: Dio()..httpClientAdapter = demo,
      deviceId: () => device,
    );
    await sessions.save(await AuthApi(client.dio).login(email, 'x'));
    return (LicenseApi(client.dio), demo, sessions);
  }

  test('an unmanaged shop has everything; Basic is limited', () async {
    final (open, _, _) = await signedIn('manager@shop.com');
    final unmanaged = await open.get();
    expect(unmanaged.managed, isFalse);
    expect(unmanaged.has(Feature.charts), isTrue);
    expect(unmanaged.canScan, isTrue);

    final (basicApi, _, _) = await signedIn('manager@shop.com', plan: 'basic');
    final basic = await basicApi.get();
    expect(basic.planName, 'Dukaflow Basic');
    expect(basic.has(Feature.charts), isFalse);
    expect(basic.has(Feature.lowStockPush), isFalse);
    expect(basic.maxDevices, 1);
    expect(basic.canScan, isFalse, reason: 'no device is set up yet');
    expect(basic.label(Feature.charts), 'Dashboard charts');
  });

  test('Basic allows one scanning device', () async {
    final (api, demo, _) = await signedIn('manager@shop.com', plan: 'basic', device: 'office-pc-1');
    final (devices, max) = await api.claimThisDevice('Office PC');
    expect(max, 1);
    expect(devices.single.name, 'Office PC');
    expect((await api.get()).canScan, isTrue);

    // A second device on the same shop can't take the only slot.
    final phone = await signedInOn(demo, 'manager@shop.com', 'till-phone-2');
    await expectLater(
      phone.claimThisDevice('Till phone'),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'device_limit')),
    );

    await api.release('office-pc-1');
    expect((await phone.claimThisDevice('Till phone')).$1.single.name, 'Till phone');
  });

  test('grace and lock come through with the days left', () async {
    final (graceApi, _, _) = await signedIn('owner@shop.com', plan: 'pro', billing: 'grace');
    final grace = await graceApi.get();
    expect(grace.inGrace, isTrue);
    expect(grace.locked, isFalse);
    expect(grace.daysLeft, 5);

    final (lockedApi, _, sessions) = await signedIn('owner@shop.com', plan: 'pro', billing: 'locked');
    expect((await lockedApi.get()).locked, isTrue);
    expect(sessions.current, isNotNull);
  });

  testWidgets('a locked feature is greyed and explains how to upgrade', (tester) async {
    const basic = LicenseInfo(
      plan: 'basic',
      features: {Feature.charts: false},
      labels: {Feature.charts: 'Dashboard charts'},
      billing: Billing.active,
      managed: true,
      support: 'Call or WhatsApp 0712 345 678',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [licenseInfoProvider.overrideWithValue(basic)],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(
            body: ProLock(
              feature: Feature.charts,
              child: SizedBox(width: 300, height: 200, child: Text('Chart')),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Pay more to unlock'), findsOneWidget);
    await tester.tap(find.text('Pay more to unlock'));
    await tester.pumpAndSettle();
    expect(find.text('Contact support to upgrade'), findsOneWidget);
    expect(find.text('Dashboard charts is part of Dukaflow Pro.'), findsOneWidget);
    expect(find.text('Call or WhatsApp 0712 345 678'), findsOneWidget);
  });

  testWidgets('a locked subscription covers the till; grace shows a banner', (tester) async {
    Future<void> pump(Billing billing) => tester.pumpWidget(
      ProviderScope(
        key: ValueKey(billing),
        overrides: [
          licenseInfoProvider.overrideWithValue(
            LicenseInfo(plan: 'pro', features: const {}, billing: billing, managed: true, daysLeft: 3),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(
            body: SubscriptionGate(
              what: 'The till',
              child: Center(child: Text('Till')),
            ),
          ),
        ),
      ),
    );
    await pump(Billing.grace);
    expect(find.textContaining('lock in 3 days'), findsOneWidget);
    await pump(Billing.locked);
    expect(find.text('Subscription expired'), findsOneWidget);
    expect(find.textContaining('The till is locked'), findsOneWidget);
    await pump(Billing.active);
    expect(find.textContaining('lock'), findsNothing);
  });
}
