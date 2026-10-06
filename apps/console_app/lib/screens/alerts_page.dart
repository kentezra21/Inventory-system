import 'package:core/core.dart' show ApiException;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/console_api.dart';
import '../providers.dart';
import '../ui/cards.dart';
import '../ui/motion.dart';
import 'shell.dart';

/// Where down alerts go, a test button, and the developer's account.
class AlertsPage extends ConsumerStatefulWidget {
  const AlertsPage({super.key});

  @override
  ConsumerState<AlertsPage> createState() => _AlertsPageState();
}

class _AlertsPageState extends ConsumerState<AlertsPage> {
  var _sending = false;

  Future<void> _test() async {
    setState(() => _sending = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(consoleApiProvider).testAlert();
      messenger.showSnackBar(const SnackBar(content: Text('Test alert sent. Check your phone.')));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final channel = ref.watch(alertChannelProvider);
    final session = ref.watch(sessionProvider).value;

    Widget step(int n, String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(radius: 12, child: Text('$n', style: theme.textTheme.labelMedium)),
          const SizedBox(width: 12),
          Expanded(child: Text(text)),
        ],
      ),
    );

    return ConsolePage(
      children: [
        Text('Alerts', style: theme.textTheme.headlineSmall),
        Text(
          'Your phone is notified when a shop goes down, when it comes back, and when a new shop connects.',
          style: TextStyle(color: muted),
        ),
        const SizedBox(height: 16),
        FadeSlideIn(
          child: SectionCard(
            title: 'Phone notifications',
            child: AsyncBody(
              value: channel,
              onRetry: () => ref.invalidate(alertChannelProvider),
              builder: (c) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      PulseDot(color: c.isEmpty ? StatusColors.warn(context) : StatusColors.up(context)),
                      const SizedBox(width: 6),
                      Expanded(child: Text(c.isEmpty ? 'Not set up: alerts are only written to the server log' : c)),
                    ],
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: c.isEmpty || _sending ? null : _test,
                    icon: const Icon(Icons.notifications_active_outlined, size: 18),
                    label: const Text('Send a test alert'),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        FadeSlideIn(
          index: 1,
          child: SectionCard(
            title: 'Set up alerts on your phone',
            subtitle: 'Uses ntfy: free, no account needed',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                step(1, 'Install the “ntfy” app from the Play Store or App Store.'),
                step(
                  2,
                  'In the app, subscribe to a topic with a long, hard-to-guess name, e.g. dukaflow-alerts-7f3k9q2x. '
                  'Anyone who knows the name can read the alerts.',
                ),
                step(3, 'On the console server, set CONTROL_NTFY_URL=https://ntfy.sh/<that topic> and restart it.'),
                step(4, 'Press “Send a test alert” above.'),
                const SizedBox(height: 8),
                Text(
                  'A shop counts as down after 3 minutes without a heartbeat (CONTROL_DOWN_AFTER). '
                  'Shops send one every minute.',
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        FadeSlideIn(
          index: 2,
          child: SectionCard(
            title: 'Account',
            child: Row(
              children: [
                const CircleAvatar(child: Icon(Icons.person_outline)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(session?.name ?? 'Developer', style: theme.textTheme.titleSmall),
                      Text(session?.email ?? '', style: TextStyle(color: muted)),
                    ],
                  ),
                ),
                OutlinedButton(
                  onPressed: () => ref.read(sessionProvider.notifier).signOut(),
                  child: const Text('Sign out'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
