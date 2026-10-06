import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'api/console_api.dart';
import 'screens/alerts_page.dart';
import 'screens/errors_page.dart';
import 'screens/login_page.dart';
import 'screens/overview_page.dart';
import 'screens/shell.dart';
import 'screens/shop_detail_page.dart';
import 'screens/shops_page.dart';

/// Re-runs the router's redirect when the session changes.
class _SessionListenable extends ChangeNotifier {
  _SessionListenable(Ref ref) {
    ref.listen(sessionProvider, (_, _) => notifyListeners());
  }
}

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _SessionListenable(ref);
  ref.onDispose(refresh.dispose);
  Page<void> fade(Widget child, GoRouterState s) => CustomTransitionPage<void>(
    key: s.pageKey,
    child: child,
    transitionDuration: const Duration(milliseconds: 220),
    transitionsBuilder: (context, a, _, child) => FadeTransition(opacity: a, child: child),
  );
  return GoRouter(
    initialLocation: '/',
    refreshListenable: refresh,
    redirect: (context, state) {
      final session = ref.read(sessionProvider);
      if (session.isLoading) return null;
      final signedIn = session.value != null;
      final atLogin = state.matchedLocation == '/login';
      if (!signedIn) return atLogin ? null : '/login';
      if (atLogin) return '/';
      return null;
    },
    routes: [
      GoRoute(path: '/login', pageBuilder: (c, s) => fade(const LoginPage(), s)),
      ShellRoute(
        builder: (context, state, child) => ConsoleShell(location: state.matchedLocation, child: child),
        routes: [
          GoRoute(path: '/', pageBuilder: (c, s) => fade(const OverviewPage(), s)),
          GoRoute(
            path: '/shops',
            pageBuilder: (c, s) => fade(const ShopsPage(), s),
            routes: [
              GoRoute(
                path: ':id',
                pageBuilder: (c, s) => fade(ShopDetailPage(id: s.pathParameters['id']!), s),
              ),
            ],
          ),
          GoRoute(path: '/errors', pageBuilder: (c, s) => fade(const ErrorsPage(), s)),
          GoRoute(path: '/alerts', pageBuilder: (c, s) => fade(const AlertsPage(), s)),
        ],
      ),
    ],
  );
});
