import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Company information: what every till prints at the top of a receipt (and
/// at the bottom), with a live preview. Owners, admins and managers; part of
/// NK Flow Pro.
class ReceiptSettingsPage extends ConsumerStatefulWidget {
  const ReceiptSettingsPage({super.key});

  @override
  ConsumerState<ReceiptSettingsPage> createState() => _ReceiptSettingsPageState();
}

class _ReceiptSettingsPageState extends ConsumerState<ReceiptSettingsPage> {
  final _shop = TextEditingController();
  final _address = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _website = TextEditingController();
  final _pin = TextEditingController();
  final _footer = TextEditingController();
  final _sample = sampleReceiptSale();
  var _loaded = false;
  var _saving = false;
  var _paper = 58;
  Object? _loadError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_shop, _address, _phone, _email, _website, _pin, _footer]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final h = await ref.read(settingsApiProvider).receipt();
      if (!mounted) return;
      _shop.text = h.shopName;
      _address.text = h.address;
      _phone.text = h.phone;
      _email.text = h.email;
      _website.text = h.website;
      _pin.text = h.taxPin;
      _footer.text = h.footer;
      setState(() => _loaded = true);
    } catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  ReceiptHeader get _header => ReceiptHeader(
    shopName: _shop.text,
    address: _address.text,
    phone: _phone.text,
    email: _email.text,
    website: _website.text,
    taxPin: _pin.text,
    footer: _footer.text,
  );

  Future<void> _save() async {
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(settingsApiProvider).saveReceipt(_header);
      ref.invalidate(receiptHeaderProvider);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Company information saved. Tills print it within a few minutes.')),
        );
      if (mounted) Navigator.of(context).maybePop();
    } on ApiException catch (e) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    Widget field(
      TextEditingController c,
      String label, {
      String? hint,
      int maxLength = 60,
      int lines = 1,
      TextInputType? keyboard,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: c,
        maxLength: maxLength,
        minLines: lines,
        maxLines: lines,
        keyboardType: lines > 1 ? TextInputType.multiline : keyboard,
        decoration: InputDecoration(labelText: label, hintText: hint, counterText: ''),
        onChanged: (_) => setState(() {}),
      ),
    );

    final form = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        field(_shop, 'Company name', hint: 'Mama Njeri Supermarket'),
        field(_address, 'Address', hint: 'Moi Avenue, Nairobi', maxLength: 200, lines: 2),
        field(_phone, 'Phone', hint: '0712 345 678', maxLength: 40, keyboard: TextInputType.phone),
        field(_email, 'Email', hint: 'hello@mamanjeri.co.ke', maxLength: 80, keyboard: TextInputType.emailAddress),
        field(_website, 'Website', hint: 'mamanjeri.co.ke', maxLength: 80, keyboard: TextInputType.url),
        field(_pin, 'Tax / VAT number', hint: 'e.g. 4012345678', maxLength: 20),
        field(_footer, 'Message at the bottom', hint: ReceiptHeader.defaultFooter, maxLength: 300, lines: 3),
        Text('Prices include VAT; every receipt shows the VAT inside the total.', style: muted),
        const SizedBox(height: 20),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(onPressed: _saving ? null : _save, child: const Text('Save')),
        ),
      ],
    );

    final preview = Column(
      children: [
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 58, label: Text('58 mm')),
            ButtonSegment(value: 80, label: Text('80 mm')),
          ],
          selected: {_paper},
          onSelectionChanged: (v) => setState(() => _paper = v.first),
        ),
        const SizedBox(height: 16),
        ReceiptPaperPreview(
          lines: layoutReceipt(_sample, _header, columns: columnsFor(_paper)),
          columns: columnsFor(_paper),
        ),
      ],
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Company information'),
        bottom: const PreferredSize(preferredSize: Size.fromHeight(1), child: Divider()),
      ),
      body: switch ((_loaded, _loadError)) {
        (false, final Object error) => EmptyState(
          icon: Icons.cloud_off_outlined,
          title: 'Couldn’t load the company information',
          message: error is ApiException ? error.message : '$error',
          action: OutlinedButton(onPressed: _load, child: const Text('Try again')),
        ),
        (false, _) => const Center(child: CircularProgressIndicator()),
        _ => LayoutBuilder(
          builder: (context, c) => PageBody(
            maxWidth: 1000,
            children: [
              Text('Printed at the top of every receipt, on every till, and on downloaded reports.', style: muted),
              const SizedBox(height: 20),
              if (!ref.watch(licenseInfoProvider).has(Feature.companyInfo))
                ProLock(
                  feature: Feature.companyInfo,
                  child: IgnorePointer(child: form),
                )
              else if (c.maxWidth >= 840)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: form),
                    const SizedBox(width: 32),
                    SizedBox(width: 380, child: preview),
                  ],
                )
              else ...[
                form,
                const SizedBox(height: 32),
                const SectionLabel('Preview'),
                const SizedBox(height: 12),
                preview,
              ],
            ],
          ),
        ),
      },
    );
  }
}
