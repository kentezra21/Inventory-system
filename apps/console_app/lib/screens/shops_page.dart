import 'package:core/core.dart' show ApiException;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api/console_api.dart';
import '../api/models.dart';
import '../providers.dart';
import '../ui/cards.dart';
import '../ui/format.dart';
import '../ui/motion.dart';
import 'plan_card.dart';
import 'shell.dart';

class ShopsPage extends ConsumerStatefulWidget {
  const ShopsPage({super.key});

  @override
  ConsumerState<ShopsPage> createState() => _ShopsPageState();
}

class _ShopsPageState extends ConsumerState<ShopsPage> {
  var _query = '';

  @override
  Widget build(BuildContext context) {
    final shops = ref.watch(shopsProvider);
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showAddShop(context),
        icon: const Icon(Icons.add),
        label: const Text('Add shop'),
      ),
      body: AsyncBody(
        value: shops,
        onRetry: () => refreshAll(ref),
        builder: (all) {
          final q = _query.toLowerCase();
          final list = all.where((s) => q.isEmpty || '${s.name} ${s.contact}'.toLowerCase().contains(q)).toList();
          return ConsolePage(
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('Shops', style: Theme.of(context).textTheme.headlineSmall),
                  Text(
                    '${all.where((s) => s.status == ShopStatus.up).length} up · '
                    '${all.where((s) => s.status == ShopStatus.down).length} down · ${all.length} total',
                    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                onChanged: (v) => setState(() => _query = v),
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search shops'),
              ),
              const SizedBox(height: 12),
              if (all.isEmpty)
                const _NoShops()
              else if (list.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: Text('No shop matches.')),
                )
              else
                for (final (i, s) in list.indexed)
                  FadeSlideIn(
                    index: i,
                    child: Padding(padding: const EdgeInsets.only(bottom: 10), child: _ShopCard(s)),
                  ),
              const SizedBox(height: 72), // room for the button
            ],
          );
        },
      ),
    );
  }
}

class _ShopCard extends StatelessWidget {
  const _ShopCard(this.shop);

  final Installation shop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final u = shop.usage;
    Widget fact(String label, String value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value, style: theme.textTheme.titleSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        Text(label, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
      ],
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.go('/shops/${shop.id}'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                shop.name,
                                style: theme.textTheme.titleMedium,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            PlanPill(shop.subscription.plan),
                          ],
                        ),
                        const SizedBox(height: 2),
                        ShopStatusLine(shop),
                        if (shop.license.billing != 'active') ...[const SizedBox(height: 4), BillingPill(shop)],
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
              if (shop.status != ShopStatus.pending) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 28,
                  runSpacing: 10,
                  children: [
                    fact('on POS now', '${u.activePos}'),
                    fact('on Inventory now', '${u.activeInventory}'),
                    fact('sales today', thousands(u.salesToday)),
                    fact('uptime 30 d', pct(shop.uptime30d)),
                    fact('errors 24 h', thousands(shop.errors24h)),
                    if (shop.version.isNotEmpty) fact('version', shop.version),
                  ],
                ),
              ] else if (shop.contact.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(shop.contact, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _NoShops extends StatelessWidget {
  const _NoShops();

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        children: [
          Icon(Icons.add_business_outlined, size: 40, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 12),
          Text('No shops yet', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          const Text(
            'Add each client’s shop here. You’ll get a token to put on their server; '
            'from then on it reports in every minute.',
            textAlign: TextAlign.center,
          ),
        ],
      ),
    ),
  );
}

/// Asks for a name, registers the shop and shows its token once.
Future<void> showAddShop(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _AddShopDialog());

class _AddShopDialog extends ConsumerStatefulWidget {
  const _AddShopDialog();

  @override
  ConsumerState<_AddShopDialog> createState() => _AddShopDialogState();
}

class _AddShopDialogState extends ConsumerState<_AddShopDialog> {
  final _name = TextEditingController();
  final _contact = TextEditingController();
  var _busy = false;
  String? _error;
  String? _token;

  @override
  void dispose() {
    _name.dispose();
    _contact.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_name.text.trim().isEmpty) {
      setState(() => _error = 'Give the shop a name.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final (_, token) = await ref.read(consoleApiProvider).createShop(_name.text.trim(), _contact.text.trim());
      refreshAll(ref);
      if (mounted) setState(() => _token = token);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final token = _token;
    return AlertDialog(
      title: Text(token == null ? 'Add a shop' : 'Connect ${_name.text.trim()}'),
      content: SizedBox(
        width: 460,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: token == null
              ? Column(
                  key: const ValueKey('form'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: _name,
                      autofocus: true,
                      decoration: const InputDecoration(labelText: 'Shop name', hintText: 'e.g. Mama Mboga Groceries'),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _contact,
                      decoration: const InputDecoration(labelText: 'Contact (optional)', hintText: 'Name and phone'),
                    ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                      ),
                  ],
                )
              : TokenReveal(key: const ValueKey('token'), token: token),
        ),
      ),
      actions: token == null
          ? [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
              FilledButton(onPressed: _busy ? null : _create, child: const Text('Add shop')),
            ]
          : [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done'))],
    );
  }
}

/// Shows a token with a copy button and where it goes. It is shown once.
class TokenReveal extends ConsumerWidget {
  const TokenReveal({super.key, required this.token});

  final String token;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final key = ref.watch(plansProvider).value?.publicKey ?? '…';
    final env = 'CONTROL_URL=https://<your-console-server>\nCONTROL_TOKEN=$token\nCONTROL_PUBLIC_KEY=$key';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Put these lines in the shop server’s .env file and restart it. '
          'Copy the token now: it won’t be shown again.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          child: SelectableText(env, style: theme.textTheme.bodySmall),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            OutlinedButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: token));
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Token copied')));
              },
              icon: const Icon(Icons.copy, size: 18),
              label: const Text('Copy token'),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => Clipboard.setData(ClipboardData(text: env)),
              child: const Text('Copy all lines'),
            ),
          ],
        ),
      ],
    );
  }
}
