import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Whether to skip decorative motion: the system's "reduce motion" setting.
bool reduceMotion(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

/// Fades and lifts its child into place, [index] steps after the page opens,
/// so cards arrive one after another.
class FadeSlideIn extends StatefulWidget {
  const FadeSlideIn({super.key, required this.child, this.index = 0});

  final Widget child;
  final int index;

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  late final _curve = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);
  Timer? _delay;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c.isAnimating || _c.isCompleted || _delay != null) return;
    if (reduceMotion(context)) {
      _c.value = 1;
      return;
    }
    _delay = Timer(Duration(milliseconds: 45 * math.min(widget.index, 10)), () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _delay?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _curve,
    child: SlideTransition(
      position: Tween(begin: const Offset(0, 0.04), end: Offset.zero).animate(_curve),
      child: widget.child,
    ),
  );
}

/// A number that counts up to its value, and glides when it changes.
class CountUp extends StatelessWidget {
  const CountUp(this.value, {super.key, this.format, this.style});

  final num value;
  final String Function(num v)? format;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final fmt = format ?? (v) => v.round().toString();
    if (reduceMotion(context)) return Text(fmt(value), style: style);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: value.toDouble()),
      duration: const Duration(milliseconds: 900),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) => Text(
        fmt(value is int ? v.round() : v),
        style: (style ?? const TextStyle()).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
      ),
    );
  }
}

/// Status colours used across the console.
abstract final class StatusColors {
  static Color up(BuildContext c) =>
      Theme.of(c).brightness == Brightness.dark ? const Color(0xFF34D399) : const Color(0xFF079455);
  static Color down(BuildContext c) => Theme.of(c).colorScheme.error;
  static Color pending(BuildContext c) => Theme.of(c).colorScheme.outline;
  static Color warn(BuildContext c) =>
      Theme.of(c).brightness == Brightness.dark ? const Color(0xFFFDB022) : const Color(0xFFDC6803);
}

/// A status dot. When [pulse] is on, a ring keeps expanding from it, so a
/// shop that is down catches the eye.
class PulseDot extends StatefulWidget {
  const PulseDot({super.key, required this.color, this.pulse = false, this.size = 10});

  final Color color;
  final bool pulse;
  final double size;

  @override
  State<PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<PulseDot> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(PulseDot old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    final run = widget.pulse && !reduceMotion(context);
    if (run && !_c.isAnimating) {
      _c.repeat();
    } else if (!run && _c.isAnimating) {
      _c
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return SizedBox(
      width: s * 2.4,
      height: s * 2.4,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) => Stack(
          alignment: Alignment.center,
          children: [
            if (_c.isAnimating)
              Container(
                width: s + s * 1.4 * _c.value,
                height: s + s * 1.4 * _c.value,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.color.withValues(alpha: 0.35 * (1 - _c.value)),
                ),
              ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              width: s,
              height: s,
              decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
            ),
          ],
        ),
      ),
    );
  }
}

/// A strip of day bars coloured by uptime (green 100%, amber dips, red
/// outages, grey no data), growing in from the baseline.
class UptimeStrip extends StatelessWidget {
  const UptimeStrip({super.key, required this.days, this.height = 30, this.labels});

  /// One value per day, oldest first: 0..1, or null for no data.
  final List<double?> days;
  final double height;

  /// Tooltip per bar.
  final List<String>? labels;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Color colour(double? v) => switch (v) {
      null => scheme.outlineVariant,
      >= 0.999 => StatusColors.up(context),
      >= 0.98 => StatusColors.warn(context),
      _ => StatusColors.down(context),
    };
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: reduceMotion(context) ? 1 : 0, end: 1),
      duration: const Duration(milliseconds: 700),
      curve: Curves.easeOutCubic,
      builder: (context, t, _) => SizedBox(
        height: height,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final (i, v) in days.indexed) ...[
              if (i > 0) const SizedBox(width: 3),
              Expanded(
                child: Tooltip(
                  message: labels?[i] ?? '',
                  child: Container(
                    height: height * (v == null ? 0.45 : 1) * t,
                    decoration: BoxDecoration(color: colour(v), borderRadius: BorderRadius.circular(2)),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
