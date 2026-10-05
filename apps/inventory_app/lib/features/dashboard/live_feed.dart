import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Today's latest sales, newest first: loaded once, then kept current from
/// the live event stream.
final liveFeedProvider = AsyncNotifierProvider.autoDispose<LiveFeed, List<LiveSale>>(LiveFeed.new);

class LiveFeed extends AsyncNotifier<List<LiveSale>> {
  static const size = 8;

  @override
  Future<List<LiveSale>> build() async {
    final sub = ref.watch(liveEventsProvider).events.listen(_onEvent);
    ref.onDispose(sub.cancel);
    final sales = await ref.read(salesApiProvider).list(DayRange.today(), limit: size);
    return [for (final s in sales) LiveSale.fromSale(s)];
  }

  void _onEvent(ServerEvent e) {
    switch (e.type) {
      case ServerEvent.saleCreated:
        final current = state.value;
        final sale = LiveSale.fromJson(e.data);
        // Offline uploads can belong to an earlier day.
        if (current == null || sale.createdAt.isBefore(DayRange.today().from)) return;
        if (current.any((s) => s.saleId == sale.saleId)) return;
        final next = [sale, ...current]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        state = AsyncData(next.take(size).toList());
      case LiveEvents.reconnected:
        // Sales may have been missed while the stream was down.
        ref.invalidateSelf();
    }
  }
}

/// "Live" while the event stream is connected; "Reconnecting…" while not.
class LiveBadge extends ConsumerWidget {
  const LiveBadge({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(liveStatusProvider);
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final (String label, Color dot, String tip) = switch (status) {
      LiveStatus.off => ('', Colors.transparent, ''),
      LiveStatus.live => (
        'Live',
        dark ? const Color(0xFF47CD89) : const Color(0xFF17B26A),
        'Sales appear here as they happen',
      ),
      LiveStatus.connecting => ('Connecting…', theme.colorScheme.outline, 'Connecting to the live feed'),
      LiveStatus.reconnecting => (
        'Reconnecting…',
        dark ? const Color(0xFFFDB022) : const Color(0xFFF79009),
        'Lost the live feed; figures refresh when it is back',
      ),
    };
    if (status == LiveStatus.off) return const SizedBox.shrink();
    return Tooltip(
      message: tip,
      child: Semantics(
        label: 'Live feed: $label',
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            border: Border.all(color: theme.colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _PulsingDot(color: dot, pulse: status == LiveStatus.live),
              const SizedBox(width: 6),
              Text(label, style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A status dot that ripples once whenever a sale comes in while live.
class _PulsingDot extends ConsumerStatefulWidget {
  const _PulsingDot({required this.color, required this.pulse});

  final Color color;
  final bool pulse;

  @override
  ConsumerState<_PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends ConsumerState<_PulsingDot> with SingleTickerProviderStateMixin {
  late final _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  StreamSubscription<ServerEvent>? _events;
  var _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void initState() {
    super.initState();
    ref.listenManual(liveEventsProvider, (_, live) {
      unawaited(_events?.cancel());
      _events = live.events.where((e) => e.type == ServerEvent.saleCreated).listen((_) {
        if (mounted && widget.pulse && !_reduceMotion) unawaited(_anim.forward(from: 0));
      });
    }, fireImmediately: true);
  }

  @override
  void dispose() {
    unawaited(_events?.cancel());
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 10,
      height: 10,
      child: AnimatedBuilder(
        animation: _anim,
        builder: (context, _) {
          final t = _anim.value;
          return Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              if (_anim.isAnimating)
                Container(
                  width: 8 + 10 * t,
                  height: 8 + 10 * t,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.color.withValues(alpha: 0.4 * (1 - t)),
                  ),
                ),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(shape: BoxShape.circle, color: widget.color),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The latest sales today, newest first. New sales slide in at the top.
class LiveFeedCard extends ConsumerWidget {
  const LiveFeedCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feed = ref.watch(liveFeedProvider);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final items = feed.value;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Live sales', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 2),
                      Text('Today’s latest receipts', style: theme.textTheme.bodySmall?.copyWith(color: muted)),
                    ],
                  ),
                ),
                const LiveBadge(),
              ],
            ),
          ),
          if (items == null)
            SizedBox(
              height: 160,
              child: Center(
                child: feed.hasError
                    ? Text(
                        feed.error is ApiException ? (feed.error! as ApiException).message : '${feed.error}',
                        style: TextStyle(color: muted),
                      )
                    : const CircularProgressIndicator(),
              ),
            )
          else if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
              child: Text('No sales yet today. They’ll appear here as they ring up.', style: TextStyle(color: muted)),
            )
          else
            for (final s in items) _FeedRow(key: ValueKey(s.saleId), sale: s),
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}

class _FeedRow extends StatelessWidget {
  const _FeedRow({super.key, required this.sale});

  final LiveSale sale;

  static String _time(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final items = sale.itemCount == 1 ? '1 item' : '${formatQty(sale.itemCount)} items';
    final who = sale.cashierName.isEmpty ? '' : ' · ${sale.cashierName}';
    // Keyed by sale, so only a row that has just arrived plays this.
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, -8 * (1 - t)), child: child),
      ),
      child: Column(
        children: [
          const Divider(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            child: Row(
              children: [
                SizedBox(
                  width: 44,
                  child: Text(
                    _time(sale.createdAt),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Receipt #${sale.receiptNo}', style: theme.textTheme.titleSmall),
                      Text(
                        '$items$who',
                        style: theme.textTheme.bodySmall?.copyWith(color: muted),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (sale.offline) ...[
                  const Tooltip(message: 'Rung up offline and synced later', child: StatusPill('Synced')),
                  const SizedBox(width: 8),
                ],
                Text(
                  formatCents(sale.totalCents),
                  style: theme.textTheme.titleSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
