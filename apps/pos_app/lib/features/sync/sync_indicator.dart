import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/local_db.dart';
import '../../data/sync.dart';
import '../sale/receipt_view.dart';

/// App-bar badge: online or offline, and how many sales are waiting to
/// upload. Tapping it shows the details and a "Sync now" button.
class SyncIndicator extends ConsumerWidget {
  const SyncIndicator({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(syncProvider);
    final outbox = ref.watch(outboxProvider).value ?? const [];
    final rejected = outbox.where((s) => s.rejected).length;
    final waiting = outbox.length - rejected;
    final scheme = Theme.of(context).colorScheme;

    final (IconData icon, Color color, String label) = switch (status) {
      _ when rejected > 0 => (Icons.error_outline, scheme.error, '$rejected need attention'),
      SyncStatus(online: false) => (
        Icons.cloud_off_outlined,
        scheme.error,
        waiting > 0 ? 'Offline · $waiting to send' : 'Offline',
      ),
      SyncStatus(syncing: true) => (Icons.sync, scheme.primary, waiting > 0 ? 'Sending $waiting' : 'Syncing'),
      _ when waiting > 0 => (Icons.cloud_upload_outlined, scheme.primary, '$waiting to send'),
      _ => (Icons.cloud_done_outlined, scheme.onSurfaceVariant, 'Online'),
    };

    void open() => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => const _SyncSheet(),
    );

    if (MediaQuery.sizeOf(context).width < 600) {
      return IconButton(
        tooltip: label,
        onPressed: open,
        icon: Badge(
          isLabelVisible: outbox.isNotEmpty,
          label: Text('${outbox.length}'),
          child: Icon(icon, color: color),
        ),
      );
    }
    return TextButton.icon(
      onPressed: open,
      icon: Icon(icon, size: 18, color: color),
      label: Text(label, style: TextStyle(color: color)),
    );
  }
}

class _SyncSheet extends ConsumerWidget {
  const _SyncSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);
    final status = ref.watch(syncProvider);
    final outbox = ref.watch(outboxProvider).value ?? const <OutboxSale>[];
    final rejected = outbox.where((s) => s.rejected).toList();
    final waiting = outbox.where((s) => !s.rejected).toList();
    final user = ref.watch(authControllerProvider).value?.user;
    final others = user == null || user.role.canViewDashboard ? 0 : waiting.where((s) => s.cashierId != user.id).length;
    final last = status.lastSynced;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(status.online ? 'Connected' : 'Working offline', style: theme.textTheme.titleLarge),
                ),
                StatusPill(
                  status.online ? 'Online' : 'Offline',
                  tone: status.online ? PillTone.success : PillTone.danger,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              status.online
                  ? 'Sales upload as soon as they’re complete.'
                  : 'Keep selling: sales are saved on this till and upload when the connection is back.',
              style: muted,
            ),
            if (status.error != null && !status.online) ...[
              const SizedBox(height: 4),
              Text(status.error!, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            ],
            const SizedBox(height: 16),
            _Fact('Waiting to upload', waiting.isEmpty ? 'None' : '${waiting.length}'),
            _Fact('Last synced', last == null ? 'Not yet' : '${formatDate(last)}, ${formatTime(last)}'),
            if (others > 0) ...[
              const SizedBox(height: 8),
              Text(
                '$others of these were rung up by another cashier. They upload when that cashier '
                'or a manager signs in on this till.',
                style: muted,
              ),
            ],
            if (rejected.isNotEmpty) ...[
              const SizedBox(height: 20),
              const SectionLabel('Refused by the server'),
              const SizedBox(height: 4),
              Text(
                'These sales happened but the server wouldn’t record them. Ask a manager to check, '
                'then retry.',
                style: muted,
              ),
              const SizedBox(height: 8),
              for (final s in rejected)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.error_outline, color: scheme.error),
                  title: Text('${formatCents(s.totalCents)} · ${formatTime(s.createdAt)}'),
                  subtitle: Text(s.lastError ?? ''),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  onPressed: () => ref.read(syncProvider.notifier).retryRejected(),
                  child: const Text('Retry refused sales'),
                ),
              ),
            ],
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: status.syncing ? null : () => ref.read(syncProvider.notifier).sync(),
              icon: status.syncing
                  ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.sync),
              label: Text(status.syncing ? 'Syncing…' : 'Sync now'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ),
          Text(value, style: theme.textTheme.titleSmall),
        ],
      ),
    );
  }
}
