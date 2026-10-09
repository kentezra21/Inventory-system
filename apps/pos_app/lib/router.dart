import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'features/credit/credit_page.dart';
import 'features/sale/sale_page.dart';
import 'features/today/today_page.dart';
import 'printing/printer_page.dart';

final routerProvider = Provider<GoRouter>((ref) {
  // Re-run redirects whenever the auth state changes (login, logout, expiry).
  final auth = ValueNotifier<AsyncValue<AuthSession?>>(const AsyncLoading());
  ref.listen(authControllerProvider, (_, next) => auth.value = next, fireImmediately: true);
  ref.onDispose(auth.dispose);

  return GoRouter(
    initialLocation: '/',
    refreshListenable: auth,
    redirect: (context, state) {
      final value = auth.value;
      final loc = state.matchedLocation;
      if (value.isLoading && !value.hasValue) return loc == '/splash' ? null : '/splash';
      if (value.value == null) return loc == '/login' ? null : '/login';
      if (loc == '/login' || loc == '/splash') return '/';
      return null;
    },
    routes: [
      GoRoute(
        path: '/splash',
        builder: (_, _) => const Scaffold(body: Center(child: CircularProgressIndicator())),
      ),
      GoRoute(
        path: '/login',
        builder: (_, _) => const LoginPage(
          appName: 'NK Flow POS',
          icon: Icons.point_of_sale_rounded,
          tagline: 'Fast checkout, every time.',
          highlights: [
            (Icons.qr_code_scanner, 'Scan items with a scanner or camera'),
            (Icons.touch_app_outlined, 'Tap to add items without barcodes'),
            (Icons.receipt_long_outlined, 'Totals and tax worked out for you'),
          ],
        ),
      ),
      GoRoute(
        path: '/',
        builder: (_, _) => const SubscriptionGate(what: 'The till', child: SalePage()),
      ),
      // Printer setup works even while the subscription is locked.
      GoRoute(path: '/printer', builder: (_, _) => const PrinterPage()),
      GoRoute(
        path: '/credit',
        builder: (_, _) => const SubscriptionGate(what: 'The till', child: CreditPage()),
      ),
      GoRoute(
        path: '/today',
        builder: (_, _) => const SubscriptionGate(what: 'The till', child: TodayPage()),
      ),
    ],
  );
});
