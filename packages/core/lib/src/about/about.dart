import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/providers.dart';
import '../license/license.dart';
import '../telemetry/telemetry.dart';

/// Who NK Flow belongs to.
const ownerCompany = 'NTECK Solutions';

/// The numbers to call or WhatsApp for help and upgrades.
const supportPhones = '+260774128598 or +260967380230';

const _maxReportLength = 500;

/// Menu items every account menu shares: report an issue, and the license.
List<PopupMenuEntry<void>> helpMenuItems(BuildContext context) => [
  PopupMenuItem(
    onTap: () => showReportIssue(context),
    child: const Row(
      children: [
        Icon(Icons.flag_outlined, size: 18),
        SizedBox(width: 12),
        Flexible(child: Text('Report an issue')),
      ],
    ),
  ),
  PopupMenuItem(
    onTap: () => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const AboutPage())),
    child: const Row(
      children: [
        Icon(Icons.info_outline, size: 18),
        SizedBox(width: 12),
        Flexible(child: Text('About and license')),
      ],
    ),
  ),
];

/// Asks what went wrong and sends it to the developer, through the shop's
/// server like every other problem report. Kept and retried if offline.
Future<void> showReportIssue(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const _ReportIssueDialog(),
);

class _ReportIssueDialog extends ConsumerStatefulWidget {
  const _ReportIssueDialog();

  @override
  ConsumerState<_ReportIssueDialog> createState() => _ReportIssueDialogState();
}

class _ReportIssueDialogState extends ConsumerState<_ReportIssueDialog> {
  final _text = TextEditingController();
  var _sending = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final reporter = ref.read(telemetryProvider);
    final user = ref.read(authControllerProvider).value?.user;
    setState(() => _sending = true);
    final sent = await reporter?.reportIssue(
      user == null ? text : '$text\n— ${user.name} (${user.role.name})',
    );
    navigator.pop();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          sent == true
              ? 'Thanks, your report was sent.'
              : 'Saved. It will be sent when you’re connected to the shop’s server.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    icon: const Icon(Icons.flag_outlined, size: 32),
    title: const Text('Report an issue'),
    content: SizedBox(
      width: 420,
      child: TextField(
        controller: _text,
        autofocus: true,
        minLines: 4,
        maxLines: 8,
        maxLength: _maxReportLength - 60,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(
          hintText: 'What went wrong? What were you doing when it happened?',
          border: OutlineInputBorder(),
        ),
        onChanged: (_) => setState(() {}),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _sending ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _sending || _text.text.trim().isEmpty ? null : _send,
        child: Text(_sending ? 'Sending…' : 'Send'),
      ),
    ],
  );
}

/// The product's owner, its license terms and how to reach support.
class AboutPage extends ConsumerWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final support = ref.watch(licenseInfoProvider).support;
    final year = DateTime.now().year;
    return Scaffold(
      appBar: AppBar(title: const Text('About and license')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('NK Flow', style: theme.textTheme.headlineMedium),
                  Text(
                    'Version ${TelemetryReporter.version}',
                    style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                  ),
                  const SizedBox(height: 20),
                  Text('Ownership', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  Text(
                    'NK Flow, including its name, logo, apps, server software and documentation, belongs to '
                    '$ownerCompany. © $year $ownerCompany. All rights reserved.',
                  ),
                  const SizedBox(height: 20),
                  Text('License', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  const Text(
                    'NK Flow is licensed to your shop, not sold. Your shop may use it for its own business, on '
                    'the plan it has paid for, on the devices and people that plan allows.\n\n'
                    'You may not copy it, sell or rent it, share your sign-up code or license with another '
                    'business, remove or bypass its plan and billing limits, or take it apart or rebuild it.\n\n'
                    'The software is provided as it is. $ownerCompany may update it and may suspend a license '
                    'that is unpaid or misused. Your shop’s data stays yours.',
                  ),
                  const SizedBox(height: 20),
                  Text('Help and support', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  SelectableText(
                    support.isEmpty
                        ? 'Call or WhatsApp $supportPhones'
                        : support,
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () => showReportIssue(context),
                    icon: const Icon(Icons.flag_outlined),
                    label: const Text('Report an issue'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
