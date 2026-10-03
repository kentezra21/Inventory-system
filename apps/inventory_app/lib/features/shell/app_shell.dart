import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

class _Dest {
  const _Dest(this.path, this.label, this.icon);
  final String path;
  final String label;
  final IconData icon;
}

/// Responsive navigation: a side rail on PC/tablet, a bottom bar on phones.
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(authControllerProvider).value;
    final role = session?.user.role;
    final dests = [
      if (role?.canViewDashboard ?? false) const _Dest('/dashboard', 'Dashboard', Icons.insights_outlined),
      const _Dest('/scan', 'Scan', Icons.qr_code_scanner),
    ];
    final index = dests.indexWhere((d) => location.startsWith(d.path)).clamp(0, dests.length - 1);
    void go(int i) => context.go(dests[i].path);

    final logout = IconButton(
      tooltip: 'Sign out',
      icon: const Icon(Icons.logout),
      onPressed: () => ref.read(authControllerProvider.notifier).logout(),
    );
    final appBar = AppBar(
      title: Text(dests[index].label),
      actions: [
        if (session != null)
          Center(child: Text('${session.user.name} · ${session.user.role.name}')),
        logout,
      ],
    );

    final wide = MediaQuery.sizeOf(context).width >= 720;
    if (dests.length < 2) return Scaffold(appBar: appBar, body: child);
    if (wide) {
      return Scaffold(
        appBar: appBar,
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: index,
              onDestinationSelected: go,
              labelType: NavigationRailLabelType.all,
              destinations: [
                for (final d in dests) NavigationRailDestination(icon: Icon(d.icon), label: Text(d.label)),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: child),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: appBar,
      body: child,
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: go,
        destinations: [for (final d in dests) NavigationDestination(icon: Icon(d.icon), label: d.label)],
      ),
    );
  }
}
