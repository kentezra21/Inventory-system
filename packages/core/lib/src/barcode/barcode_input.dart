import 'package:flutter/material.dart';

import 'barcode_utils.dart';
import 'camera_scanner.dart';
import 'keyboard_wedge_listener.dart';

/// One input for every scanning method:
/// * a hardware scanner anywhere on the screen (keyboard wedge),
/// * a hardware scanner or typing into the field, then Enter,
/// * the camera button, where the platform supports it.
///
/// Wrap the screen's body with it; [child] is laid out below the field.
class BarcodeInput extends StatefulWidget {
  const BarcodeInput({
    super.key,
    required this.onBarcode,
    this.child,
    this.enabled = true,
    this.hintText = 'Scan or type a barcode',
    this.padding = const EdgeInsets.all(12),
    this.onText,
    this.scanning = true,
    this.onScanLocked,
  });

  /// False when this device isn't allowed to scan (see the shop's plan):
  /// the hardware scanner listener and camera are off, typing still works.
  final bool scanning;

  /// Called when someone reaches for the locked scanner.
  final VoidCallback? onScanLocked;

  final ValueChanged<String> onBarcode;
  final Widget? child;
  final bool enabled;
  final String hintText;
  final EdgeInsetsGeometry padding;

  /// Called with typed text that can't be a barcode (for example a product
  /// name with spaces), so screens can search by name instead.
  final ValueChanged<String>? onText;

  @override
  State<BarcodeInput> createState() => _BarcodeInputState();
}

class _BarcodeInputState extends State<BarcodeInput> {
  final _controller = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _emit(String raw) {
    final code = normalizeBarcode(raw);
    _controller.clear();
    if (code != null) {
      widget.onBarcode(code);
    } else if (raw.trim().isNotEmpty) {
      widget.onText?.call(raw.trim());
    }
  }

  Future<void> _openCamera() async {
    final code = await scanWithCamera(context);
    if (code != null) widget.onBarcode(code);
  }

  @override
  Widget build(BuildContext context) {
    return KeyboardWedgeListener(
      enabled: widget.enabled && widget.scanning,
      onBarcode: widget.onBarcode,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: widget.padding,
            child: TextField(
              controller: _controller,
              focusNode: _focus,
              enabled: widget.enabled,
              textInputAction: TextInputAction.search,
              onSubmitted: (v) {
                _emit(v);
                _focus.requestFocus(); // keep focus for the next scan
              },
              decoration: InputDecoration(
                hintText: widget.scanning ? widget.hintText : 'Type a barcode or name',
                prefixIcon: const Icon(Icons.qr_code_scanner),
                suffixIcon: !widget.scanning
                    ? IconButton(
                        tooltip: 'Scanning isn’t set up on this device',
                        icon: const Icon(Icons.lock_outline_rounded),
                        onPressed: widget.onScanLocked,
                      )
                    : cameraScanSupported
                    ? IconButton(
                        tooltip: 'Scan with camera',
                        icon: const Icon(Icons.photo_camera_outlined),
                        onPressed: widget.enabled ? _openCamera : null,
                      )
                    : null,
              ),
            ),
          ),
          if (widget.child != null) Expanded(child: widget.child!),
        ],
      ),
    );
  }
}
