import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'barcode_utils.dart';

/// Listens for hardware barcode scanners that act as keyboards (USB, or
/// Bluetooth in HID mode) and calls [onBarcode] for each scan. This works on
/// every platform and is the main scanning path on Windows.
///
/// Scans are ignored while a text field has focus; the field receives the
/// typed code instead (see `BarcodeInput`).
class KeyboardWedgeListener extends StatefulWidget {
  const KeyboardWedgeListener({
    super.key,
    required this.onBarcode,
    required this.child,
    this.enabled = true,
  });

  final ValueChanged<String> onBarcode;
  final Widget child;
  final bool enabled;

  @override
  State<KeyboardWedgeListener> createState() => _KeyboardWedgeListenerState();
}

class _KeyboardWedgeListenerState extends State<KeyboardWedgeListener> {
  final _buffer = WedgeBuffer();

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKey);
    super.dispose();
  }

  bool _textFieldFocused() =>
      FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;

  bool _handleKey(KeyEvent event) {
    if (!widget.enabled || !mounted || event is KeyUpEvent || _textFieldFocused()) return false;

    final now = DateTime.now();
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      final code = _buffer.enter(now);
      if (code == null) return false;
      widget.onBarcode(code);
      return true;
    }
    final char = event.character;
    if (char != null && char.isNotEmpty && char.codeUnitAt(0) >= 0x20) {
      _buffer.add(char, now);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
