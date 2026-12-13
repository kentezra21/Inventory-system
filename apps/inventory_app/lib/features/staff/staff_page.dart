import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui/format.dart';

final staffProvider = FutureProvider.autoDispose<StaffList>((ref) => ref.watch(staffApiProvider).list());

/// Whether someone with role [by] may add or change an account with role
/// [target]: managers look after employees; the owner also after managers.
bool canManage(Role by, Role target) => switch (target) {
  Role.cashier || Role.stockClerk => by == Role.owner || by == Role.admin || by == Role.manager,
  Role.manager => by == Role.owner || by == Role.admin,
  _ => false,
};

/// Managers: add employees with a join code, and decide who may use the
/// Inventory app for stock taking. The owner also adds managers here.
class StaffPage extends ConsumerWidget {
  const StaffPage({super.key});

  Future<void> _add(BuildContext context, WidgetRef ref, {required bool managers}) async {
    final choice = await showDialog<({Role role, bool inventory})>(
      context: context,
      builder: (_) => _NewStaffDialog(canAddManagers: managers),
    );
    if (choice == null || !context.mounted) return;
    try {
      final (code, invite) = await ref
          .read(staffApiProvider)
          .invite(role: choice.role, inventoryAccess: choice.inventory);
      ref.invalidate(staffProvider);
      if (context.mounted) {
        await showDialog<void>(
          context: context,
          builder: (_) => _CodeDialog(code: code, invite: invite),
        );
      }
    } on ApiException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _update(
    BuildContext context,
    WidgetRef ref,
    User u, {
    bool? inventoryAccess,
    bool? active,
    bool? canScan,
  }) async {
    try {
      await ref.read(staffApiProvider).update(u.id, inventoryAccess: inventoryAccess, active: active, canScan: canScan);
      ref.invalidate(staffProvider);
    } on ApiException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _disable(BuildContext context, WidgetRef ref, User u) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Disable ${u.name}?'),
        content: const Text(
          'They’ll be signed out of the till and Inventory, and can’t sign in again until you enable them.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Disable')),
        ],
      ),
    );
    if (ok == true && context.mounted) await _update(context, ref, u, active: false);
  }

  Future<void> _resetPassword(BuildContext context, User u) async {
    final done = await showDialog<bool>(
      context: context,
      builder: (_) => _ResetPasswordDialog(user: u),
    );
    if (done == true && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('${u.name}’s password is changed. Give them the new one to sign in.')));
    }
  }

  Future<void> _cancelInvite(BuildContext context, WidgetRef ref, StaffInvite i) async {
    try {
      await ref.read(staffApiProvider).cancelInvite(i.id);
      ref.invalidate(staffProvider);
    } on ApiException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final staff = ref.watch(staffProvider);
    final me = ref.watch(authControllerProvider).value?.user;
    final managers = me != null && canManage(me.role, Role.manager);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Staff'),
        actions: [
          FilledButton.icon(
            onPressed: () => _add(context, ref, managers: managers),
            icon: const Icon(Icons.person_add_alt_1, size: 18),
            label: Text(managers ? 'Add staff' : 'Add employee'),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: switch (staff) {
        AsyncData(:final value) => RefreshIndicator(
          onRefresh: () => ref.refresh(staffProvider.future),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Employees sell at the till. Turn on Inventory for those who help with stock taking: '
                        'they can scan and count stock while stock capture is on, and see nothing else.'
                        '${managers ? ' Managers can do everything except add other managers.' : ''}',
                        style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                      ),
                      if (value.invites.isNotEmpty) ...[
                        const SizedBox(height: 24),
                        const SectionLabel('Join codes not used yet'),
                        const SizedBox(height: 8),
                        Card(
                          child: Column(
                            children: [
                              for (final (n, i) in value.invites.indexed) ...[
                                if (n > 0) const Divider(),
                                ListTile(
                                  leading: const Icon(Icons.key_outlined),
                                  title: Text('••••-${i.hint}'),
                                  subtitle: Text(
                                    '${i.role == Role.manager ? 'Manager' : (i.inventoryAccess ? 'Till and Inventory' : 'Till only')} · '
                                    'works until ${formatDate(i.expiresAt)}',
                                  ),
                                  trailing: TextButton(
                                    onPressed: () => _cancelInvite(context, ref, i),
                                    child: const Text('Cancel'),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 24),
                      const SectionLabel('People'),
                      const SizedBox(height: 8),
                      Card(
                        child: Column(
                          children: [
                            for (final (n, u) in value.staff.indexed) ...[
                              if (n > 0) const Divider(),
                              _StaffTile(
                                user: u,
                                canChange: me != null && u.id != me.id && canManage(me.role, u.role),
                                onInventory: (v) => _update(context, ref, u, inventoryAccess: v),
                                onScan: (v) => _update(context, ref, u, canScan: v),
                                onDisable: () => _disable(context, ref, u),
                                onEnable: () => _update(context, ref, u, active: true),
                                onResetPassword: () => _resetPassword(context, u),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        AsyncError(:final error) => EmptyState(
          icon: Icons.error_outline,
          title: 'Couldn’t load staff',
          message: error is ApiException ? error.message : '$error',
          action: OutlinedButton(onPressed: () => ref.invalidate(staffProvider), child: const Text('Try again')),
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

class _StaffTile extends StatelessWidget {
  const _StaffTile({
    required this.user,
    required this.canChange,
    required this.onInventory,
    required this.onScan,
    required this.onDisable,
    required this.onEnable,
    required this.onResetPassword,
  });

  final User user;
  final bool canChange;
  final ValueChanged<bool> onInventory;
  final ValueChanged<bool> onScan;
  final VoidCallback onDisable;
  final VoidCallback onEnable;
  final VoidCallback onResetPassword;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final employee = user.isEmployee;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
      child: Row(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: theme.colorScheme.primaryContainer,
            child: Text(
              initials(user.name),
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: theme.colorScheme.onPrimaryContainer),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(user.name, style: theme.textTheme.titleSmall, overflow: TextOverflow.ellipsis),
                    ),
                    if (!user.active) ...[const SizedBox(width: 8), const StatusPill('Disabled')],
                  ],
                ),
                Text(
                  '${user.role.label} · ${user.email}',
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (employee && user.active && canChange) ...[
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Switch(value: user.inventoryAccess, onChanged: onInventory),
                Text('Inventory', style: theme.textTheme.labelSmall?.copyWith(color: muted)),
              ],
            ),
          ],
          if (user.active && canChange) ...[
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Switch(value: user.canScan, onChanged: onScan),
                Text('Scan', style: theme.textTheme.labelSmall?.copyWith(color: muted)),
              ],
            ),
          ],
          if (canChange)
            PopupMenuButton<void>(
              tooltip: 'More',
              itemBuilder: (_) => [
                PopupMenuItem(onTap: onResetPassword, child: const Text('Reset password')),
                user.active
                    ? PopupMenuItem(onTap: onDisable, child: const Text('Disable account'))
                    : PopupMenuItem(onTap: onEnable, child: const Text('Enable account')),
              ],
            )
          else
            const SizedBox(width: 48),
        ],
      ),
    );
  }
}

/// Asks who the new person is (an employee, or a manager when the owner
/// asks) and, for an employee, whether they may use Inventory too.
class _NewStaffDialog extends StatefulWidget {
  const _NewStaffDialog({required this.canAddManagers});

  final bool canAddManagers;

  @override
  State<_NewStaffDialog> createState() => _NewStaffDialogState();
}

class _NewStaffDialogState extends State<_NewStaffDialog> {
  var _role = Role.cashier;
  bool _inventory = false;

  @override
  Widget build(BuildContext context) {
    final manager = _role == Role.manager;
    return AlertDialog(
      title: Text(widget.canAddManagers ? 'Add staff' : 'Add an employee'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'You’ll get a join code to give them. They enter it in NK Flow POS or Inventory to make their own '
              'account.',
            ),
            if (widget.canAddManagers) ...[
              const SizedBox(height: 16),
              SegmentedButton<Role>(
                segments: const [
                  ButtonSegment(value: Role.cashier, label: Text('Employee'), icon: Icon(Icons.point_of_sale_outlined)),
                  ButtonSegment(
                    value: Role.manager,
                    label: Text('Manager'),
                    icon: Icon(Icons.manage_accounts_outlined),
                  ),
                ],
                selected: {_role},
                onSelectionChanged: (s) => setState(() => _role = s.first),
              ),
            ],
            const SizedBox(height: 12),
            if (manager)
              const Text(
                'Managers see the dashboard, insights and products, manage stock, and add employees. '
                'Only you can add or disable managers.',
              )
            else
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _inventory,
                onChanged: (v) => setState(() => _inventory = v),
                title: const Text('Can help with stock taking'),
                subtitle: const Text(
                  'Every employee sells at the till. This also lets them scan and count stock in Inventory while '
                  'stock capture is on. You can change it later.',
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(context, (role: _role, inventory: !manager && _inventory)),
          child: const Text('Get join code'),
        ),
      ],
    );
  }
}

/// A new password for someone who forgot theirs. They're signed out
/// everywhere and sign in again with it.
class _ResetPasswordDialog extends ConsumerStatefulWidget {
  const _ResetPasswordDialog({required this.user});

  final User user;

  @override
  ConsumerState<_ResetPasswordDialog> createState() => _ResetPasswordDialogState();
}

class _ResetPasswordDialogState extends ConsumerState<_ResetPasswordDialog> {
  final _new = TextEditingController();
  final _again = TextEditingController();
  var _busy = false;
  String? _newError;
  String? _againError;
  String? _error;

  @override
  void dispose() {
    _new.dispose();
    _again.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _newError = _new.text.length < minPasswordLength ? 'Use at least $minPasswordLength characters' : null;
      _againError = _again.text != _new.text ? 'The passwords don’t match' : null;
      _error = null;
    });
    if (_newError != null || _againError != null) return;
    final navigator = Navigator.of(context);
    setState(() => _busy = true);
    try {
      await ref.read(staffApiProvider).resetPassword(widget.user.id, _new.text);
      navigator.pop(true);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    icon: const Icon(Icons.lock_reset, size: 32),
    title: Text('Reset ${widget.user.name}’s password'),
    content: SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'For someone who forgot their password. They’ll be signed out of the till and Inventory, and sign in '
            'again with the new one. Tell it to them in person.',
          ),
          const SizedBox(height: 16),
          PasswordField(
            controller: _new,
            label: 'New password',
            hint: 'At least $minPasswordLength characters',
            errorText: _newError,
            newPassword: true,
            autofocus: true,
          ),
          const SizedBox(height: 16),
          PasswordField(
            controller: _again,
            label: 'New password again',
            errorText: _againError,
            newPassword: true,
            onSubmitted: (_) {
              if (!_busy) _save();
            },
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Reset password')),
    ],
  );
}

class _CodeDialog extends StatelessWidget {
  const _CodeDialog({required this.code, required this.invite});

  final String code;
  final StaffInvite invite;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      icon: const Icon(Icons.key_rounded, size: 36),
      title: const Text('Join code'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SelectableText(
            code,
            style: theme.textTheme.headlineMedium?.copyWith(letterSpacing: 3, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          Text(
            'Give this to the ${invite.role == Role.manager ? 'new manager' : 'employee'}. On the sign-in screen '
            'they tap “New staff? Join with a code”. '
            'It works once, until ${formatDate(invite.expiresAt)}, and won’t be shown again.',
            textAlign: TextAlign.center,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: code));
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Join code copied')));
          },
          child: const Text('Copy'),
        ),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
      ],
    );
  }
}
