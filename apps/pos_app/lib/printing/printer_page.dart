import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'printer_settings.dart';
import 'receipt_printer.dart';
import 'transports.dart';

/// Sets up this till's receipt printer, with a test print.
class PrinterPage extends ConsumerStatefulWidget {
  const PrinterPage({super.key});

  @override
  ConsumerState<PrinterPage> createState() => _PrinterPageState();
}

class _PrinterPageState extends ConsumerState<PrinterPage> {
  PrinterSettings? _draft;
  final _address = TextEditingController();
  Future<List<PrinterChoice>>? _choices;
  var _testing = false;
  var _saving = false;
  String? _testResult;
  var _testOk = false;

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  PrinterSettings get _s => _draft!;

  void _set(PrinterSettings s) => setState(() {
    final kindChanged = s.kind != _draft?.kind;
    _draft = s;
    _testResult = null;
    if (kindChanged) _loadChoices();
  });

  void _loadChoices() {
    final io = ref.read(printerTransportsProvider);
    _choices = switch (_s.kind) {
      PrinterKind.bluetooth => io.bluetoothPrinters(),
      PrinterKind.windows || PrinterKind.system => io.installedPrinters(),
      _ => null,
    };
  }

  void _pickKind(PrinterKind kind) {
    if (kind == _s.kind) return;
    _address.clear();
    _set(
      _s.copyWith(
        kind: kind,
        address: '',
        name: '',
        // The cash drawer hangs off a thermal printer.
        openDrawer: kind.isThermal && _s.openDrawer,
      ),
    );
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _testResult = null;
    });
    String? error;
    try {
      await ref.read(receiptPrinterProvider).printTest(_s);
    } on PrinterException catch (e) {
      error = e.message;
    }
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testOk = error == null;
      _testResult = error ?? 'Test page sent. Check it printed clearly and reached the edges.';
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await ref.read(printerSettingsProvider.notifier).save(_s);
    } catch (_) {
      // Settings stay for this session even if the device couldn't store them.
    }
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('Printer saved: ${_s.displayName}')));
    context.canPop() ? context.pop() : context.go('/');
  }

  @override
  Widget build(BuildContext context) {
    final saved = ref.watch(printerSettingsProvider);
    if (_draft == null && saved.hasValue) {
      _draft = saved.value;
      _address.text = _s.kind == PrinterKind.network ? _s.address : '';
      _loadChoices();
    }
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final kinds = availablePrinterKinds();

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back to the till',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.canPop() ? context.pop() : context.go('/'),
        ),
        title: const Text('Receipt printer'),
        bottom: const PreferredSize(preferredSize: Size.fromHeight(1), child: Divider()),
      ),
      body: _draft == null
          ? const Center(child: CircularProgressIndicator())
          : PageBody(
              maxWidth: 640,
              children: [
                Text('This till only. Each till keeps its own printer.', style: muted),
                const SizedBox(height: 16),
                const SectionLabel('Printer'),
                const SizedBox(height: 8),
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      for (final (i, k) in kinds.indexed) ...[
                        if (i > 0) const Divider(),
                        ListTile(
                          leading: Icon(_kindIcon(k)),
                          title: Text(k.label),
                          subtitle: Text(k.description),
                          selected: k == _s.kind,
                          trailing: k == _s.kind ? const Icon(Icons.check_circle) : null,
                          onTap: () => _pickKind(k),
                        ),
                      ],
                    ],
                  ),
                ),
                if (_s.kind != PrinterKind.none) ...[
                  const SizedBox(height: 24),
                  ..._target(context),
                  const SizedBox(height: 24),
                  const SectionLabel('Receipts'),
                  const SizedBox(height: 8),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _Row(
                            label: 'Paper width',
                            child: SegmentedButton<int>(
                              segments: const [
                                ButtonSegment(value: 58, label: Text('58 mm')),
                                ButtonSegment(value: 80, label: Text('80 mm')),
                              ],
                              selected: {_s.paperMm},
                              onSelectionChanged: (v) => _set(_s.copyWith(paperMm: v.first)),
                            ),
                          ),
                          _Row(
                            label: 'Copies per sale',
                            child: SegmentedButton<int>(
                              segments: [
                                for (final n in [1, 2, 3]) ButtonSegment(value: n, label: Text('$n')),
                              ],
                              selected: {_s.copies},
                              onSelectionChanged: (v) => _set(_s.copyWith(copies: v.first)),
                            ),
                          ),
                          SwitchListTile(
                            title: const Text('Print after every sale'),
                            subtitle: const Text('Off: print from the receipt when the customer asks'),
                            value: _s.autoPrint,
                            onChanged: (v) => _set(_s.copyWith(autoPrint: v)),
                          ),
                          if (_s.kind.isThermal)
                            SwitchListTile(
                              title: const Text('Open the cash drawer on cash sales'),
                              subtitle: const Text('For a drawer plugged into the printer'),
                              value: _s.openDrawer,
                              onChanged: (v) => _set(_s.copyWith(openDrawer: v)),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (_testResult != null) ...[
                  const SizedBox(height: 16),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        _testOk ? Icons.check_circle_outline : Icons.error_outline,
                        size: 20,
                        color: _testOk ? theme.colorScheme.primary : theme.colorScheme.error,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _testResult!,
                          style: theme.textTheme.bodyMedium?.copyWith(color: _testOk ? null : theme.colorScheme.error),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 24),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    if (_s.kind != PrinterKind.none)
                      OutlinedButton.icon(
                        onPressed: _testing || !_s.isSet ? null : _test,
                        icon: _testing
                            ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.print_outlined, size: 18),
                        label: const Text('Print test page'),
                      ),
                    FilledButton(
                      onPressed: _saving || (_s.kind != PrinterKind.none && !_s.isSet) ? null : _save,
                      child: const Text('Save'),
                    ),
                  ],
                ),
              ],
            ),
    );
  }

  List<Widget> _target(BuildContext context) {
    final muted = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    switch (_s.kind) {
      case PrinterKind.network:
        return [
          const SectionLabel('Printer address'),
          const SizedBox(height: 8),
          TextField(
            controller: _address,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'IP address',
              hintText: '192.168.1.50',
              helperText: 'Hold the feed button while turning the printer on to print its IP address.',
              helperMaxLines: 2,
            ),
            onChanged: (v) => _set(_s.copyWith(address: v.trim(), name: v.trim())),
          ),
        ];
      case PrinterKind.windows || PrinterKind.bluetooth || PrinterKind.system:
        final bluetooth = _s.kind == PrinterKind.bluetooth;
        return [
          Row(
            children: [
              Expanded(child: SectionLabel(bluetooth ? 'Paired printers' : 'Installed printers')),
              IconButton(
                tooltip: 'Look again',
                icon: const Icon(Icons.refresh),
                onPressed: () => setState(_loadChoices),
              ),
            ],
          ),
          FutureBuilder<List<PrinterChoice>>(
            future: _choices,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final list = snap.data ?? const [];
              final error = snap.error is PrinterException ? (snap.error! as PrinterException).message : null;
              final system = _s.kind == PrinterKind.system;
              final options = [
                if (system) (name: 'Ask each time (print dialog)', address: '', isDefault: false),
                ...list,
              ];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(error, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    ),
                  if (options.isEmpty)
                    Text(
                      bluetooth
                          ? 'No paired printers. Turn the printer on, pair it in Android Bluetooth settings '
                                '(the PIN is usually 0000 or 1234), then look again.'
                          : 'No printers installed. Install the printer’s Windows driver, or use '
                                '“Generic / Text Only”, then look again.',
                      style: muted,
                    )
                  else
                    Card(
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          for (final (i, p) in options.indexed) ...[
                            if (i > 0) const Divider(),
                            ListTile(
                              leading: Icon(bluetooth ? Icons.bluetooth : Icons.print_outlined),
                              title: Text(p.name),
                              subtitle: p.isDefault ? const Text('Default printer') : null,
                              selected: p.address == _s.address,
                              trailing: p.address == _s.address ? const Icon(Icons.check_circle) : null,
                              onTap: () => _set(_s.copyWith(address: p.address, name: p.address.isEmpty ? '' : p.name)),
                            ),
                          ],
                        ],
                      ),
                    ),
                  if (bluetooth && !_s.isSet && options.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text('Choose the printer.', style: muted),
                    ),
                ],
              );
            },
          ),
        ];
      case PrinterKind.none:
        return const [];
    }
  }

  IconData _kindIcon(PrinterKind k) => switch (k) {
    PrinterKind.none => Icons.print_disabled_outlined,
    PrinterKind.network => Icons.lan_outlined,
    PrinterKind.windows => Icons.usb,
    PrinterKind.bluetooth => Icons.bluetooth,
    PrinterKind.system => Icons.print_outlined,
  };
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 8,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodyLarge),
        child,
      ],
    ),
  );
}
