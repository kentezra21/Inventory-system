import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether stock can be entered now. Kept for the session (so a switch made
/// from a dialog isn't lost) and re-fetched before every stock entry.
final captureModeProvider = AsyncNotifierProvider<CaptureModeController, CaptureMode>(
  CaptureModeController.new,
);

class CaptureModeController extends AsyncNotifier<CaptureMode> {
  @override
  Future<CaptureMode> build() => ref.watch(inventoryApiProvider).captureMode();

  /// Managers: turn capture on for [hours] (null: until turned off), or off.
  Future<CaptureMode> set(bool on, {int? hours}) async {
    final mode = await ref.read(inventoryApiProvider).setCaptureMode(on, hours: hours);
    state = AsyncData(mode);
    return mode;
  }
}

bool _isManager(ProviderContainer c) => c.read(authControllerProvider).value?.user.role.canViewDashboard ?? false;

ProviderContainer _container(BuildContext context) => ProviderScope.containerOf(context, listen: false);

String _untilText(CaptureMode c) {
  final u = c.until;
  if (u == null) return 'until a manager turns it off';
  final hh = '${u.hour}'.padLeft(2, '0'), mm = '${u.minute}'.padLeft(2, '0');
  final today = DateTime.now();
  return u.day == today.day ? 'until $hh:$mm' : 'until ${u.day}/${u.month} $hh:$mm';
}

/// Asks how long to turn capture on for; null when cancelled.
Future<int?> _askHours(BuildContext context) => showModalBottomSheet<int?>(
  context: context,
  showDragHandle: true,
  builder: (c) => SafeArea(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const ListTile(
          title: Text('Turn on stock capture'),
          subtitle: Text('While it’s on, staff can receive deliveries, count stock and correct it.'),
        ),
        for (final (label, hours) in [
          ('For 2 hours', 2),
          ('For 4 hours', 4),
          ('For 8 hours', 8),
          ('Until I turn it off', 0),
        ])
          ListTile(
            leading: Icon(hours == 0 ? Icons.all_inclusive : Icons.timer_outlined),
            title: Text(label),
            onTap: () => Navigator.pop(c, hours),
          ),
      ],
    ),
  ),
);

/// Asks for how long, then turns capture on. True when it's on.
Future<bool> _turnOn(BuildContext context) async {
  final container = _container(context);
  final hours = await _askHours(context);
  if (hours == null) return false;
  try {
    return (await container.read(captureModeProvider.notifier).set(true, hours: hours == 0 ? null : hours)).on;
  } on ApiException catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    return false;
  }
}

/// Checks capture mode before a stock entry. Returns true when it's on;
/// otherwise explains, and lets a manager turn it on there and then.
Future<bool> ensureCapture(BuildContext context) async {
  final container = _container(context);
  CaptureMode mode;
  try {
    mode = await container.refresh(captureModeProvider.future);
  } on ApiException {
    return true; // can't tell (offline): let the server decide
  }
  if (mode.on || !context.mounted) return mode.on;
  final manager = _isManager(container);
  final turnOn = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      icon: const Icon(Icons.inventory_outlined, size: 36),
      title: const Text('Stock capture is off'),
      content: Text(
        manager
            ? 'Turn on stock capture to receive deliveries, count stock or correct it.'
            : 'Stock can only be entered while a manager has stock capture on. Ask a manager to turn it on '
                  'from the dashboard.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text(manager ? 'Cancel' : 'OK')),
        if (manager) FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Turn on')),
      ],
    ),
  );
  if (turnOn != true || !context.mounted) return false;
  return _turnOn(context);
}

/// A strip on stock screens saying whether stock can be entered.
class CaptureBanner extends ConsumerWidget {
  const CaptureBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(captureModeProvider).value;
    if (mode == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final on = mode.on;
    final colour = on ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant;
    return Material(
      color: colour.withValues(alpha: 0.08),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Icon(on ? Icons.lock_open_rounded : Icons.lock_outline_rounded, size: 18, color: colour),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                on
                    ? 'Stock capture is on ${_untilText(mode)}${mode.changedBy.isEmpty ? '' : ' · ${mode.changedBy}'}'
                    : 'Stock capture is off: stock can’t be entered${_isManager(_container(context)) ? '' : '. Ask a manager to turn it on'}.',
                style: theme.textTheme.bodySmall?.copyWith(color: colour, fontWeight: FontWeight.w600),
              ),
            ),
            if (_isManager(_container(context)))
              TextButton(
                onPressed: () => on ? ref.read(captureModeProvider.notifier).set(false) : _turnOn(context),
                child: Text(on ? 'Turn off' : 'Turn on'),
              ),
          ],
        ),
      ),
    );
  }
}

/// Dashboard card for managers: stock capture on or off, with a switch.
class CaptureModeCard extends ConsumerWidget {
  const CaptureModeCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(captureModeProvider);
    final theme = Theme.of(context);
    final on = mode.value?.on ?? false;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: on ? theme.colorScheme.primaryContainer : theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                on ? Icons.inventory_rounded : Icons.inventory_outlined,
                color: on ? theme.colorScheme.onPrimaryContainer : theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Stock capture', style: theme.textTheme.titleMedium),
                  Text(
                    mode.value == null
                        ? 'Checking…'
                        : on
                        ? 'On ${_untilText(mode.value!)}: staff can receive and count stock'
                        : 'Off: turn on for deliveries and stock taking',
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            Switch(
              value: on,
              onChanged: mode.value == null
                  ? null
                  : (v) => v ? _turnOn(context) : ref.read(captureModeProvider.notifier).set(false),
            ),
          ],
        ),
      ),
    );
  }
}
