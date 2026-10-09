import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'features/dashboard/dashboard_page.dart';
import 'features/insights/insights_page.dart';
import 'features/products/product_detail_page.dart';
import 'features/products/product_form_page.dart';
import 'features/products/products_page.dart';
import 'features/scan/scan_page.dart';
import 'features/shell/app_shell.dart';
import 'features/stock/activity_page.dart';
import 'features/stock/receive_page.dart';
import 'features/stock/stock_page.dart';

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
      if ((loc == '/dashboard' || loc == '/insights') && !session.user.role.canViewDashboard) return '/scan';
      // Employees only scan and count stock.
      if (session.user.isEmployee && loc != '/scan' && loc != '/stock') return '/scan';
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
          appName: 'NK Flow Inventory',
          tagline: 'Know exactly what’s on your shelves.',
          highlights: [
            (Icons.qr_code_scanner, 'Scan barcodes with a scanner or camera'),
            (Icons.inventory_2_outlined, 'Keep your catalog and prices tidy'),
            (Icons.insights_outlined, 'Watch sales as they happen'),
          ],
        ),
      ),
      GoRoute(path: '/', redirect: (_, _) => homeFor(auth.value.value?.user.role)),
      // Full-screen forms; listed before the shell so `new` isn't taken as an id.
      GoRoute(
        path: '/products/new',
        builder: (_, state) => ProductFormPage(barcode: state.uri.queryParameters['barcode']),
      ),
      GoRoute(
        path: '/products/:id/edit',
        redirect: (_, state) => state.extra is Product ? null : '/products/${state.pathParameters['id']}',
        builder: (_, state) => ProductFormPage(product: state.extra! as Product),
      ),
      GoRoute(path: '/stock/receive', builder: (_, _) => const ReceivePage()),
      ShellRoute(
        builder: (context, state, child) => AppShell(location: state.matchedLocation, child: child),
        routes: [
          GoRoute(
            path: '/dashboard',
            builder: (_, _) => const SubscriptionGate(what: 'The dashboard', child: DashboardPage()),
          ),
          GoRoute(
            path: '/products',
            builder: (_, _) => const ProductsPage(),
            routes: [
              GoRoute(
                path: ':id',
                builder: (_, state) => ProductDetailPage(id: state.pathParameters['id']!),
              ),
            ],
          ),
          GoRoute(
            path: '/stock',
            // A new key per filter so "View" on a low-stock alert re-applies it.
            builder: (_, state) {
              final filter = StockFilter.values.asNameMap()[state.uri.queryParameters['filter']] ?? StockFilter.all;
              return StockPage(key: ValueKey(filter), initialFilter: filter);
            },
          ),
          GoRoute(path: '/stock/activity', builder: (_, _) => const ActivityPage()),
          GoRoute(
            path: '/insights',
            builder: (_, _) => const SubscriptionGate(what: 'Insights', child: InsightsPage()),
          ),
          GoRoute(path: '/scan', builder: (_, _) => const ScanPage()),
        ],
      ),
    ],
  );
});

/// Owners and managers land on the dashboard; everyone else on scanning.
String homeFor(Role? role) => (role?.canViewDashboard ?? false) ? '/dashboard' : '/scan';
