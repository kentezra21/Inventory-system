import 'dart:typed_data';

import 'receipt_layout.dart';

/// Builds ESC/POS commands, the language almost every thermal receipt
/// printer understands (Epson, Xprinter, Rongta, Sunmi and others).
class EscPosBuilder {
  final _out = BytesBuilder(copy: false);

  static const _esc = 0x1b;
  static const _gs = 0x1d;

  /// Resets the printer to its defaults.
  void init() => _out.add([_esc, 0x40]);

  void align(ReceiptAlign a) => _out.add([_esc, 0x61, a.index]);

  void bold(bool on) => _out.add([_esc, 0x45, on ? 1 : 0]);

  /// Double width and height, or normal.
  void large(bool on) => _out.add([_gs, 0x21, on ? 0x11 : 0x00]);

  /// Prints [text] and ends the line.
  void line(String text) {
    _out.add(asciiBytes(text));
    _out.addByte(0x0a);
  }

  void feed(int lines) => _out.add([_esc, 0x64, lines.clamp(0, 255)]);

  /// Feeds to the cutter and cuts, leaving a small hinge where the cutter
  /// supports it. Printers without a cutter ignore it.
  void cut() => _out.add([_gs, 0x56, 0x42, 0x00]);

  /// Pulses the cash drawer plugged into the printer's drawer port.
  void openDrawer() => _out.add([_esc, 0x70, 0x00, 0x19, 0xfa]);

  Uint8List takeBytes() => _out.takeBytes();
}

/// ESC/POS bytes for a laid-out receipt. Each copy is cut separately; the
/// drawer opens once, after the first.
Uint8List receiptToEscPos(List<ReceiptLine> lines, {int copies = 1, bool openDrawer = false}) {
  final b = EscPosBuilder()..init();
  for (var c = 0; c < copies.clamp(1, 5); c++) {
    for (final l in lines) {
      b
        ..align(l.align)
        ..bold(l.bold)
        ..large(l.large)
        ..line(l.text);
    }
    b
      ..bold(false)
      ..large(false)
      ..align(ReceiptAlign.left)
      ..feed(4)
      ..cut();
    if (c == 0 && openDrawer) b.openDrawer();
  }
  return b.takeBytes();
}

/// Bytes that only open the cash drawer.
Uint8List drawerKick() =>
    (EscPosBuilder()
          ..init()
          ..openDrawer())
        .takeBytes();

/// A short page for checking a printer is set up right.
List<ReceiptLine> testPage({required int columns, String shopName = '', String printerName = ''}) => [
  if (shopName.isNotEmpty) ReceiptLine(shopName, align: ReceiptAlign.center, bold: true, large: true),
  const ReceiptLine('Printer test', align: ReceiptAlign.center, bold: true),
  if (printerName.isNotEmpty) ReceiptLine(printerName, align: ReceiptAlign.center),
  ReceiptLine('-' * columns),
  for (final l in twoColumns('Paper width $columns characters', '|', columns)) ReceiptLine(l),
  ReceiptLine(List.generate(columns, (i) => '${(i + 1) % 10}').join()),
  const ReceiptLine('Large text', large: true),
  const ReceiptLine('Bold text', bold: true),
  ReceiptLine('-' * columns),
  for (final l in wrapText('If both lines above reach the edge, the paper width is right.', columns))
    ReceiptLine(l, align: ReceiptAlign.center),
];

/// Printers use a single-byte code page; anything outside plain ASCII is
/// replaced with its nearest ASCII form, or '?'.
Uint8List asciiBytes(String text) {
  final out = <int>[];
  for (final rune in text.runes) {
    if (rune >= 0x20 && rune < 0x7f) {
      out.add(rune);
    } else {
      out.addAll((_ascii[rune] ?? '?').codeUnits);
    }
  }
  return Uint8List.fromList(out);
}

/// [text] as it will come out of the printer.
String toPrintable(String text) => String.fromCharCodes(asciiBytes(text));

const _ascii = <int, String>{
  0x09: ' ', // tab
  0xa0: ' ', // no-break space
  0x2212: '-', // minus
  0x2013: '-', // en dash
  0x2014: '-', // em dash
  0xd7: 'x', // multiplication sign
  0xb7: '-', // middle dot
  0x2022: '*', // bullet
  0x2018: "'",
  0x2019: "'",
  0x201c: '"',
  0x201d: '"',
  0x2026: '...',
  0xe0: 'a', 0xe1: 'a', 0xe2: 'a', 0xe3: 'a', 0xe4: 'a',
  0xe8: 'e', 0xe9: 'e', 0xea: 'e', 0xeb: 'e',
  0xec: 'i', 0xed: 'i', 0xee: 'i', 0xef: 'i',
  0xf2: 'o', 0xf3: 'o', 0xf4: 'o', 0xf6: 'o',
  0xf9: 'u', 0xfa: 'u', 0xfb: 'u', 0xfc: 'u',
  0xe7: 'c', 0xf1: 'n',
  0xc0: 'A', 0xc1: 'A', 0xc9: 'E', 0xd3: 'O', 0xdc: 'U', 0xc7: 'C', 0xd1: 'N',
};
