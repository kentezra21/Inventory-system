import 'package:core/core.dart' show ApiException;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/console_api.dart';
import '../api/models.dart';
import '../providers.dart';
import '../ui/cards.dart';
import '../ui/format.dart';
import '../ui/motion.dart';

/// Pill for a shop's plan.
class PlanPill extends StatelessWidget {
  const PlanPill(this.plan, {super.key});

  final String plan;

  @override
  Widget build(BuildContext context) {
    final pro = plan == 'pro';
    final scheme = Theme.of(context).colorScheme;
    final colour = pro ? scheme.primary : scheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: colour.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: colour.withValues(alpha: 0.3)),
      ),
      child: Text(
        pro ? 'Pro' : 'Basic',
        style: Theme.of(context).textTheme.labelMedium?.copyWith(color: colour, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// Billing state in words, coloured: "Paid until 6 Nov", "Overdue · locks 13 Nov", "Locked".
class BillingPill extends StatelessWidget {
  const BillingPill(this.shop, {super.key});

  final Installation shop;

  @override
  Widget build(BuildContext context) {
    final l = shop.license;
    final paid = shop.subscription.paidUntil;
    final (colour, text) = switch (l.billing) {
      'suspended' => (StatusColors.down(context), 'Suspended'),
      'locked' => (StatusColors.down(context), 'Locked · unpaid'),
      'grace' => (StatusColors.warn(context), 'Overdue · locks ${l.locksOn == null ? 'soon' : day(l.locksOn!)}'),
      _ when paid == null => (StatusColors.pending(context), 'No due date'),
      _ => (StatusColors.up(context), 'Paid until ${day(paid)}'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: colour.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(99)),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(color: colour, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// The developer's controls for one shop: plan, feature switches, scanning
/// devices, due date, grace period, suspension and payments.
class PlanCard extends ConsumerStatefulWidget {
  const PlanCard({super.key, required this.detail});

  final ShopDetail detail;

  @override
  ConsumerState<PlanCard> createState() => _PlanCardState();
}

class _PlanCardState extends ConsumerState<PlanCard> {
  late Subscription _sub = widget.detail.shop.subscription;
  var _dirty = false;
  var _busy = false;

  @override
  void didUpdateWidget(PlanCard old) {
    super.didUpdateWidget(old);
    // Take the server's copy after a refresh, unless there are unsaved edits.
    if (!_dirty) _sub = widget.detail.shop.subscription;
  }

  void _edit(Subscription next) => setState(() {
    _sub = next;
    _dirty = true;
  });

  Future<void> _save() async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(consoleApiProvider).setSubscription(widget.detail.shop.id, _sub);
      setState(() => _dirty = false);
      refreshAll(ref);
      (messenger..hideCurrentSnackBar()).showSnackBar(
        const SnackBar(content: Text('Saved. The shop picks it up within a minute.')),
      );
    } on ApiException catch (e) {
      (messenger..hideCurrentSnackBar()).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _recordPayment() async {
    var months = 1;
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Record a payment'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Extends the paid period and unlocks the shop if it was locked.'),
              const SizedBox(height: 16),
              SegmentedButton<int>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 1, label: Text('1 month')),
                  ButtonSegment(value: 3, label: Text('3')),
                  ButtonSegment(value: 6, label: Text('6')),
                  ButtonSegment(value: 12, label: Text('12')),
                ],
                selected: {months},
                onSelectionChanged: (s) => set(() => months = s.single),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: note,
                decoration: const InputDecoration(labelText: 'Note (optional)', hintText: 'e.g. M-Pesa code'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Record')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final until = await ref.read(consoleApiProvider).recordPayment(widget.detail.shop.id, months, note.text.trim());
      setState(() => _dirty = false);
      refreshAll(ref);
      (messenger..hideCurrentSnackBar()).showSnackBar(SnackBar(content: Text('Paid until ${day(until)}.')));
    } on ApiException catch (e) {
      (messenger..hideCurrentSnackBar()).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _sub.paidUntil ?? now.add(const Duration(days: 30)),
      firstDate: now.subtract(const Duration(days: 365)),
      lastDate: now.add(const Duration(days: 365 * 3)),
      helpText: 'Paid until',
    );
    if (picked != null) _edit(_sub.copyWith(paidUntil: () => picked));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final catalog = ref.watch(plansProvider).value;
    final shop = widget.detail.shop;
    final defaults = catalog?.defaults[_sub.plan] ?? const <String, bool>{};
    final planDevices = catalog?.maxDevices[_sub.plan] ?? (_sub.plan == 'pro' ? 4 : 1);

    return SectionCard(
      title: 'Plan & billing',
      subtitle: 'Changes reach the shop with its next heartbeat',
      action: Wrap(spacing: 8, children: [PlanPill(shop.subscription.plan), BillingPill(shop)]),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 'basic', label: Text('Basic'), icon: Icon(Icons.storefront_outlined)),
              ButtonSegment(value: 'pro', label: Text('Pro'), icon: Icon(Icons.workspace_premium_outlined)),
            ],
            selected: {_sub.plan},
            // A new plan starts from its own defaults.
            onSelectionChanged: (s) =>
                _edit(_sub.copyWith(plan: s.single, overrides: const {}, maxDevices: () => null)),
          ),
          const SizedBox(height: 12),
          Text(
            'FEATURES',
            style: theme.textTheme.labelMedium?.copyWith(color: muted, fontWeight: FontWeight.w600),
          ),
          for (final f in catalog?.features ?? const <({String key, String label, String about})>[])
            Builder(
              builder: (context) {
                final planDefault = defaults[f.key] ?? false;
                final on = _sub.overrides[f.key] ?? planDefault;
                final custom = _sub.overrides.containsKey(f.key);
                return SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: on,
                  title: Text(f.label),
                  subtitle: Text(
                    custom ? 'Custom for this shop · plan default ${planDefault ? 'on' : 'off'}' : f.about,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onChanged: (v) {
                    final next = {..._sub.overrides};
                    if (v == planDefault) {
                      next.remove(f.key);
                    } else {
                      next[f.key] = v;
                    }
                    _edit(_sub.copyWith(overrides: next));
                  },
                );
              },
            ),
          const Divider(height: 24),
          Row(
            children: [
              const Icon(Icons.qr_code_scanner, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Scanning devices · ${shop.devicesInUse} in use', style: theme.textTheme.bodyMedium),
              ),
              DropdownButton<int?>(
                value: _sub.maxDevices,
                underline: const SizedBox.shrink(),
                items: [
                  DropdownMenuItem(value: null, child: Text('Plan default ($planDevices)')),
                  for (final n in [1, 2, 3, 4, 6, 8, 10]) DropdownMenuItem(value: n, child: Text('$n')),
                ],
                onChanged: (v) => _edit(_sub.copyWith(maxDevices: () => v)),
              ),
            ],
          ),
          const Divider(height: 24),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: _pickDate,
                icon: const Icon(Icons.event_outlined, size: 18),
                label: Text(_sub.paidUntil == null ? 'Set a due date' : 'Paid until ${day(_sub.paidUntil!)}'),
              ),
              if (_sub.paidUntil != null)
                TextButton(
                  onPressed: () => _edit(_sub.copyWith(paidUntil: () => null)),
                  child: const Text('No due date'),
                ),
              DropdownButton<int>(
                value: [0, 3, 7, 14, 30].contains(_sub.graceDays) ? _sub.graceDays : 7,
                underline: const SizedBox.shrink(),
                items: [
                  for (final n in [0, 3, 7, 14, 30])
                    DropdownMenuItem(value: n, child: Text(n == 0 ? 'No grace period' : '$n days’ grace')),
                ],
                onChanged: (v) => _edit(_sub.copyWith(graceDays: v)),
              ),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _sub.suspended,
            title: const Text('Suspend now'),
            subtitle: const Text('Locks the till and the manager dashboard at once, whatever the dates.'),
            onChanged: (v) => _edit(_sub.copyWith(suspended: v)),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: _busy ? null : _recordPayment,
                icon: const Icon(Icons.payments_outlined, size: 18),
                label: const Text('Record payment'),
              ),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: _dirty
                    ? Wrap(
                        spacing: 8,
                        children: [
                          FilledButton(onPressed: _busy ? null : _save, child: const Text('Save changes')),
                          TextButton(
                            onPressed: () => setState(() {
                              _sub = shop.subscription;
                              _dirty = false;
                            }),
                            child: const Text('Discard'),
                          ),
                        ],
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
          if (widget.detail.payments.isNotEmpty) ...[
            const Divider(height: 24),
            Text(
              'PAYMENTS',
              style: theme.textTheme.labelMedium?.copyWith(color: muted, fontWeight: FontWeight.w600),
            ),
            for (final p in widget.detail.payments.take(5))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${day(p.createdAt)} · ${p.months} month${p.months == 1 ? '' : 's'}'
                        '${p.note.isEmpty ? '' : ' · ${p.note}'}',
                      ),
                    ),
                    Text('to ${day(p.paidUntil)}', style: TextStyle(color: muted)),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}
