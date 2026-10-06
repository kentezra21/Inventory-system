import 'dart:async';

import 'package:core/core.dart' show AppLogo;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers.dart';
import '../ui/format.dart';

/// Navigation around the console: a rail on wide screens, a bottom bar on
/// phones. Everything refreshes every 30 seconds while the console is open.
class ConsoleShell extends ConsumerStatefulWidget {
  const ConsoleShell({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  @override
  ConsumerState<ConsoleShell> createState() => _ConsoleShellState();
}

class _ConsoleShellState extends ConsumerState<ConsoleShell> {
  static const _tabs = [
    (path: '/', label: 'Overview', icon: Icons.space_dashboard_outlined, active: Icons.space_dashboard),
    (path: '/shops', label: 'Shops', icon: Icons.storefront_outlined, active: Icons.storefront),
    (path: '/errors', label: 'Errors', icon: Icons.bug_report_outlined, active: Icons.bug_report),
    (path: '/alerts', label: 'Alerts', icon: Icons.notifications_outlined, active: Icons.notifications),
  ];

  Timer? _poll;
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(const Duration(seconds: 30), (_) => refreshAll(ref));
    // Keeps "Updated … ago" current.
    _clock = Timer.periodic(const Duration(seconds: 10), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _clock?.cancel();
    super.dispose();
  }

  int get _index {
    final i = _tabs.lastIndexWhere((t) => t.path == '/' ? widget.location == '/' : widget.location.startsWith(t.path));
    return i < 0 ? 0 : i;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 840;
    final updated = ref.watch(lastRefreshProvider);
    final down = ref.watch(overviewProvider).value?.down ?? 0;

    final refresh = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Updated ${ago(updated)}',
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        IconButton(tooltip: 'Refresh now', icon: const Icon(Icons.refresh), onPressed: () => refreshAll(ref)),
      ],
    );

    Widget badge(Widget icon, int i) => i == 1 && down > 0 ? Badge(label: Text('$down'), child: icon) : icon;

    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _index,
              onDestinationSelected: (i) => context.go(_tabs[i].path),
              labelType: NavigationRailLabelType.all,
              leading: const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: AppLogo(icon: Icons.monitor_heart_outlined, size: 36),
              ),
              destinations: [
                for (final (i, t) in _tabs.indexed)
                  NavigationRailDestination(
                    icon: badge(Icon(t.icon), i),
                    selectedIcon: badge(Icon(t.active), i),
                    label: Text(t.label),
                  ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 8, 12, 0),
                    child: Row(
                      children: [
                        Text('Dukaflow Console', style: theme.textTheme.titleMedium),
                        const Spacer(),
                        refresh,
                      ],
                    ),
                  ),
                  Expanded(child: widget.child),
                ],
              ),
            ),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: const Row(
          children: [
            AppLogo(icon: Icons.monitor_heart_outlined, size: 28),
            SizedBox(width: 10),
            Text('Console'),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Updated ${ago(updated)}. Refresh now',
            icon: const Icon(Icons.refresh),
            onPressed: () => refreshAll(ref),
          ),
        ],
      ),
      body: widget.child,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => context.go(_tabs[i].path),
        destinations: [
          for (final (i, t) in _tabs.indexed)
            NavigationDestination(icon: badge(Icon(t.icon), i), selectedIcon: badge(Icon(t.active), i), label: t.label),
        ],
      ),
    );
  }
}

/// Scrollable page body with the console's padding and pull-to-refresh.
class ConsolePage extends ConsumerWidget {
  const ConsolePage({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wide = MediaQuery.sizeOf(context).width >= 840;
    return RefreshIndicator(
      onRefresh: () async => refreshAll(ref),
      child: ListView(
        padding: EdgeInsets.fromLTRB(wide ? 24 : 16, wide ? 12 : 16, wide ? 24 : 16, 32),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1280),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
            ),
          ),
        ],
      ),
    );
  }
}
