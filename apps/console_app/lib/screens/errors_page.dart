import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';
import '../ui/cards.dart';
import '../ui/format.dart';
import '../ui/motion.dart';
import 'shell.dart';

/// Network failures and crashes from every shop's apps, grouped by message.
class ErrorsPage extends ConsumerStatefulWidget {
  const ErrorsPage({super.key});

  @override
  ConsumerState<ErrorsPage> createState() => _ErrorsPageState();
}

class _ErrorsPageState extends ConsumerState<ErrorsPage> {
  String? _kind;
  String? _app;
  var _days = 7;

  @override
  Widget build(BuildContext context) {
    final query = (kind: _kind, app: _app, days: _days);
    final errors = ref.watch(errorsProvider(query));
    final theme = Theme.of(context);

    Widget chip<T>(String label, T value, T selected, void Function(T) set) => ChoiceChip(
      label: Text(label),
      selected: value == selected,
      showCheckmark: false,
      onSelected: (_) => setState(() => set(value)),
    );

    return ConsolePage(
      children: [
        Text('Errors', style: theme.textTheme.headlineSmall),
        Text(
          'What went wrong in the apps, reported through each shop’s server. '
          'Repeats are counted, not listed twice.',
          style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            chip<String?>('All kinds', null, _kind, (v) => _kind = v),
            chip<String?>('Network', 'network_error', _kind, (v) => _kind = v),
            chip<String?>('Crashes', 'exception', _kind, (v) => _kind = v),
            chip<String?>('Reports', 'user_report', _kind, (v) => _kind = v),
            const SizedBox(width: 8),
            chip<String?>('Both apps', null, _app, (v) => _app = v),
            chip<String?>('POS', 'pos', _app, (v) => _app = v),
            chip<String?>('Inventory', 'inventory', _app, (v) => _app = v),
            const SizedBox(width: 8),
            chip('24 h', 1, _days, (v) => _days = v),
            chip('7 days', 7, _days, (v) => _days = v),
            chip('30 days', 30, _days, (v) => _days = v),
          ],
        ),
        const SizedBox(height: 16),
        AsyncBody(
          value: errors,
          onRetry: () => ref.invalidate(errorsProvider(query)),
          builder: (items) {
            final total = items.fold<int>(0, (a, e) => a + e.count);
            return FadeSlideIn(
              key: ValueKey(query),
              child: SectionCard(
                title: items.isEmpty ? 'Nothing to report' : '${thousands(total)} errors in ${items.length} groups',
                subtitle: 'Most frequent first',
                padded: false,
                child: items.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(32),
                        child: Center(
                          child: Column(
                            children: [
                              Icon(Icons.check_circle_outline, size: 40, color: StatusColors.up(context)),
                              const SizedBox(height: 8),
                              const Text('No errors match these filters.'),
                            ],
                          ),
                        ),
                      )
                    : Column(
                        children: [
                          for (final (i, e) in items.indexed) ...[if (i > 0) const Divider(height: 1), ErrorRow(e)],
                        ],
                      ),
              ),
            );
          },
        ),
      ],
    );
  }
}
