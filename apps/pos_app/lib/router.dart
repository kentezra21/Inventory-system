import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'features/sale/sale_page.dart';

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
      GoRoute(path: '/splash', builder: (_, _) => const Scaffold(body: Center(child: CircularProgressIndicator()))),
      GoRoute(
        path: '/login',
        builder: (_, _) => const LoginPage(appName: 'Point of Sale', icon: Icons.point_of_sale_outlined),
      ),
      GoRoute(path: '/', builder: (_, _) => const SalePage()),
    ],
  );
});
