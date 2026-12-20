import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// The shop server's addresses on the shop's network, and its remote
/// address, which opens it from anywhere, when it has one.
final connectAddressesProvider = FutureProvider.autoDispose<({List<String> local, String? remote})>((ref) async {
  try {
    final res = await ref.watch(apiClientProvider).dio.get<Map<String, dynamic>>('/connect');
    final remote = res.data!['remote_url'] as String?;
    return (
      local: [for (final u in (res.data!['urls'] as List? ?? const [])) u as String],
      remote: remote == null || remote.isEmpty ? null : remote,
    );
  } on Exception catch (e) {
    throw e is ApiException ? e : ApiException('$e');
  }
});

/// QR codes for setting up phones and tablets on the shop's Wi-Fi: scanned
/// with the phone's camera they open the app in its browser; scanned from the
/// NK Flow app's sign-in screen they point it at this shop's server.
class ConnectPhonePage extends ConsumerStatefulWidget {
  const ConnectPhonePage({super.key});

  @override
  ConsumerState<ConnectPhonePage> createState() => _ConnectPhonePageState();
}

class _ConnectPhonePageState extends ConsumerState<ConnectPhonePage> {
  int _choice = 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final addresses = ref.watch(connectAddressesProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Connect a phone'),
        bottom: const PreferredSize(preferredSize: Size.fromHeight(1), child: Divider()),
      ),
      body: switch (addresses) {
        AsyncData(:final value) when value.local.isEmpty && value.remote == null => const EmptyState(
          icon: Icons.wifi_off_rounded,
          title: 'This computer isn’t on a network',
          message: 'Connect it to the shop’s Wi-Fi or router, then come back here.',
        ),
        AsyncData(value: (:final local, :final remote)) => PageBody(
          maxWidth: 900,
          children: [
            if (remote != null) ...[
              const SectionLabel('From anywhere'),
              const SizedBox(height: 8),
              Text(
                'For the owner’s and managers’ phones: these work on any Wi-Fi or mobile data, away from the shop, '
                'while this computer is on and online. Scan a code with the phone’s camera to open NK Flow in the '
                'browser, or in the NK Flow app tap “Change” next to Shop server on the sign-in screen and scan it.',
                style: muted,
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 24,
                runSpacing: 24,
                alignment: WrapAlignment.center,
                children: [
                  _QrCard(title: 'Inventory', icon: Icons.inventory_2_rounded, url: '$remote/inventory/'),
                  _QrCard(title: 'Till (POS)', icon: Icons.point_of_sale_rounded, url: '$remote/pos/'),
                ],
              ),
              if (local.isNotEmpty) ...[
                const SizedBox(height: 32),
                const SectionLabel('On the shop’s Wi-Fi'),
                const SizedBox(height: 8),
              ],
            ],
            if (local.isNotEmpty) ...[
              Text(
                'Connect the phone or tablet to the shop’s Wi-Fi, then scan a code with its camera to open NK Flow in '
                'the browser. In the NK Flow app, tap “Change” next to Shop server on the sign-in screen and scan '
                'either code.${remote != null ? ' Tills work best this way: they keep selling when the internet is down.' : ''}',
                style: muted,
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 24,
                runSpacing: 24,
                alignment: WrapAlignment.center,
                children: [
                  _QrCard(title: 'Till (POS)', icon: Icons.point_of_sale_rounded, url: '${local[_choice]}/pos/'),
                  _QrCard(title: 'Inventory', icon: Icons.inventory_2_rounded, url: '${local[_choice]}/inventory/'),
                ],
              ),
            ],
            if (local.length > 1) ...[
              const SizedBox(height: 24),
              const SectionLabel('This computer has more than one address'),
              const SizedBox(height: 8),
              Text(
                'If a phone can’t connect, try another one: use the address on the same network as the phone.',
                style: muted,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (i, u) in local.indexed)
                    ChoiceChip(
                      label: Text(u.replaceFirst('http://', '')),
                      selected: i == _choice,
                      onSelected: (_) => setState(() => _choice = i),
                    ),
                ],
              ),
            ],
          ],
        ),
        AsyncError(:final error) => EmptyState(
          icon: Icons.cloud_off_outlined,
          title: 'Couldn’t ask the shop server',
          message: error is ApiException ? error.message : '$error',
          action: OutlinedButton(
            onPressed: () => ref.invalidate(connectAddressesProvider),
            child: const Text('Try again'),
          ),
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

class _QrCard extends StatelessWidget {
  const _QrCard({required this.title, required this.icon, required this.url});

  final String title;
  final IconData icon;
  final String url;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 280,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 20, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  Text(title, style: theme.textTheme.titleMedium),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                child: QrImageView(
                  data: url,
                  size: 200,
                  backgroundColor: Colors.white,
                  semanticsLabel: 'QR code for $url',
                ),
              ),
              const SizedBox(height: 12),
              SelectableText(url, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
            ],
          ),
        ),
      ),
    );
  }
}
