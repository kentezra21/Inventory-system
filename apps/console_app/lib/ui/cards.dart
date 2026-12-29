import 'package:core/core.dart' show ApiException;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/models.dart';
import 'format.dart';
import 'motion.dart';

/// A titled card section.
class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.action,
    this.padded = true,
  });

  final String title;
  final String? subtitle;
  final Widget? action;
  final Widget child;

  /// False for lists that run edge to edge.
  final bool padded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 12, 0),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.titleMedium),
                      if (subtitle != null)
                        Text(
                          subtitle!,
                          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                        ),
                    ],
                  ),
                ),
                // Room for the title on a phone: pills in the action wrap
                // onto a second line instead of running off the card.
                if (action case final a?)
                  Flexible(
                    child: Align(alignment: Alignment.centerRight, child: a),
                  ),
              ],
            ),
          ),
          Padding(
            padding: padded ? const EdgeInsets.fromLTRB(20, 16, 20, 20) : const EdgeInsets.only(top: 8),
            child: child,
          ),
        ],
      ),
    );
  }
}

/// A headline number with a label, an icon and a caption.
class KpiTile extends StatelessWidget {
  const KpiTile({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    this.caption = '',
    this.format,
    this.tone,
  });

  final String label;
  final num value;
  final IconData icon;
  final String caption;
  final String Function(num v)? format;

  /// Accent for the icon (defaults to the brand colour).
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = tone ?? theme.colorScheme.primary;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(icon, size: 18, color: accent),
                ),
              ],
            ),
            const SizedBox(height: 8),
            CountUp(
              value,
              format: format,
              style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 2),
            Text(
              caption,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// Lays tiles out 2, 3 or 6 to a row by width.
class TileGrid extends StatelessWidget {
  const TileGrid({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final perRow = c.maxWidth >= 1100 ? 6 : (c.maxWidth >= 640 ? 3 : 2);
      const gap = 12.0;
      final w = (c.maxWidth - gap * (perRow - 1)) / perRow;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final (i, child) in children.indexed)
            SizedBox(
              width: w,
              child: FadeSlideIn(index: i, child: child),
            ),
        ],
      );
    },
  );
}

/// Loading spinner, or the error with a retry button.
class AsyncBody<T> extends ConsumerWidget {
  const AsyncBody({super.key, required this.value, required this.builder, required this.onRetry});

  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Keep showing the last data while a refresh is in flight.
    if (value.hasValue) return builder(value.requireValue);
    if (value.hasError) {
      final e = value.error;
      final theme = Theme.of(context);
      final offline = e is ApiException && e.isNetworkError;
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                offline ? Icons.cloud_off_outlined : Icons.error_outline,
                size: 40,
                color: theme.colorScheme.outline,
              ),
              const SizedBox(height: 12),
              Text(
                offline ? 'Can’t reach the control plane' : 'Something went wrong',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(
                e is ApiException ? e.message : '$e',
                textAlign: TextAlign.center,
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              FilledButton.tonal(onPressed: onRetry, child: const Text('Try again')),
            ],
          ),
        ),
      );
    }
    return const Center(
      child: Padding(padding: EdgeInsets.all(48), child: CircularProgressIndicator()),
    );
  }
}

/// Status dot, label and how long it has been so.
class ShopStatusLine extends StatelessWidget {
  const ShopStatusLine(this.shop, {super.key, this.large = false});

  final Installation shop;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (colour, text) = switch (shop.status) {
      ShopStatus.up => (StatusColors.up(context), 'Up · heartbeat ${ago(shop.lastSeenAt)}'),
      ShopStatus.down => (
        StatusColors.down(context),
        'Down for ${span(DateTime.now().difference(shop.openIncident?.startedAt ?? shop.statusSince))}'
            ' · ${shop.openIncident?.reasonText ?? 'No heartbeat'}',
      ),
      ShopStatus.pending when !shop.activated => (StatusColors.pending(context), 'Waiting for sign-up'),
      ShopStatus.pending => (StatusColors.pending(context), 'Waiting for its first heartbeat'),
    };
    final copied = shop.cloneSuspectedAt != null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PulseDot(color: colour, pulse: shop.status == ShopStatus.down, size: large ? 10 : 8),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            overflow: TextOverflow.ellipsis,
            style: (large ? theme.textTheme.bodyMedium : theme.textTheme.bodySmall)?.copyWith(
              color: shop.status == ShopStatus.down ? colour : theme.colorScheme.onSurfaceVariant,
              fontWeight: shop.status == ShopStatus.down ? FontWeight.w600 : null,
            ),
          ),
        ),
        if (copied) ...[
          const SizedBox(width: 6),
          Tooltip(
            message: 'Two servers seem to be using this shop’s licence',
            child: Icon(Icons.warning_amber_rounded, size: large ? 18 : 16, color: theme.colorScheme.error),
          ),
        ],
      ],
    );
  }
}

/// Network or crash icon for an error group.
class ErrorKindIcon extends StatelessWidget {
  const ErrorKindIcon(this.group, {super.key});

  final ErrorGroup group;

  @override
  Widget build(BuildContext context) {
    final colour = group.isNetwork || group.isReport ? StatusColors.warn(context) : StatusColors.down(context);
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(color: colour.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
      child: Icon(
        group.isNetwork
            ? Icons.wifi_off_rounded
            : group.isReport
            ? Icons.flag_outlined
            : Icons.bug_report_outlined,
        size: 18,
        color: colour,
      ),
    );
  }
}

/// One error group as a list row.
class ErrorRow extends StatelessWidget {
  const ErrorRow(this.group, {super.key, this.showShop = true});

  final ErrorGroup group;
  final bool showShop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final where = group.installations > 1 ? '${group.installations} shops' : group.installationName;
    final meta = [
      group.appName,
      if (showShop && where.isNotEmpty) where,
      if (group.platforms.isNotEmpty) group.platforms.join(', '),
      'last ${ago(group.lastAt)}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ErrorKindIcon(group),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(group.message, maxLines: 3, style: theme.textTheme.bodyMedium),
                const SizedBox(height: 2),
                Text(meta, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text('×${thousands(group.count)}', style: theme.textTheme.labelMedium),
          ),
        ],
      ),
    );
  }
}

/// One outage as a list row.
class IncidentRow extends StatelessWidget {
  const IncidentRow(this.incident, {super.key, this.showShop = true, this.onTap});

  final Incident incident;
  final bool showShop;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final x = incident;
    final colour = x.open ? StatusColors.down(context) : muted;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Row(
          children: [
            PulseDot(color: x.open ? StatusColors.down(context) : StatusColors.up(context), pulse: x.open, size: 8),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    showShop ? x.installationName : x.reasonText,
                    style: theme.textTheme.titleSmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    '${showShop ? '${x.reasonText} · ' : ''}${when(x.startedAt)}',
                    style: theme.textTheme.bodySmall?.copyWith(color: muted),
                  ),
                ],
              ),
            ),
            Text(
              x.open ? 'Ongoing · ${span(x.duration)}' : span(x.duration),
              style: theme.textTheme.labelLarge?.copyWith(color: colour),
            ),
          ],
        ),
      ),
    );
  }
}
