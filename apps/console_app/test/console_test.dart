import 'package:console_app/api/console_api.dart';
import 'package:console_app/api/demo_control.dart';
import 'package:console_app/main.dart';
import 'package:console_app/router.dart';
import 'package:core/core.dart' show InMemoryTokenStorage;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Drives the console against the in-memory demo control plane.
void main() {
  late DemoControl demo;

  Future<ProviderContainer> pumpConsole(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    // "Reduce motion": the pulsing dots would otherwise never settle.
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    demo = DemoControl();
    final container = ProviderContainer(
      overrides: [
        consoleStorageProvider.overrideWithValue(InMemoryTokenStorage()),
        consoleDioProvider.overrideWithValue(Dio()..httpClientAdapter = demo),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const ConsoleApp()));
    await settle(tester);
    return container;
  }

  Future<void> signIn(WidgetTester tester) async {
    await tester.enterText(find.widgetWithText(TextField, 'Developer email'), 'dev@nkflow.local');
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'secret');
    await tester.tap(find.text('Sign in'));
    await settle(tester);
  }

  Future<void> go(WidgetTester tester, ProviderContainer c, String location) async {
    c.read(routerProvider).go(location);
    await settle(tester);
  }

  for (final (name, size) in [('desktop', const Size(1440, 900)), ('phone', const Size(390, 844))]) {
    for (final brightness in Brightness.values) {
      testWidgets('every screen renders on $name (${brightness.name})', (tester) async {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        final c = await pumpConsole(tester, size);
        expect(find.text('NK Flow Console'), findsWidgets);

        await signIn(tester);
        expect(find.text('1 shop is down'), findsOneWidget);
        expect(find.text('People using the apps'), findsOneWidget);

        await go(tester, c, '/shops');
        expect(find.text('Kilimani Minimart'), findsOneWidget);
        expect(find.textContaining('Down for'), findsOneWidget);
        expect(find.text('Waiting for sign-up'), findsOneWidget);

        await go(tester, c, '/shops/demo-shop-2');
        expect(find.text('Uptime, last 30 days'), findsOneWidget);
        expect(find.textContaining('Cannot reach the server'), findsOneWidget);
        await tester.scrollUntilVisible(find.text('Errors this week'), 300, scrollable: find.byType(Scrollable).first);

        await go(tester, c, '/errors');
        expect(find.textContaining('errors in'), findsOneWidget);

        await go(tester, c, '/alerts');
        expect(find.text('Phone notifications'), findsOneWidget);
      });
    }
  }

  testWidgets('wrong sign-in shows the error; signing out returns to sign-in', (tester) async {
    await pumpConsole(tester, const Size(1440, 900));
    await tester.tap(find.text('Sign in'));
    await settle(tester);
    expect(find.text('Enter your email and password.'), findsOneWidget);

    await signIn(tester);
    await tester.tap(find.text('Alerts').first);
    await settle(tester);
    await tester.tap(find.text('Sign out'));
    await settle(tester);
    expect(find.text('Sign in'), findsOneWidget);
  });

  testWidgets('adding a shop shows its sign-up code once', (tester) async {
    final c = await pumpConsole(tester, const Size(1440, 900));
    await signIn(tester);
    await go(tester, c, '/shops');
    await tester.tap(find.text('Add shop'));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Shop name'), 'Ruiru Supermarket');
    await tester.tap(find.widgetWithText(FilledButton, 'Add shop'));
    await settle(tester);
    expect(find.text('Ruiru Supermarket is added'), findsOneWidget);
    final code = tester.widget<SelectableText>(find.byType(SelectableText)).data!;
    expect(code, matches(RegExp(r'^[346789ABCDEFGHJKMNPQRTUVWXY]{4}(-[346789ABCDEFGHJKMNPQRTUVWXY]{4}){2}$')));
    expect(find.text('Copy message for WhatsApp'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(find.text('Ruiru Supermarket'), findsOneWidget);
    expect(find.text('Waiting for sign-up'), findsWidgets);
  });

  testWidgets('an owner who forgot their password gets a reset code', (tester) async {
    final c = await pumpConsole(tester, const Size(1440, 900));
    await signIn(tester);
    await go(tester, c, '/shops/demo-shop-2');
    await tester.scrollUntilVisible(find.text('Owner password reset'), 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Owner password reset'));
    await settle(tester);
    await tester.tap(find.text('Make reset code'));
    await settle(tester);
    expect(demo.ownerResets, ['demo-shop-2']);
    final code = tester
        .widget<SelectableText>(find.descendant(of: find.byType(AlertDialog), matching: find.byType(SelectableText)))
        .data!;
    expect(code, matches(RegExp(r'^[346789ABCDEFGHJKMNPQRTUVWXY]{4}(-[346789ABCDEFGHJKMNPQRTUVWXY]{4}){2}$')));
    expect(find.text('Copy message for WhatsApp'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await settle(tester);
  });

  testWidgets('an owner’s shops are grouped under their business', (tester) async {
    final c = await pumpConsole(tester, const Size(1440, 900));
    await signIn(tester);
    await go(tester, c, '/shops');
    expect(find.text('Single shops'), findsOneWidget);
    expect(find.textContaining('2 shops'), findsOneWidget);

    await tester.tap(find.text('Add shop here'));
    await settle(tester);
    expect(find.widgetWithText(TextField, 'Business (optional)'), findsOneWidget);
    expect(find.text('Kamau Traders'), findsWidgets, reason: 'the business is filled in');
    await tester.enterText(find.widgetWithText(TextField, 'Shop name'), 'Kamau Ruiru');
    await tester.tap(find.widgetWithText(FilledButton, 'Add shop'));
    await settle(tester);
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(find.textContaining('3 shops'), findsOneWidget);

    await tester.tap(find.byTooltip('Rename business'));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Business name'), 'Kamau Group');
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(find.textContaining('Kamau Group', findRichText: true), findsOneWidget);
  });

  testWidgets('a shop page shows sign-up and copy warnings', (tester) async {
    final c = await pumpConsole(tester, const Size(1440, 1400));
    await signIn(tester);

    // Not activated yet: a code was sent.
    await go(tester, c, '/shops/demo-shop-6');
    expect(find.text('Sign-up'), findsOneWidget);
    expect(find.textContaining('Code ending Q9XP sent'), findsOneWidget);
    await tester.tap(find.text('New sign-up code'));
    await settle(tester);
    expect(find.text('Sign-up code for Karen Butchery'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(find.textContaining('Code ending Q9XP'), findsNothing, reason: 'the new code replaced it');

    // The wines shop seems to be running on two servers.
    await go(tester, c, '/shops/demo-shop-3');
    expect(find.text('Activated'), findsOneWidget);
    expect(find.text('Running on two servers?'), findsOneWidget);
    await tester.tap(find.text('It’s fine, dismiss'));
    await settle(tester);
    expect(find.text('Running on two servers?'), findsNothing);

    // A new code for an activated shop warns first.
    await tester.tap(find.text('New sign-up code'));
    await settle(tester);
    expect(find.text('New sign-up code?'), findsOneWidget);
    await tester.tap(find.text('Make code'));
    await settle(tester);
    expect(find.text('Sign-up code for Westlands Wines & Spirits'), findsOneWidget);
  });

  testWidgets('plans and billing: record a payment, upgrade, switch a feature', (tester) async {
    final c = await pumpConsole(tester, const Size(1440, 1400));
    await signIn(tester);
    expect(find.text('Pro shops'), findsOneWidget);

    // Nyali Pharmacy is on Basic and three days overdue.
    await go(tester, c, '/shops/demo-shop-4');
    expect(find.text('Plan & billing'), findsOneWidget);
    expect(find.textContaining('Overdue · locks'), findsOneWidget);

    await tester.ensureVisible(find.text('Record payment'));
    await settle(tester);
    await tester.tap(find.text('Record payment'));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Note (optional)'), 'M-Pesa QX12');
    await tester.tap(find.text('Record'));
    await settle(tester);
    expect(find.textContaining('Overdue'), findsNothing);
    expect(find.textContaining('M-Pesa QX12'), findsOneWidget);

    // Upgrade to Pro, but keep receipts archive off for this shop.
    await tester.ensureVisible(find.text('Pro').first);
    await settle(tester);
    await tester.tap(find.text('Pro').first);
    await settle(tester);
    await tester.ensureVisible(find.widgetWithText(SwitchListTile, 'Receipt archive'));
    await settle(tester);
    await tester.tap(find.widgetWithText(SwitchListTile, 'Receipt archive'));
    await settle(tester);
    expect(find.textContaining('Custom for this shop'), findsOneWidget);
    await tester.tap(find.text('Save changes'));
    await settle(tester);
    expect(find.text('Saved. The shop picks it up within a minute.'), findsOneWidget);
    expect(find.text('Save changes'), findsNothing);

    await go(tester, c, '/shops');
    final card = find.ancestor(of: find.text('Nyali Pharmacy'), matching: find.byType(Card));
    expect(find.descendant(of: card, matching: find.text('Pro')), findsOneWidget);
  });

  testWidgets('errors filter by kind; a test alert can be sent', (tester) async {
    final c = await pumpConsole(tester, const Size(1440, 900));
    await signIn(tester);
    await go(tester, c, '/errors');
    expect(find.textContaining('RangeError'), findsOneWidget);
    await tester.tap(find.text('Network'));
    await settle(tester);
    expect(find.textContaining('RangeError'), findsNothing);
    expect(find.textContaining('Cannot reach the server'), findsOneWidget);

    await go(tester, c, '/alerts');
    await tester.tap(find.text('Send a test alert'));
    await settle(tester);
    expect(demo.testAlerts, 1);
    expect(find.text('Test alert sent. Check your phone.'), findsOneWidget);
  });
}

/// The demo's futures complete on real time; let them, then settle frames.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pumpAndSettle();
  }
  // Requests started inside test time wait on a short fake delay.
  await tester.pump(const Duration(milliseconds: 50));
}
