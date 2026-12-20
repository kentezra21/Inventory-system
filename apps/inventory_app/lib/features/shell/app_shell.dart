import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../ui/format.dart';
import '../alerts/push_alerts.dart';
import '../alerts/stock_alerts.dart';
import '../employee/employee_gate.dart';
import '../settings/connect_phone_page.dart';
import '../settings/receipt_settings_page.dart';
import '../staff/staff_page.dart';

class _Dest {
  const _Dest(this.path, this.label, this.icon, this.selectedIcon, {this.badge = 0});
  final String path;
  final String label;
  final IconData icon;
  final IconData selectedIcon;

  /// Count shown next to the item, e.g. products running low.
  final int badge;
}

/// Responsive navigation: a sidebar on PC/tablet, a top bar plus bottom
/// navigation on phones.
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authControllerProvider).value?.user;
    final managed = user?.role.canViewDashboard ?? false;
    final lowStock = managed ? ref.watch(stockAlertsProvider).length : 0;
    // Employees only scan and count stock (see EmployeeGate).
    final employee = user?.isEmployee ?? false;
    final dests = [
      if (user?.role.canViewDashboard ?? false)
        const _Dest('/dashboard', 'Dashboard', Icons.space_dashboard_outlined, Icons.space_dashboard),
      if (user?.role.canViewDashboard ?? false)
        const _Dest('/insights', 'Insights', Icons.insights_outlined, Icons.insights),
      if (!employee) const _Dest('/products', 'Products', Icons.inventory_2_outlined, Icons.inventory_2),
      _Dest('/stock', 'Stock', Icons.warehouse_outlined, Icons.warehouse, badge: lowStock),
      const _Dest('/scan', 'Scan', Icons.qr_code_scanner_outlined, Icons.qr_code_scanner),
    ];
    final index = dests.indexWhere((d) => location.startsWith(d.path)).clamp(0, dests.length - 1);
    void go(int i) => context.go(dests[i].path);
    void logout() => ref.read(authControllerProvider.notifier).logout();
    Widget gated(Widget shell) => employee ? EmployeeGate(user: user!, child: shell) : shell;

    if (MediaQuery.sizeOf(context).width >= 900) {
      return gated(
        StockAlertListener(
          child: Scaffold(
            body: Row(
              children: [
                _Sidebar(
                  dests: dests,
                  index: index,
                  onSelect: go,
                  user: user,
                  onLogout: logout,
                  onShopSwitched: () => context.go('/'),
                ),
                Expanded(child: child),
              ],
            ),
          ),
        ),
      );
    }
    return gated(
      StockAlertListener(
        child: Scaffold(
          appBar: AppBar(
            titleSpacing: 16,
            title: Row(
              children: [
                const AppLogo(size: 28),
                const SizedBox(width: 10),
                // An owner with several shops switches between them here.
                if (ServerAddress.changeable)
                  Flexible(child: ShopSwitcher(onSwitched: () => context.go('/')))
                else
                  const Text('NK Flow'),
              ],
            ),
            actions: [
              const ClockButton(compact: true),
              if (user != null) _UserMenu(user: user, onLogout: logout),
              const SizedBox(width: 8),
            ],
            bottom: const PreferredSize(preferredSize: Size.fromHeight(1), child: Divider()),
          ),
          body: child,
          bottomNavigationBar: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: Theme.of(context).dividerTheme.color!)),
            ),
            child: NavigationBar(
              selectedIndex: index,
              onDestinationSelected: go,
              destinations: [
                for (final d in dests)
                  NavigationDestination(
                    icon: Badge(isLabelVisible: d.badge > 0, label: Text('${d.badge}'), child: Icon(d.icon)),
                    selectedIcon: Badge(
                      isLabelVisible: d.badge > 0,
                      label: Text('${d.badge}'),
                      child: Icon(d.selectedIcon),
                    ),
                    label: d.label,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.dests,
    required this.index,
    required this.onSelect,
    required this.user,
    required this.onLogout,
    required this.onShopSwitched,
  });

  final List<_Dest> dests;
  final int index;
  final ValueChanged<int> onSelect;
  final User? user;
  final VoidCallback onLogout;
  final VoidCallback onShopSwitched;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      width: 248,
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(right: BorderSide(color: scheme.outlineVariant)),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(4, 4, 4, ServerAddress.changeable ? 12 : 24),
                child: Row(
                  children: [
                    const AppLogo(size: 32),
                    const SizedBox(width: 10),
                    Text('NK Flow', style: theme.textTheme.titleMedium),
                  ],
                ),
              ),
              if (ServerAddress.changeable)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: ShopSwitcher(onSwitched: onShopSwitched),
                  ),
                ),
              const Padding(padding: EdgeInsets.fromLTRB(10, 0, 0, 8), child: SectionLabel('Menu')),
              for (final (i, d) in dests.indexed) _NavItem(dest: d, selected: i == index, onTap: () => onSelect(i)),
              const Spacer(),
              // Pro: worker hours.
              const Padding(padding: EdgeInsets.only(bottom: 12), child: ClockButton()),
              if (user != null) _UserCard(user: user!, onLogout: onLogout),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({required this.dest, required this.selected, required this.onTap});

  final _Dest dest;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fg = selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? scheme.primaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            child: Row(
              children: [
                Icon(selected ? dest.selectedIcon : dest.icon, size: 20, color: fg),
                const SizedBox(width: 12),
                Text(
                  dest.label,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: selected ? scheme.onPrimaryContainer : scheme.onSurface,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
                if (dest.badge > 0) ...[
                  const Spacer(),
                  Tooltip(
                    message: '${dest.badge} low on stock',
                    child: StatusPill('${dest.badge}', tone: PillTone.warning),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.name, this.size = 34});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: scheme.primaryContainer,
      child: Text(
        initials(name),
        style: TextStyle(fontSize: size * 0.36, fontWeight: FontWeight.w600, color: scheme.onPrimaryContainer),
      ),
    );
  }
}

/// Manager settings, from the account menu (phones) or the sidebar (PC).
List<PopupMenuEntry<void>> _settingsItems(BuildContext context) => [
  PopupMenuItem(
    onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const StaffPage())),
    child: const Row(children: [Icon(Icons.group_outlined, size: 18), SizedBox(width: 12), Text('Staff')]),
  ),
  PopupMenuItem(
    onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ScanningDevicesPage())),
    child: const Row(children: [Icon(Icons.qr_code_scanner, size: 18), SizedBox(width: 12), Text('Scanning devices')]),
  ),
  PopupMenuItem(
    onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ReceiptSettingsPage())),
    child: const Row(
      children: [
        Icon(Icons.business_outlined, size: 18),
        SizedBox(width: 12),
        Flexible(child: Text('Company information')),
      ],
    ),
  ),
  PopupMenuItem(
    onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ConnectPhonePage())),
    child: const Row(children: [Icon(Icons.qr_code_2_rounded, size: 18), SizedBox(width: 12), Text('Connect a phone')]),
  ),
  ..._salesAlertsItem(context),
];

/// Sales alerts on this phone, on or off: shown once the phone gets alerts
/// and the plan has sales alerts (Pro).
List<PopupMenuEntry<void>> _salesAlertsItem(BuildContext context) {
  final c = ProviderScope.containerOf(context, listen: false);
  if (!c.read(pushActiveProvider) || !c.read(licenseInfoProvider).has(Feature.salesPush)) return const [];
  final on = c.read(salesAlertsProvider);
  return [
    PopupMenuItem(
      onTap: () => setSalesAlerts(c, !on),
      child: Row(
        children: [
          Icon(on ? Icons.notifications_active_outlined : Icons.notifications_off_outlined, size: 18),
          const SizedBox(width: 12),
          Flexible(child: Text(on ? 'Sales alerts on this phone: on' : 'Sales alerts on this phone: off')),
        ],
      ),
    ),
  ];
}

class _UserCard extends StatelessWidget {
  const _UserCard({required this.user, required this.onLogout});

  final User user;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          _Avatar(name: user.name),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(user.name, style: theme.textTheme.labelLarge, overflow: TextOverflow.ellipsis),
                Text(
                  user.role.label,
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (user.role.canViewDashboard)
            PopupMenuButton<void>(
              tooltip: 'Shop settings',
              icon: const Icon(Icons.settings_outlined, size: 18),
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
              itemBuilder: _settingsItems,
            ),
          PopupMenuButton<void>(
            tooltip: 'Account and help',
            icon: const Icon(Icons.help_outline, size: 18),
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            itemBuilder: (context) => [changePasswordMenuItem(context), ...helpMenuItems(context)],
          ),
          IconButton(
            tooltip: 'Sign out',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.logout, size: 18),
            onPressed: onLogout,
          ),
        ],
      ),
    );
  }
}

class _UserMenu extends StatelessWidget {
  const _UserMenu({required this.user, required this.onLogout});

  final User user;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopupMenuButton<void>(
      tooltip: 'Account',
      position: PopupMenuPosition.under,
      itemBuilder: (_) => [
        PopupMenuItem(
          enabled: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(user.name, style: theme.textTheme.labelLarge),
              Text(user.role.label, style: theme.textTheme.bodySmall),
            ],
          ),
        ),
        if (user.role.canViewDashboard) ..._settingsItems(context),
        changePasswordMenuItem(context),
        ...helpMenuItems(context),
        const PopupMenuDivider(),
        PopupMenuItem(
          onTap: onLogout,
          child: const Row(children: [Icon(Icons.logout, size: 18), SizedBox(width: 12), Text('Sign out')]),
        ),
      ],
      child: _Avatar(name: user.name, size: 32),
    );
  }
}
