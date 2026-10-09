import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_exception.dart';
import '../api/pro_ops_api.dart';
import '../auth/providers.dart';
import '../license/license.dart';

/// The signed-in person's open shift, or null when clocked out.
final myShiftProvider = FutureProvider.autoDispose<Shift?>((ref) async {
  if (ref.watch(authControllerProvider).value == null) return null;
  return ref.watch(shiftsApiProvider).mine();
});

/// "Clock in", or "On shift 2h 05m" to clock out (Pro: worker hours). Hidden
/// on plans without worker hours.
class ClockButton extends ConsumerStatefulWidget {
  const ClockButton({super.key, this.compact = false});

  /// Icon only, for narrow bars.
  final bool compact;

  @override
  ConsumerState<ClockButton> createState() => _ClockButtonState();
}

class _ClockButtonState extends ConsumerState<ClockButton> {
  Timer? _tick;
  var _busy = false;

  @override
  void initState() {
    super.initState();
    // Keeps "On shift 2h 05m" current.
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _toggle(Shift? open) async {
    if (open != null) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Clock out?'),
          content: Text('You’ve been on shift for ${formatWorked(open.workedAt(DateTime.now()))}.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Clock out')),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() => _busy = true);
    try {
      final api = ref.read(shiftsApiProvider);
      final s = open == null ? await api.clockIn() : await api.clockOut();
      ref.invalidate(myShiftProvider);
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              open == null ? 'Clocked in' : 'Clocked out after ${formatWorked(s.workedAt(DateTime.now()))}',
            ),
          ),
        );
      }
    } on ApiException catch (e) {
      ref.invalidate(myShiftProvider);
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(licenseInfoProvider).has(Feature.staffHours)) return const SizedBox.shrink();
    final shift = ref.watch(myShiftProvider);
    if (!shift.hasValue) return const SizedBox.shrink();
    final open = shift.value;
    final label = open == null ? 'Clock in' : 'On shift ${formatWorked(open.workedAt(DateTime.now()))}';
    final icon = Icon(open == null ? Icons.login : Icons.timer_outlined, size: 18);
    if (widget.compact) {
      return IconButton(
        tooltip: open == null ? 'Clock in' : '$label · clock out',
        onPressed: _busy ? null : () => _toggle(open),
        icon: icon,
        color: open == null ? null : Theme.of(context).colorScheme.primary,
      );
    }
    return open == null
        ? OutlinedButton.icon(onPressed: _busy ? null : () => _toggle(open), icon: icon, label: Text(label))
        : FilledButton.tonalIcon(onPressed: _busy ? null : () => _toggle(open), icon: icon, label: Text(label));
  }
}

/// "2h 05m", or "45m" under an hour.
String formatWorked(Duration d) {
  final m = d.inMinutes;
  if (m < 60) return '${m}m';
  return '${m ~/ 60}h ${(m % 60).toString().padLeft(2, '0')}m';
}

/// Hours with one decimal: "7.5 h".
String formatHours(double seconds) => '${(seconds / 3600).toStringAsFixed(1)} h';
