import 'package:flutter/material.dart';

/// The NK Flow mark, as on the app icons: an N and a K sharing a stem, the
/// K's arm rising into an arrow, white on a rounded teal tile.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 36, this.color, this.markColor});

  final double size;

  /// A flat tile colour instead of the brand gradient.
  final Color? color;
  final Color? markColor;

  static const _teal = [Color(0xFF14B8A6), Color(0xFF0F5F59)];

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'NK Flow',
      image: true,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          gradient: color == null
              ? const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: _teal)
              : null,
          borderRadius: BorderRadius.circular(size * 116 / 512),
        ),
        child: CustomPaint(painter: _MarkPainter(markColor ?? Colors.white)),
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.color);

  final Color color;

  // On a 512 grid, the same as scripts/make-icons.py.
  static const _paths = [
    [Offset(128, 372), Offset(128, 140), Offset(248, 372), Offset(248, 140)],
    [Offset(248, 270), Offset(372, 146)],
    [Offset(300, 140), Offset(378, 140), Offset(378, 218)],
    [Offset(298, 228), Offset(384, 372)],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 512;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 46 * k
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final points in _paths) {
      final path = Path()..moveTo(points.first.dx * k, points.first.dy * k);
      for (final p in points.skip(1)) {
        path.lineTo(p.dx * k, p.dy * k);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.color != color;
}

/// Title row at the top of a page, with an optional subtitle and actions.
class PageHeader extends StatelessWidget {
  const PageHeader({super.key, required this.title, this.subtitle, this.actions = const []});

  final String title;
  final String? subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Wrap(
      spacing: 16,
      runSpacing: 12,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.end,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: theme.textTheme.headlineSmall),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(subtitle!, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ],
          ],
        ),
        if (actions.isNotEmpty) Wrap(spacing: 8, runSpacing: 8, children: actions),
      ],
    );
  }
}

/// A KPI tile: muted label, large value, optional caption.
class StatCard extends StatelessWidget {
  const StatCard({super.key, required this.label, required this.value, required this.icon, this.caption});

  final String label;
  final String value;
  final IconData icon;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(label, style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant)),
                ),
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: BorderRadius.circular(8)),
                  child: Icon(icon, size: 16, color: scheme.onPrimaryContainer),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              value,
              style: theme.textTheme.headlineSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
            ),
            if (caption != null) ...[const SizedBox(height: 2), Text(caption!, style: muted)],
          ],
        ),
      ),
    );
  }
}

/// Lays out [StatCard]s in an even grid: up to 4, 2 or 1 per row depending on
/// width (never more per row than there are cards).
class StatGrid extends StatelessWidget {
  const StatGrid({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final perRow = (c.maxWidth >= 840 ? 4 : (c.maxWidth >= 300 ? 2 : 1)).clamp(1, children.length.clamp(1, 4));
        const gap = 12.0;
        final w = (c.maxWidth - gap * (perRow - 1)) / perRow;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [for (final child in children) SizedBox(width: w, child: child)],
        );
      },
    );
  }
}

/// Centered icon, title, message and optional action for empty or error states.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.message, this.action});

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: scheme.surfaceContainer, shape: BoxShape.circle),
                child: Icon(icon, size: 28, color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              Text(title, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
              if (message != null) ...[
                const SizedBox(height: 6),
                Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
              if (action != null) ...[const SizedBox(height: 20), action!],
            ],
          ),
        ),
      ),
    );
  }
}

enum PillTone { neutral, success, warning, danger }

/// Small rounded status label, e.g. "Active" or "No barcode".
class StatusPill extends StatelessWidget {
  const StatusPill(this.label, {super.key, this.tone = PillTone.neutral});

  final String label;
  final PillTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final (Color fg, Color bg) = switch (tone) {
      PillTone.neutral => (theme.colorScheme.onSurfaceVariant, theme.colorScheme.surfaceContainer),
      PillTone.success =>
        dark ? (const Color(0xFF75E0A7), const Color(0xFF053321)) : (const Color(0xFF067647), const Color(0xFFDCFAE6)),
      PillTone.warning =>
        dark ? (const Color(0xFFFEC84B), const Color(0xFF4E1D09)) : (const Color(0xFFB54708), const Color(0xFFFEF0C7)),
      PillTone.danger =>
        dark ? (const Color(0xFFFDA29B), const Color(0xFF55160C)) : (const Color(0xFFB42318), const Color(0xFFFEE4E2)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(color: fg, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// Muted uppercase label used above groups of content.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text.toUpperCase(),
      style: theme.textTheme.labelSmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
        letterSpacing: 0.8,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

/// Scrollable page content, centered with comfortable gutters and a max width.
class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.children, this.maxWidth = 1200});

  final List<Widget> children;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final gutter = c.maxWidth >= 900 ? 32.0 : 16.0;
        final side = c.maxWidth - maxWidth > 2 * gutter ? (c.maxWidth - maxWidth) / 2 : gutter;
        return ListView(padding: EdgeInsets.fromLTRB(side, gutter, side, gutter + 16), children: children);
      },
    );
  }
}
