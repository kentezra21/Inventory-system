import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../stock/stock_providers.dart';

/// Which stretch of time the dashboard figures cover.
enum DashboardPeriod {
  today('Today'),
  yesterday('Yesterday'),
  week('7 days'),
  month('30 days'),
  custom('Custom');

  const DashboardPeriod(this.chip);

  /// Short label for the filter chip.
  final String chip;
}

/// The dashboard's period and location filter. The live feed ignores it:
/// it always shows what is happening right now.
class DashboardFilter {
  const DashboardFilter({this.period = DashboardPeriod.today, this.custom, this.locationId, this.now});

  final DashboardPeriod period;

  /// The chosen dates when [period] is [DashboardPeriod.custom]; whole days.
  final DayRange? custom;

  /// Null means every location.
  final String? locationId;

  /// The clock to use; fixed in tests. Null means the real time.
  final DateTime? now;

  DashboardFilter copyWith({DashboardPeriod? period, DayRange? custom, Object? locationId = _keep}) => DashboardFilter(
    period: period ?? this.period,
    custom: custom ?? this.custom,
    locationId: locationId == _keep ? this.locationId : locationId as String?,
    now: now,
  );

  static const _keep = Object();

  /// The time the figures cover. Open-ended periods end a minute from now so
  /// a sale rung up this second is counted.
  DayRange get range {
    final today = DayRange.today(now);
    return switch (period) {
      DashboardPeriod.today => today,
      DashboardPeriod.yesterday => today.previous,
      DashboardPeriod.week => DayRange(today.from.subtract(const Duration(days: 6)), today.to),
      DashboardPeriod.month => DayRange(today.from.subtract(const Duration(days: 29)), today.to),
      DashboardPeriod.custom => custom ?? today,
    };
  }

  /// Whole days in [range], at least 1.
  int get days => (range.to.difference(range.from).inHours / 24).ceil().clamp(1, 366);

  /// How many days the daily chart shows: the period, but never fewer than
  /// two weeks so a single day still has context.
  int get chartDays => days.clamp(14, 90);

  /// Whether "today" is in the range, so figures are still changing.
  bool get live => period != DashboardPeriod.yesterday && !range.to.isBefore(DayRange.today(now).from);

  /// "today", "yesterday", "the last 7 days", "1–5 Oct".
  String get label => switch (period) {
    DashboardPeriod.today => 'today',
    DashboardPeriod.yesterday => 'yesterday',
    DashboardPeriod.week => 'the last 7 days',
    DashboardPeriod.month => 'the last 30 days',
    DashboardPeriod.custom => _dates(range),
  };

  /// "Sales today", "Sales, last 7 days", "Sales, 1–5 Oct".
  String get title => switch (period) {
    DashboardPeriod.today => 'Sales today',
    DashboardPeriod.yesterday => 'Sales yesterday',
    DashboardPeriod.week => 'Sales, last 7 days',
    DashboardPeriod.month => 'Sales, last 30 days',
    DashboardPeriod.custom => 'Sales, ${_dates(range)}',
  };

  /// What the headline figure is compared with.
  String get comparison => switch (period) {
    DashboardPeriod.today => 'vs yesterday so far',
    DashboardPeriod.yesterday => 'vs the day before',
    DashboardPeriod.week => 'vs the 7 days before',
    DashboardPeriod.month => 'vs the 30 days before',
    DashboardPeriod.custom => days == 1 ? 'vs the day before' : 'vs the $days days before',
  };

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// "5 Oct" for one day, "1–5 Oct" or "28 Sep – 5 Oct" for a span.
  static String _dates(DayRange r) {
    final first = r.from;
    final last = r.to.subtract(const Duration(minutes: 1));
    if (first.year == last.year && first.month == last.month) {
      return first.day == last.day
          ? '${first.day} ${_months[first.month - 1]}'
          : '${first.day}–${last.day} ${_months[first.month - 1]}';
    }
    return '${first.day} ${_months[first.month - 1]} – ${last.day} ${_months[last.month - 1]}';
  }
}

class DashboardFilterController extends Notifier<DashboardFilter> {
  @override
  DashboardFilter build() => const DashboardFilter();

  void period(DashboardPeriod p) => state = state.copyWith(period: p);

  /// Whole days from [from] to [to] inclusive.
  void dates(DateTime from, DateTime to) {
    final start = DateTime(from.year, from.month, from.day);
    final end = DateTime(to.year, to.month, to.day).add(const Duration(days: 1));
    state = state.copyWith(period: DashboardPeriod.custom, custom: DayRange(start, end));
  }

  void location(String? id) => state = state.copyWith(locationId: id);
}

final dashboardFilterProvider = NotifierProvider<DashboardFilterController, DashboardFilter>(
  DashboardFilterController.new,
);

/// Period chips, a date picker and (with more than one location) a location
/// menu. Wraps onto two lines on phones.
class DashboardFilterBar extends ConsumerWidget {
  const DashboardFilterBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(dashboardFilterProvider);
    final controller = ref.read(dashboardFilterProvider.notifier);
    final locations = ref.watch(locationsProvider).value ?? const <Location>[];
    final theme = Theme.of(context);

    Future<void> pickDates() async {
      final now = DateTime.now();
      final picked = await showDateRangePicker(
        context: context,
        firstDate: now.subtract(const Duration(days: 366)),
        lastDate: now,
        initialDateRange: DateTimeRange(
          start: filter.range.from,
          end: filter.range.to.subtract(const Duration(minutes: 1)),
        ),
        helpText: 'Show sales between',
        saveText: 'Show',
      );
      if (picked != null) controller.dates(picked.start, picked.end);
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final p in DashboardPeriod.values.where((p) => p != DashboardPeriod.custom))
          ChoiceChip(
            label: Text(p.chip),
            selected: filter.period == p,
            showCheckmark: false,
            onSelected: (_) => controller.period(p),
          ),
        ChoiceChip(
          avatar: Icon(Icons.date_range_outlined, size: 18, color: theme.colorScheme.onSurfaceVariant),
          label: Text(filter.period == DashboardPeriod.custom ? filter.label : 'Pick dates'),
          selected: filter.period == DashboardPeriod.custom,
          showCheckmark: false,
          onSelected: (_) => pickDates(),
        ),
        if (locations.length > 1)
          PopupMenuButton<String?>(
            tooltip: 'Location',
            initialValue: filter.locationId,
            onSelected: controller.location,
            itemBuilder: (context) => [
              const PopupMenuItem<String?>(value: null, child: Text('All locations')),
              for (final l in locations) PopupMenuItem<String?>(value: l.id, child: Text(l.name)),
            ],
            child: Chip(
              avatar: Icon(Icons.storefront_outlined, size: 18, color: theme.colorScheme.onSurfaceVariant),
              label: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(locations.where((l) => l.id == filter.locationId).firstOrNull?.name ?? 'All locations'),
                  const Icon(Icons.arrow_drop_down, size: 18),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
