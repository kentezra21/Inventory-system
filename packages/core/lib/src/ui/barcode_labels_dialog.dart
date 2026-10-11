import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../printing/barcode_labels.dart';

/// Picks the label type and size, shows a preview and prints [labels]
/// (one per product; the copies are chosen here).
Future<void> showBarcodeLabelsDialog(BuildContext context, List<BarcodeLabel> labels) =>
    showDialog<void>(context: context, builder: (_) => _LabelsDialog(labels: labels));

// Remembered while the app is open, so a second print starts the same way.
bool _lastSheet = true;
int _lastSheetSize = 0;
int _lastRollSize = 0;

class _LabelsDialog extends StatefulWidget {
  const _LabelsDialog({required this.labels});

  final List<BarcodeLabel> labels;

  @override
  State<_LabelsDialog> createState() => _LabelsDialogState();
}

class _LabelsDialogState extends State<_LabelsDialog> {
  bool _sheet = _lastSheet;
  int _sheetSize = _lastSheetSize;
  int _rollSize = _lastRollSize;
  int _copies = 1;
  int _skip = 0;
  bool _showPrice = true;
  bool _showName = true;
  bool _printing = false;

  LabelFormat get _format => _sheet ? LabelFormat.sheets[_sheetSize] : LabelFormat.rolls[_rollSize];

  List<BarcodeLabel> get _all => [
    for (final l in widget.labels)
      for (var i = 0; i < _copies; i++)
        BarcodeLabel(name: l.name, code: l.code, price: _showPrice ? l.price : null),
  ];

  Future<void> _print() async {
    setState(() => _printing = true);
    _lastSheet = _sheet;
    _lastSheetSize = _sheetSize;
    _lastRollSize = _rollSize;
    final format = _format;
    final bytes = await barcodeLabelsPdf(_all, format, skip: _sheet ? _skip : 0, showName: _showName);
    try {
      final done = await Printing.layoutPdf(
        name: 'Barcode labels',
        format: format.pageFormat,
        onLayout: (_) async => bytes,
        dynamicLayout: false,
      );
      if (done && mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final format = _format;
    final total = widget.labels.length * _copies;
    final pages = format.isSheet ? ((total + _skip) / format.perPage).ceil() : total;

    final options = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: true, icon: Icon(Icons.grid_view_rounded, size: 18), label: Text('Sticker sheet')),
            ButtonSegment(value: false, icon: Icon(Icons.label_outline, size: 18), label: Text('Label printer')),
          ],
          selected: {_sheet},
          onSelectionChanged: (s) => setState(() => _sheet = s.first),
        ),
        const SizedBox(height: 6),
        Text(
          _sheet
              ? 'A4 sheets of stickers, printed on an ordinary printer.'
              : 'A roll of labels in a thermal label printer, one label at a time.',
          style: theme.textTheme.bodySmall?.copyWith(color: muted),
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<int>(
          key: ValueKey(_sheet),
          initialValue: _sheet ? _sheetSize : _rollSize,
          decoration: InputDecoration(labelText: _sheet ? 'Sheet' : 'Label size'),
          items: [
            for (final (i, f) in (_sheet ? LabelFormat.sheets : LabelFormat.rolls).indexed)
              DropdownMenuItem(value: i, child: Text(f.name)),
          ],
          onChanged: (i) => setState(() {
            if (_sheet) {
              _sheetSize = i!;
              _skip = 0;
            } else {
              _rollSize = i!;
            }
          }),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: _Stepper(
                label: widget.labels.length == 1 ? 'Copies' : 'Copies of each',
                value: _copies,
                min: 1,
                max: 500,
                onChanged: (v) => setState(() => _copies = v),
              ),
            ),
            if (_sheet) ...[
              const SizedBox(width: 12),
              Expanded(
                child: _Stepper(
                  label: 'Already used on the sheet',
                  value: _skip,
                  min: 0,
                  max: format.perPage - 1,
                  onChanged: (v) => setState(() => _skip = v),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Product name'),
          value: _showName,
          onChanged: (v) => setState(() => _showName = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Price'),
          value: _showPrice,
          onChanged: (v) => setState(() => _showPrice = v),
        ),
        const SizedBox(height: 4),
        Text(
          '$total label${total == 1 ? '' : 's'} on $pages ${format.isSheet ? 'sheet' : 'label'}${pages == 1 ? '' : 's'}.'
          '${format.isSheet ? '' : ' Choose the label printer and this label size in the print window.'}',
          style: theme.textTheme.bodySmall?.copyWith(color: muted),
        ),
      ],
    );

    final preview = ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: ColoredBox(
        color: theme.colorScheme.surfaceContainerHighest,
        child: PdfPreview(
          key: ValueKey('$_sheet $_sheetSize $_rollSize $_copies $_skip $_showName $_showPrice'),
          build: (_) => barcodeLabelsPdf(
            // A preview only needs the first page.
            _all.take(format.isSheet ? format.perPage : 1).toList(),
            format,
            skip: _sheet ? _skip : 0,
            showName: _showName,
          ),
          initialPageFormat: format.pageFormat,
          useActions: false,
          canChangePageFormat: false,
          canChangeOrientation: false,
          canDebug: false,
          maxPageWidth: 320,
          padding: const EdgeInsets.all(12),
          scrollViewDecoration: const BoxDecoration(),
          pdfPreviewPageDecoration: const BoxDecoration(
            color: Colors.white,
            boxShadow: [BoxShadow(color: Color(0x33000000), blurRadius: 4)],
          ),
        ),
      ),
    );

    final wide = MediaQuery.sizeOf(context).width >= 760;
    return AlertDialog(
      title: const Text('Print barcode labels'),
      content: SizedBox(
        width: wide ? 720 : 400,
        child: wide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: SingleChildScrollView(child: options)),
                  const SizedBox(width: 20),
                  SizedBox(width: 340, height: 440, child: preview),
                ],
              )
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [options, const SizedBox(height: 16), SizedBox(height: 280, child: preview)],
                ),
              ),
      ),
      actions: [
        TextButton(onPressed: _printing ? null : () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton.icon(
          onPressed: _printing ? null : _print,
          icon: _printing
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.print_outlined, size: 18),
          label: const Text('Print'),
        ),
      ],
    );
  }
}

/// A number with − and + buttons.
class _Stepper extends StatelessWidget {
  const _Stepper({required this.label, required this.value, required this.min, required this.max, required this.onChanged});

  final String label;
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return InputDecorator(
      decoration: InputDecoration(labelText: label, contentPadding: const EdgeInsets.fromLTRB(12, 4, 4, 4)),
      child: Row(
        children: [
          Expanded(
            child: Text('$value', style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Fewer',
            onPressed: value > min ? () => onChanged(value - 1) : null,
            icon: const Icon(Icons.remove, size: 18),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'More',
            onPressed: value < max ? () => onChanged(value + 1) : null,
            icon: const Icon(Icons.add, size: 18),
          ),
        ],
      ),
    );
  }
}
