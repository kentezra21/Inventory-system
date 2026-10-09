import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../capture/capture_mode.dart';

/// What an employee (cashier) sees in the Inventory app. Their account is
/// for the till; it only opens here when a manager has given them Inventory
/// access, and only while stock capture is on — then they can scan and count
/// stock, and nothing else. Both are re-checked every few seconds, so the app
/// opens (or closes) as soon as the manager changes them.
class EmployeeGate extends ConsumerStatefulWidget {
  const EmployeeGate({
    super.key,
    required this.user,
    required this.child,
    this.checkEvery = const Duration(seconds: 15),
  });

  final User user;
  final Widget child;
  final Duration checkEvery;

  @override
  ConsumerState<EmployeeGate> createState() => _EmployeeGateState();
}

class _EmployeeGateState extends ConsumerState<EmployeeGate> with WidgetsBindingObserver {
  Timer? _timer;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(widget.checkEvery, (_) => _check());
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _check() async {
    if (_checking || !mounted) return;
    setState(() => _checking = true);
    try {
      final user = await ref.read(authControllerProvider.notifier).refreshUser();
      if (user != null && user.inventoryAccess && mounted) ref.invalidate(captureModeProvider);
    } on ApiException {
      // Offline or server busy: keep what we know and try again later.
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  void _logout() => ref.read(authControllerProvider.notifier).logout();

  @override
  Widget build(BuildContext context) {
    if (!widget.user.inventoryAccess) {
      return _Blocked(
        icon: Icons.point_of_sale_outlined,
        title: 'Your account is for the till',
        message:
            'Hi ${widget.user.name.split(' ').first}. You can sell in NK Flow POS with this account. '
            'To help with stock taking here, ask a manager to turn on Inventory for you on the Staff page.',
        checking: _checking,
        onCheck: _check,
        onLogout: _logout,
      );
    }
    final mode = ref.watch(captureModeProvider);
    if (mode.value?.on ?? false) return widget.child;
    if (mode.value == null && !mode.hasError) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return _Blocked(
      icon: Icons.inventory_outlined,
      title: 'Stock taking is off',
      message:
          'You can scan and count stock while a manager has stock capture on. Ask a manager to turn it on '
          'from the dashboard; this screen opens by itself when they do.',
      checking: _checking,
      onCheck: _check,
      onLogout: _logout,
    );
  }
}

class _Blocked extends StatelessWidget {
  const _Blocked({
    required this.icon,
    required this.title,
    required this.message,
    required this.checking,
    required this.onCheck,
    required this.onLogout,
  });

  final IconData icon;
  final String title;
  final String message;
  final bool checking;
  final VoidCallback onCheck;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            const AppLogo(size: 28),
            const SizedBox(width: 10),
            if (ServerAddress.changeable) const Flexible(child: ShopSwitcher()) else const Text('NK Flow'),
          ],
        ),
        actions: [
          TextButton.icon(onPressed: onLogout, icon: const Icon(Icons.logout, size: 18), label: const Text('Sign out')),
          const SizedBox(width: 8),
        ],
        bottom: const PreferredSize(preferredSize: Size.fromHeight(1), child: Divider()),
      ),
      body: EmptyState(
        icon: icon,
        title: title,
        message: message,
        action: OutlinedButton.icon(
          onPressed: checking ? null : onCheck,
          icon: checking
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.refresh, size: 18),
          label: const Text('Check again'),
        ),
      ),
    );
  }
}
