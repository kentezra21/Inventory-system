import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/server_address.dart';
import '../auth/saved_shops.dart';
import 'server_picker.dart';

/// Switches the app to another saved shop. Its own session comes back with
/// it, so whoever signed in there before is still signed in.
Future<void> switchShop(WidgetRef ref, String url) => ref.read(serverAddressProvider.notifier).switchTo(url);

/// The shop the app is on, with a menu to switch to another of the owner's
/// shops or add one. Shown only on phones and PCs set up with a server
/// address; web apps opened from a shop's server belong to that shop.
class ShopSwitcher extends ConsumerStatefulWidget {
  const ShopSwitcher({super.key, this.onSwitched, this.dense = false});

  /// Called after switching, e.g. to go back to the home page.
  final VoidCallback? onSwitched;

  /// Icon only, for narrow app bars.
  final bool dense;

  @override
  ConsumerState<ShopSwitcher> createState() => _ShopSwitcherState();
}

class _ShopSwitcherState extends ConsumerState<ShopSwitcher> {
  static const _add = '+add';

  @override
  void initState() {
    super.initState();
    if (ServerAddress.changeable) {
      // The shop may have been renamed, or activated, since it was saved.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(savedShopsProvider.notifier).refreshName(ref.read(serverAddressProvider));
      });
    }
  }

  Future<void> _selected(String value) async {
    if (value == _add) {
      await showServerDialog(context);
    } else if (value != ref.read(serverAddressProvider)) {
      await switchShop(ref, value);
    } else {
      return;
    }
    widget.onSwitched?.call();
  }

  @override
  Widget build(BuildContext context) {
    if (!ServerAddress.changeable) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final shops = ref.watch(savedShopsProvider);
    final current = ref.watch(currentShopProvider);
    final url = ref.watch(serverAddressProvider);
    final label = current?.label ?? url.replaceFirst(RegExp('^https?://'), '');
    return PopupMenuButton<String>(
      tooltip: 'Switch shop',
      onSelected: _selected,
      itemBuilder: (_) => [
        for (final s in shops)
          CheckedPopupMenuItem(
            value: s.url,
            checked: s.url == url,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(s.label, overflow: TextOverflow.ellipsis),
                if (s.name.isNotEmpty)
                  Text(
                    s.address,
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
        if (shops.isNotEmpty) const PopupMenuDivider(),
        const PopupMenuItem(
          value: _add,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.add_business_outlined),
            title: Text('Add a shop'),
          ),
        ),
      ],
      child: widget.dense
          ? const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.storefront_outlined))
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.storefront_outlined, size: 18, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(label, style: theme.textTheme.labelLarge, overflow: TextOverflow.ellipsis),
                  ),
                  const Icon(Icons.arrow_drop_down, size: 20),
                ],
              ),
            ),
    );
  }
}

/// On the sign-in screen: the other shops saved on this device, to go back
/// to one (still signed in) or forget it.
class SavedShopChips extends ConsumerWidget {
  const SavedShopChips({super.key});

  Future<void> _forget(BuildContext context, WidgetRef ref, SavedShop s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Remove ${s.label}?'),
        content: const Text('This device forgets the shop and signs out of it. You can add it again any time.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok == true) await ref.read(savedShopsProvider.notifier).forget(s.url);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ServerAddress.changeable) return const SizedBox.shrink();
    final url = ref.watch(serverAddressProvider);
    final others = [
      for (final s in ref.watch(savedShopsProvider))
        if (s.url != url) s,
    ];
    if (others.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Your other shops', style: theme.textTheme.labelLarge),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in others)
                InputChip(
                  avatar: const Icon(Icons.storefront_outlined, size: 18),
                  label: Text(s.label),
                  tooltip: 'Go to ${s.label}',
                  onPressed: () => switchShop(ref, s.url),
                  onDeleted: () => _forget(context, ref, s),
                  deleteButtonTooltipMessage: 'Remove ${s.label}',
                ),
            ],
          ),
        ],
      ),
    );
  }
}
