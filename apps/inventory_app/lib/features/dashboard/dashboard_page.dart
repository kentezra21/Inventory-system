import 'package:flutter/material.dart';

/// Owner/manager sales dashboard. Placeholder until the `/reports/*` and
/// `/events/stream` endpoints land (phase 7 in docs/architecture.md).
class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.insights_outlined, size: 56, color: theme.colorScheme.primary),
            const SizedBox(height: 12),
            Text('Sales dashboard', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            const Text(
              'Live revenue, top products and low-stock alerts will appear here.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
