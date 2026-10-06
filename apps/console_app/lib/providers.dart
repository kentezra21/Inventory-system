import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api/console_api.dart';
import 'api/models.dart';

final overviewProvider = FutureProvider.autoDispose<Overview>((ref) => ref.watch(consoleApiProvider).overview());

final shopsProvider = FutureProvider.autoDispose<List<Installation>>(
  (ref) => ref.watch(consoleApiProvider).installations(),
);

final shopDetailProvider = FutureProvider.autoDispose.family<ShopDetail, String>(
  (ref, id) => ref.watch(consoleApiProvider).shop(id),
);

/// Filters for the errors page.
typedef ErrorQuery = ({String? kind, String? app, int days});

final errorsProvider = FutureProvider.autoDispose.family<List<ErrorGroup>, ErrorQuery>(
  (ref, q) => ref.watch(consoleApiProvider).errors(kind: q.kind, app: q.app, days: q.days),
);

final plansProvider = FutureProvider<PlanCatalog>((ref) => ref.watch(consoleApiProvider).plans());

final alertChannelProvider = FutureProvider.autoDispose<String>((ref) => ref.watch(consoleApiProvider).alertChannel());

/// When the figures were last fetched, for the "Updated … ago" label.
final lastRefreshProvider = NotifierProvider<LastRefresh, DateTime>(LastRefresh.new);

class LastRefresh extends Notifier<DateTime> {
  @override
  DateTime build() => DateTime.now();

  void now() => state = DateTime.now();
}

/// Re-fetches everything the console shows.
void refreshAll(WidgetRef ref) {
  ref
    ..invalidate(overviewProvider)
    ..invalidate(shopsProvider)
    ..invalidate(shopDetailProvider)
    ..invalidate(errorsProvider)
    ..invalidate(alertChannelProvider);
  ref.read(lastRefreshProvider.notifier).now();
}
