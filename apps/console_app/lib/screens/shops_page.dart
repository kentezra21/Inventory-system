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
          final list = all
              .where((s) => q.isEmpty || '${s.name} ${s.contact} ${s.business?.name ?? ''}'.toLowerCase().contains(q))
              .toList();
          // An owner's shops are shown together under their business.
          final groups = <String, List<Installation>>{};
          final alone = <Installation>[];
          for (final s in list) {
            if (s.business == null) {
              alone.add(s);
            } else {
              groups.putIfAbsent(s.business!.id, () => []).add(s);
            }
          }
          final businesses = groups.values.toList()
            ..sort((a, b) => a.first.business!.name.toLowerCase().compareTo(b.first.business!.name.toLowerCase()));
          var n = 0;
          Widget card(Installation s, {bool indent = false}) => FadeSlideIn(
            index: n++,
            child: Padding(
              padding: EdgeInsets.only(bottom: 10, left: indent ? 20 : 0),
              child: _ShopCard(s),
            ),
          );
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
              else ...[
                for (final shops in businesses) ...[
                  _BusinessHeader(business: shops.first.business!, shops: shops),
                  for (final s in shops) card(s, indent: true),
                  const SizedBox(height: 8),
                ],
                if (businesses.isNotEmpty && alone.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                    child: Text('Single shops', style: Theme.of(context).textTheme.titleSmall),
                  ),
                for (final s in alone) card(s),
              ],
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

/// The heading over one owner's shops, with a quick way to add another.
class _BusinessHeader extends ConsumerWidget {
  const _BusinessHeader({required this.business, required this.shops});

  final ShopBusiness business;
  final List<Installation> shops;

  Future<void> _rename(BuildContext context, WidgetRef ref) async {
    final name = TextEditingController(text: business.name);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Rename business'),
        content: TextField(
          controller: name,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Business name'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok != true || name.text.trim().isEmpty || !context.mounted) return;
    try {
      await ref.read(consoleApiProvider).renameBusiness(business.id, name.text.trim());
      refreshAll(ref);
    } on ApiException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final up = shops.where((s) => s.status == ShopStatus.up).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 0, 8),
      child: Row(
        children: [
          Icon(Icons.business_outlined, size: 20, color: theme.colorScheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: business.name, style: theme.textTheme.titleMedium),
                  TextSpan(
                    text: '   ${shops.length} shops · $up up',
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            tooltip: 'Rename business',
            onPressed: () => _rename(context, ref),
            icon: const Icon(Icons.edit_outlined, size: 18),
          ),
          TextButton.icon(
            onPressed: () => showAddShop(context, business: business.name),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add shop here'),
          ),
        ],
      ),
    );
  }
}

/// The business a shop belongs to: type an existing name to add the shop to
/// it (names are suggested), a new name to start one, or leave it empty.
class BusinessField extends ConsumerStatefulWidget {
  const BusinessField({super.key, required this.controller});

  final TextEditingController controller;

  @override
  ConsumerState<BusinessField> createState() => _BusinessFieldState();
}

class _BusinessFieldState extends ConsumerState<BusinessField> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final names = {
      for (final s in ref.watch(shopsProvider).value ?? const <Installation>[])
        if (s.business != null) s.business!.name,
    }.toList()..sort();
    return RawAutocomplete<String>(
      textEditingController: widget.controller,
      focusNode: _focus,
      optionsBuilder: (v) {
        final q = v.text.trim().toLowerCase();
        return names.where((n) => n.toLowerCase().contains(q) && n.toLowerCase() != q);
      },
      fieldViewBuilder: (context, controller, focus, onSubmit) => TextField(
        controller: controller,
        focusNode: focus,
        decoration: const InputDecoration(
          labelText: 'Business (optional)',
          hintText: 'Owner’s business, for owners with several shops',
          helperText: 'Shops with the same business are grouped together.',
        ),
      ),
      optionsViewBuilder: (context, onSelected, options) => Align(
        alignment: Alignment.topLeft,
        child: Material(
          elevation: 4,
          borderRadius: BorderRadius.circular(8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 200, maxWidth: 400),
            child: ListView(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              children: [
                for (final o in options)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.business_outlined, size: 18),
                    title: Text(o),
                    onTap: () => onSelected(o),
                  ),
              ],
            ),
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
            'Add each client’s shop here. You’ll get a sign-up code for the shop’s owner to enter in the app; '
            'from then on the shop reports in every minute.',
            textAlign: TextAlign.center,
          ),
        ],
      ),
    ),
  );
}

/// Asks for a name, registers the shop and shows its sign-up code once.
/// [business] starts it under an owner's business.
Future<void> showAddShop(BuildContext context, {String business = ''}) => showDialog<void>(
  context: context,
  builder: (_) => _AddShopDialog(business: business),
);

class _AddShopDialog extends ConsumerStatefulWidget {
  const _AddShopDialog({this.business = ''});

  final String business;

  @override
  ConsumerState<_AddShopDialog> createState() => _AddShopDialogState();
}

class _AddShopDialogState extends ConsumerState<_AddShopDialog> {
  final _name = TextEditingController();
  final _contact = TextEditingController();
  late final _business = TextEditingController(text: widget.business);
  var _busy = false;
  String? _error;
  NewSignupCode? _code;

  @override
  void dispose() {
    _name.dispose();
    _contact.dispose();
    _business.dispose();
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
      final (_, code) = await ref
          .read(consoleApiProvider)
          .createShop(_name.text.trim(), _contact.text.trim(), business: _business.text.trim());
      refreshAll(ref);
      if (mounted) setState(() => _code = code);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final code = _code;
    return AlertDialog(
      title: Text(code == null ? 'Add a shop' : '${_name.text.trim()} is added'),
      content: SizedBox(
        width: 460,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: code == null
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
                    const SizedBox(height: 12),
                    BusinessField(controller: _business),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                      ),
                  ],
                )
              : SignupCodeReveal(key: const ValueKey('code'), code: code, shopName: _name.text.trim()),
        ),
      ),
      actions: code == null
          ? [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
              FilledButton(onPressed: _busy ? null : _create, child: const Text('Add shop')),
            ]
          : [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done'))],
    );
  }
}

/// The page a new shop opens to download NK Flow and set up, with its code.
String signupLink(NewSignupCode code) =>
    '${ConsoleConfig.demoMode ? 'https://console.example.com' : ConsoleConfig.publicUrl}/get?code=${code.code}';

/// The message to send a shop's owner with their sign-up code.
String signupMessage(String shopName, NewSignupCode code) =>
    'Welcome to NK Flow! Your sign-up code for $shopName is ${code.code}\n'
    'Download NK Flow and follow the steps here: ${signupLink(code)}\n'
    'The code works once, until ${day(code.expiresAt.toLocal())}.';

/// Shows a new sign-up code, once, with how the shop uses it.
class SignupCodeReveal extends StatelessWidget {
  const SignupCodeReveal({super.key, required this.code, required this.shopName});

  final NewSignupCode code;
  final String shopName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    void copy(String text, String what) {
      Clipboard.setData(ClipboardData(text: text));
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('$what copied')));
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Send this sign-up code to the shop’s owner.', style: theme.textTheme.bodyMedium),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
          decoration: BoxDecoration(color: theme.colorScheme.primaryContainer, borderRadius: BorderRadius.circular(12)),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SelectableText(
              code.code,
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineMedium?.copyWith(
                color: theme.colorScheme.onPrimaryContainer,
                fontWeight: FontWeight.w700,
                letterSpacing: 3,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Works once, until ${day(code.expiresAt.toLocal())}. It won’t be shown again; you can make a new one any time.',
          style: muted,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            FilledButton.tonalIcon(
              onPressed: () => copy(code.code, 'Code'),
              icon: const Icon(Icons.copy, size: 18),
              label: const Text('Copy code'),
            ),
            OutlinedButton.icon(
              onPressed: () => copy(signupMessage(shopName, code), 'Message'),
              icon: const Icon(Icons.chat_outlined, size: 18),
              label: const Text('Copy message for WhatsApp'),
            ),
            OutlinedButton.icon(
              onPressed: () => copy(signupLink(code), 'Link'),
              icon: const Icon(Icons.link, size: 18),
              label: const Text('Copy download link'),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Text('At the shop', style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        for (final (i, step) in [
          'Open the download link and install NK Flow on the shop’s computer.',
          'Sign in to the Inventory app as the owner.',
          'Enter the code under “Activate NK Flow”. The shop shows as up here within a minute.',
        ].indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text('${i + 1}. $step', style: theme.textTheme.bodySmall),
          ),
      ],
    );
  }
}

/// Shows a token with a copy button and where it goes, for connecting a
/// shop's server by hand. It is shown once.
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
