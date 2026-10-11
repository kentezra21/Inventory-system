import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'push_alerts.dart';
import 'system_notifier.dart';

/// Something the manager should hear about.
sealed class StockAlert {
  const StockAlert();
}

/// The first check after signing in: how much is already low.
class AlreadyLow extends StockAlert {
  const AlreadyLow(this.low, this.out);
  final int low;
  final int out;
}

/// A product that has just dropped to low, or from low to out.
class NewlyLow extends StockAlert {
  const NewlyLow(this.level);
  final StockLevel level;
}

/// Products at or below their reorder level, refreshed by [StockAlertListener].
final stockAlertsProvider = NotifierProvider<StockAlerts, List<StockLevel>>(StockAlerts.new);

class StockAlerts extends Notifier<List<StockLevel>> {
  Map<String, StockStatus>? _seen;

  @override
  List<StockLevel> build() {
    // Start over when the signed-in user changes.
    ref.watch(authControllerProvider.select((s) => s.value?.user.id));
    _seen = null;
    return const [];
  }

  /// Fetches low stock and returns what's new since the last check.
  Future<List<StockAlert>> check() async {
    final levels = await ref.read(inventoryApiProvider).levels(filter: StockFilter.low);
    final previous = _seen;
    final alerts = <StockAlert>[];
    if (previous == null) {
      if (levels.items.isNotEmpty) alerts.add(AlreadyLow(levels.summary.low, levels.summary.out));
    } else {
      for (final l in levels.items) {
        final before = previous[l.productId];
        if (before == null || (before == StockStatus.low && l.status == StockStatus.out)) alerts.add(NewlyLow(l));
      }
    }
    _seen = {for (final l in levels.items) l.productId: l.status};
    state = levels.items;
    return alerts;
  }
}

/// Watches stock for owners, admins and managers while the app is open, and
/// tells them when something runs low: a snackbar in the app (web, desktop
/// and phones) plus a phone notification.
class StockAlertListener extends ConsumerStatefulWidget {
  const StockAlertListener({super.key, required this.child, this.interval = const Duration(seconds: 30)});

  final Widget child;
  final Duration interval;

  @override
  ConsumerState<StockAlertListener> createState() => _StockAlertListenerState();
}

class _StockAlertListenerState extends ConsumerState<StockAlertListener> {
  Timer? _timer;
  StreamSubscription<ServerEvent>? _events;
  DateTime _lastCheck = DateTime(0);
  bool _checking = false;

  /// While the live stream is up it announces stock running low, so polling
  /// only backs it up (e.g. a reorder level raised on a product).
  static const _livePollEvery = Duration(minutes: 5);

  bool get _enabled => ref.read(authControllerProvider).value?.user.role.canViewDashboard ?? false;

  @override
  void initState() {
    super.initState();
    if (_enabled) {
      // Let the first frame settle before the first check.
      Future.microtask(_check);
      _timer = Timer.periodic(widget.interval, (_) {
        final live = ref.read(liveStatusProvider) == LiveStatus.live;
        if (!live || DateTime.now().difference(_lastCheck) >= _livePollEvery) _check();
      });
      ref.listenManual(liveEventsProvider, (_, live) {
        unawaited(_events?.cancel());
        _events = live.events
            .where((e) => e.type == ServerEvent.stockLow || e.type == LiveEvents.reconnected)
            .listen((_) => _check());
      }, fireImmediately: true);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_events?.cancel());
    super.dispose();
  }

  Future<void> _check() async {
    if (_checking || !mounted) return;
    _checking = true;
    _lastCheck = DateTime.now();
    try {
      final alerts = await ref.read(stockAlertsProvider.notifier).check();
      if (mounted) alerts.forEach(_announce);
    } on ApiException {
      // Offline or signed out: try again on the next tick.
    } finally {
      _checking = false;
    }
  }

  void _announce(StockAlert alert) {
    final (String title, String body) = switch (alert) {
      AlreadyLow(:final low, :final out) => (
        'Low stock',
        out > 0
            ? '$low ${low == 1 ? 'product is' : 'products are'} low, $out out of stock'
            : '$low ${low == 1 ? 'product is' : 'products are'} running low',
      ),
      NewlyLow(:final level) => (
        level.status == StockStatus.out ? 'Out of stock' : 'Running low',
        level.status == StockStatus.out
            ? '${level.name} has run out'
            : '${level.name}: ${formatQty(level.qty)} left (reorder at ${formatQty(level.reorderLevel)})',
      ),
    };
    final id = switch (alert) {
      AlreadyLow() => 0,
      NewlyLow(:final level) => stockNotificationId(level.productId),
    };
    // Phone notifications are a Pro feature; Basic sees the snackbar only.
    // With push alerts on, Firebase delivers them while the app is in the
    // background, so this doesn't add a second one.
    final background = WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed;
    if (ref.read(licenseInfoProvider).has(Feature.lowStockPush) && !(background && ref.read(pushActiveProvider))) {
      ref.read(systemNotifierProvider).show(id, title, body);
    }

    final scheme = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        width: MediaQuery.sizeOf(context).width >= 900 ? 480 : null,
        duration: const Duration(seconds: 8),
        content: Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: scheme.onInverseSurface),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(body),
                ],
              ),
            ),
          ],
        ),
        action: SnackBarAction(label: 'View', onPressed: () => context.go('/stock?filter=low')),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
