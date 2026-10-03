import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'features/dashboard/dashboard_page.dart';
import 'features/products/create_product_page.dart';
import 'features/scan/scan_page.dart';
import 'features/shell/app_shell.dart';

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
      final session = value.value;
      if (session == null) return loc == '/login' ? null : '/login';
      if (loc == '/login' || loc == '/splash') return homeFor(session.user.role);
      if (loc == '/dashboard' && !session.user.role.canViewDashboard) return '/scan';
      return null;
    },
    routes: [
      GoRoute(path: '/splash', builder: (_, _) => const Scaffold(body: Center(child: CircularProgressIndicator()))),
      GoRoute(path: '/login', builder: (_, _) => const LoginPage(appName: 'Inventory')),
      GoRoute(path: '/', redirect: (_, _) => homeFor(auth.value.value?.user.role)),
      ShellRoute(
        builder: (context, state, child) => AppShell(location: state.matchedLocation, child: child),
        routes: [
          GoRoute(path: '/dashboard', builder: (_, _) => const DashboardPage()),
          GoRoute(path: '/scan', builder: (_, _) => const ScanPage()),
        ],
      ),
      GoRoute(
        path: '/products/new',
        builder: (_, state) => CreateProductPage(barcode: state.uri.queryParameters['barcode']),
      ),
    ],
  );
});

/// Owners and managers land on the dashboard; everyone else on scanning.
String homeFor(Role? role) => (role?.canViewDashboard ?? false) ? '/dashboard' : '/scan';
