import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../about/about.dart';
import '../api/api_exception.dart';
import '../auth/providers.dart';
import '../models/user.dart';
import 'license.dart';

/// Amber used for "pay more" and grace-period accents.
Color _amber(BuildContext c) =>
    Theme.of(c).brightness == Brightness.dark ? const Color(0xFFFDB022) : const Color(0xFFB54708);

/// Re-checks the shop's license every few minutes and when the app comes
/// back to the foreground, so a payment or a lock shows up without a restart.
/// Put it once near the root of the app.
class LicenseKeeper extends ConsumerStatefulWidget {
  const LicenseKeeper({super.key, required this.child, this.every = const Duration(minutes: 5)});

  final Widget child;
  final Duration every;

  @override
  ConsumerState<LicenseKeeper> createState() => _LicenseKeeperState();
}

class _LicenseKeeperState extends ConsumerState<LicenseKeeper> {
  Timer? _timer;
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(widget.every, (_) => _refresh());
    _lifecycle = AppLifecycleListener(onResume: _refresh);
  }

  void _refresh() {
    if (ref.read(authControllerProvider).value != null) ref.read(licenseProvider.notifier).refresh();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// "Contact support to upgrade": what a locked feature opens.
Future<void> showContactSupport(BuildContext context, LicenseInfo license, {String? feature}) {
  final theme = Theme.of(context);
  final what = feature == null ? null : license.label(feature);
  return showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      icon: Icon(Icons.support_agent_rounded, color: theme.colorScheme.primary, size: 36),
      title: const Text('Contact support to upgrade'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            what == null
                ? 'Upgrade to NK Flow Pro for charts, more scanning devices and more.'
                : '$what is part of NK Flow Pro.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: SelectableText(
              license.support.isEmpty ? 'Call or WhatsApp $supportPhones' : license.support,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.onPrimaryContainer),
            ),
          ),
        ],
      ),
      actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
    ),
  );
}

/// A small "Pay more to unlock" chip; tapping it explains how to upgrade.
class UpgradeChip extends ConsumerWidget {
  const UpgradeChip({super.key, this.feature, this.label = 'Pay more to unlock'});

  /// The locked feature, named in the explanation; null for the plan in general.
  final String? feature;
  final String label;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colour = _amber(context);
    return ActionChip(
      avatar: Icon(Icons.lock_outline_rounded, size: 16, color: colour),
      label: Text(
        label,
        style: TextStyle(color: colour, fontWeight: FontWeight.w600),
      ),
      side: BorderSide(color: colour.withValues(alpha: 0.4)),
      backgroundColor: colour.withValues(alpha: 0.08),
      visualDensity: VisualDensity.compact,
      onPressed: () => showContactSupport(context, ref.read(licenseInfoProvider), feature: feature),
    );
  }
}

/// Shows [child] when the plan includes [feature]; otherwise a greyed copy
/// with "Pay more to unlock" over it, which explains how to upgrade.
class ProLock extends ConsumerWidget {
  const ProLock({super.key, required this.feature, required this.child, this.preview});

  final String feature;
  final Widget child;

  /// What to grey out instead of [child] (e.g. a placeholder chart); defaults
  /// to [child].
  final Widget? preview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final license = ref.watch(licenseInfoProvider);
    if (license.has(feature)) return child;
    return Semantics(
      button: true,
      label: '${license.label(feature)}: pay more to unlock',
      child: GestureDetector(
        onTap: () => showContactSupport(context, license, feature: feature),
        child: Stack(
          alignment: Alignment.center,
          children: [
            IgnorePointer(
              child: Opacity(
                opacity: 0.35,
                child: ColorFiltered(
                  colorFilter: const ColorFilter.mode(Colors.grey, BlendMode.saturation),
                  child: preview ?? child,
                ),
              ),
            ),
            UpgradeChip(feature: feature),
          ],
        ),
      ),
    );
  }
}

/// A banner while payment is overdue but the grace period hasn't ended.
class BillingBanner extends ConsumerWidget {
  const BillingBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final license = ref.watch(licenseInfoProvider);
    if (!license.inGrace) return const SizedBox.shrink();
    final colour = _amber(context);
    final days = license.daysLeft ?? 0;
    return Material(
      color: colour.withValues(alpha: 0.12),
      child: InkWell(
        onTap: () => showContactSupport(context, license),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Icon(Icons.schedule_rounded, color: colour),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Payment is overdue. The dashboard and till lock '
                  '${days <= 1 ? 'tomorrow' : 'in $days days'} unless the subscription is renewed.'
                  '${license.support.isEmpty ? '' : ' ${license.support}'}',
                  style: TextStyle(color: colour, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Covers [child] with a lock screen while the subscription is locked, and
/// shows the grace banner above it while payment is overdue.
class SubscriptionGate extends ConsumerWidget {
  const SubscriptionGate({super.key, required this.child, required this.what});

  final Widget child;

  /// "The till", "The dashboard": what is locked.
  final String what;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final license = ref.watch(licenseInfoProvider);
    if (!license.locked) {
      return Column(
        children: [
          const BillingBanner(),
          Expanded(child: child),
        ],
      );
    }
    final theme = Theme.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        // A shop not activated yet has nothing to show behind the card, and its
        // screens would only make requests the server refuses.
        if (license.billing != Billing.notActivated)
          IgnorePointer(
            child: Opacity(
              opacity: 0.25,
              child: ColorFiltered(
                colorFilter: const ColorFilter.mode(Colors.grey, BlendMode.saturation),
                child: child,
              ),
            ),
          ),
        Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: switch (license.billing) {
                    Billing.notActivated => const ActivationForm(),
                    Billing.offline => Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.cloud_off_rounded, size: 44, color: theme.colorScheme.error),
                        const SizedBox(height: 12),
                        Text('Licence needs renewing', style: theme.textTheme.titleLarge),
                        const SizedBox(height: 8),
                        Text(
                          '$what is locked: the shop’s server hasn’t reached NK Flow for a month. '
                          'Connect the server to the internet; it renews by itself. Sales already made are safe.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: () => ref.read(licenseProvider.notifier).refresh(),
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Check again'),
                        ),
                        TextButton(
                          onPressed: () => showContactSupport(context, license),
                          child: const Text('Contact support'),
                        ),
                      ],
                    ),
                    _ => Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.lock_rounded, size: 44, color: theme.colorScheme.error),
                        const SizedBox(height: 12),
                        Text(
                          license.billing == Billing.suspended ? 'Subscription paused' : 'Subscription expired',
                          style: theme.textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '$what is locked until the NK Flow subscription is renewed. '
                          'Sales already made are safe.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: () => showContactSupport(context, license),
                          icon: const Icon(Icons.support_agent_rounded),
                          label: const Text('Contact support'),
                        ),
                        TextButton(
                          onPressed: () => ref.read(licenseProvider.notifier).refresh(),
                          child: const Text('I’ve paid: check again'),
                        ),
                      ],
                    ),
                  },
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// "Activate NK Flow": the shop's owner types the sign-up code from
/// NK Flow, once, when the shop is set up (or moved to a new computer).
/// Other staff are asked to fetch the owner.
class ActivationForm extends ConsumerStatefulWidget {
  const ActivationForm({super.key});

  @override
  ConsumerState<ActivationForm> createState() => _ActivationFormState();
}

class _ActivationFormState extends ConsumerState<ActivationForm> {
  final _code = TextEditingController();
  var _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  bool get _complete => _code.text.replaceAll('-', '').length == 12;

  Future<void> _activate() async {
    if (!_complete || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(licenseApiProvider).activate(_code.text);
      await ref.read(licenseProvider.notifier).refresh();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final role = ref.watch(authControllerProvider).value?.user.role;
    final canActivate = role == Role.owner || role == Role.admin;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(Icons.key_rounded, size: 44, color: theme.colorScheme.primary),
        const SizedBox(height: 12),
        Text('Activate NK Flow', textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(
          canActivate
              ? 'Enter the sign-up code NK Flow sent you. You only do this once, when the shop is set up.'
              : 'This shop isn’t activated yet. Ask the owner to sign in here and enter the sign-up code.',
          textAlign: TextAlign.center,
        ),
        if (canActivate) ...[
          const SizedBox(height: 20),
          TextField(
            controller: _code,
            autofocus: true,
            textAlign: TextAlign.center,
            textCapitalization: TextCapitalization.characters,
            style: theme.textTheme.titleLarge?.copyWith(
              letterSpacing: 2,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
            decoration: InputDecoration(
              labelText: 'Sign-up code',
              hintText: 'XXXX-XXXX-XXXX',
              errorText: _error,
              errorMaxLines: 3,
            ),
            onChanged: (v) {
              final formatted = formatSignupCode(v);
              if (formatted != v) {
                _code.value = TextEditingValue(
                  text: formatted,
                  selection: TextSelection.collapsed(offset: formatted.length),
                );
              }
              setState(() => _error = null);
            },
            onSubmitted: (_) => _activate(),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _complete && !_busy ? _activate : null,
            child: _busy
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Activate'),
          ),
          const SizedBox(height: 8),
          Text(
            'No code, or it expired? Ask NK Flow for a new one.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ],
    );
  }
}

/// Explains why the scanner is off on this device; managers can set the
/// device up for scanning from here.
Future<void> showScanLocked(BuildContext context, WidgetRef ref) {
  final license = ref.read(licenseInfoProvider);
  final role = ref.read(authControllerProvider).value?.user.role;
  final manager = role == Role.owner || role == Role.admin || role == Role.manager;
  return showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      icon: const Icon(Icons.qr_code_scanner_rounded, size: 36),
      title: const Text('Scanning isn’t set up on this device'),
      content: Text(
        '${license.planName} allows ${license.maxDevices} scanning '
        '${license.maxDevices == 1 ? 'device' : 'devices'} '
        '(${license.devicesUsed} in use). You can still type barcodes and search by name.'
        '${manager ? ' You can also allow people to scan from the Staff page.' : ' Ask a manager to allow you to scan.'}',
      ),
      actions: [
        if (!license.isPro)
          TextButton(
            onPressed: () {
              Navigator.pop(c);
              showContactSupport(context, license);
            },
            child: const Text('Get more devices'),
          ),
        if (manager)
          FilledButton(
            onPressed: () {
              Navigator.pop(c);
              Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ScanningDevicesPage()));
            },
            child: const Text('Manage devices'),
          )
        else
          FilledButton(onPressed: () => Navigator.pop(c), child: const Text('OK')),
      ],
    ),
  );
}

/// Managers: which devices may scan and enter stock, set up this one, or
/// free a slot.
class ScanningDevicesPage extends ConsumerStatefulWidget {
  const ScanningDevicesPage({super.key});

  @override
  ConsumerState<ScanningDevicesPage> createState() => _ScanningDevicesPageState();
}

class _ScanningDevicesPageState extends ConsumerState<ScanningDevicesPage> {
  late Future<(List<CaptureDevice>, int)> _load = ref.read(licenseApiProvider).devices();
  var _busy = false;

  Future<void> _run(Future<(List<CaptureDevice>, int)> Function() fn) async {
    setState(() => _busy = true);
    try {
      final result = await fn();
      setState(() {
        _load = Future.value(result);
      });
      await ref.read(licenseProvider.notifier).refresh();
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addThis() async {
    final name = TextEditingController(text: _defaultName());
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Use this device for scanning'),
        content: TextField(
          controller: name,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Device name', hintText: 'e.g. Back office phone'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Set up')),
        ],
      ),
    );
    if (ok == true) await _run(() => ref.read(licenseApiProvider).claimThisDevice(name.text.trim()));
  }

  static String _defaultName() => switch (kIsWeb ? null : defaultTargetPlatform) {
    null => 'Web browser',
    TargetPlatform.android => 'Android phone',
    TargetPlatform.iOS => 'iPhone',
    TargetPlatform.windows => 'Windows PC',
    TargetPlatform.macOS => 'Mac',
    _ => 'This device',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final license = ref.watch(licenseInfoProvider);
    final me = ref.watch(deviceIdentityProvider).id;
    return Scaffold(
      appBar: AppBar(title: const Text('Scanning devices')),
      body: FutureBuilder(
        future: _load,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(child: Text(snap.error is ApiException ? '${snap.error}' : 'Couldn’t load devices.'));
          }
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final (devices, max) = snap.requireData;
          final full = max > 0 && (devices.length >= max || license.devicesUsed >= max);
          final thisOne = devices.any((d) => d.id == me);
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                max == 0
                    ? 'Any device can scan barcodes and enter stock.'
                    : '${license.planName} allows $max scanning ${max == 1 ? 'slot' : 'slots'}, shared by these devices and the '
                          'people you allow to scan on the Staff page (${license.devicesUsed} in use). '
                          'Only they can use the barcode scanner and enter stock. Others can still type.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              Card(
                child: Column(
                  children: [
                    if (devices.isEmpty) const ListTile(title: Text('No devices set up yet.')),
                    for (final d in devices)
                      ListTile(
                        leading: Icon(
                          d.platform == 'android' || d.platform == 'iOS'
                              ? Icons.smartphone_rounded
                              : Icons.computer_rounded,
                        ),
                        title: Text(d.id == me ? '${d.name} (this device)' : d.name),
                        subtitle: Text('Last used ${d.lastSeenAt.day}/${d.lastSeenAt.month}'),
                        trailing: IconButton(
                          tooltip: 'Remove',
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: _busy
                              ? null
                              : () => _run(() async {
                                  await ref.read(licenseApiProvider).release(d.id);
                                  return ref.read(licenseApiProvider).devices();
                                }),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (!thisOne)
                FilledButton.icon(
                  onPressed: _busy || full ? null : _addThis,
                  icon: const Icon(Icons.add_rounded),
                  label: Text(full ? 'All $max slots are in use' : 'Use this device for scanning'),
                ),
              if (full && !license.isPro) ...[
                const SizedBox(height: 8),
                const Center(child: UpgradeChip(label: 'More devices: pay more to unlock')),
              ],
            ],
          );
        },
      ),
    );
  }
}
