import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/server_address.dart';
import '../barcode/camera_scanner.dart';

/// "Shop server: 192.168.1.20:8080 · Change" on the sign-in screen of phones
/// and PCs, which aren't opened from the shop's server.
class ServerPicker extends ConsumerWidget {
  const ServerPicker({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final url = ref.watch(serverAddressProvider);
    final shown = url.replaceFirst(RegExp('^https?://'), '');
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(Icons.dns_outlined, size: 18, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: 'Shop server  ', style: theme.textTheme.bodySmall),
                  TextSpan(text: shown, style: theme.textTheme.bodyMedium),
                ],
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextButton(onPressed: () => showServerDialog(context), child: const Text('Change')),
        ],
      ),
    );
  }
}

/// Asks for the shop server's address, or scans it from the QR code on the
/// shop's computer, and checks it answers before using it.
Future<void> showServerDialog(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _ServerDialog());

class _ServerDialog extends ConsumerStatefulWidget {
  const _ServerDialog();

  @override
  ConsumerState<_ServerDialog> createState() => _ServerDialogState();
}

class _ServerDialogState extends ConsumerState<_ServerDialog> {
  late final _address = TextEditingController(
    text: ref.read(serverAddressProvider).replaceFirst(RegExp('^https?://'), ''),
  );
  var _busy = false;
  String? _error;

  bool get _canScan =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _connect([String? value]) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(serverAddressProvider.notifier).change(value ?? _address.text);
      if (mounted) Navigator.of(context).pop();
    } on ServerAddressException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scan() async {
    final code = await scanQrWithCamera(context, title: 'Scan the code on the shop’s computer');
    if (code == null || !mounted) return;
    _address.text = code;
    await _connect(code);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Shop server'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'On the shop’s computer, open Dukaflow Inventory and choose “Connect a phone”. '
              '${_canScan ? 'Scan the code shown there, or type' : 'Type'} the address it shows.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _address,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'Address',
                hintText: '192.168.1.20:8080',
                errorText: _error,
                errorMaxLines: 4,
              ),
              onSubmitted: (_) => _connect(),
            ),
            if (_canScan) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _busy ? null : _scan,
                icon: const Icon(Icons.qr_code_scanner, size: 18),
                label: const Text('Scan the code'),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          onPressed: _busy ? null : () => _connect(),
          child: _busy
              ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Connect'),
        ),
      ],
    );
  }
}
