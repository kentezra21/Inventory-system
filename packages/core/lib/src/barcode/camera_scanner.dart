import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'barcode_utils.dart';

/// Camera scanning is available on Android, iOS, macOS and Web. Windows and
/// Linux rely on hardware scanners (`KeyboardWedgeListener`) or typing.
bool get cameraScanSupported =>
    kIsWeb ||
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS ||
    defaultTargetPlatform == TargetPlatform.macOS;

/// Opens a full-screen camera scanner and returns the first barcode read,
/// or null if the user closes it.
/// Scans a QR code and returns its text as is (for example the shop
/// server's address shown on its PC).
Future<String?> scanQrWithCamera(BuildContext context, {String title = 'Scan the code'}) =>
    Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => CameraScannerPage(raw: true, title: title)),
    );

Future<String?> scanWithCamera(BuildContext context) {
  return Navigator.of(context).push<String>(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => const CameraScannerPage()),
  );
}

class CameraScannerPage extends StatefulWidget {
  const CameraScannerPage({super.key, this.raw = false, this.title = 'Scan barcode'});

  /// Return any code as read (QR codes) instead of product barcodes only.
  final bool raw;
  final String title;

  @override
  State<CameraScannerPage> createState() => _CameraScannerPageState();
}

class _CameraScannerPageState extends State<CameraScannerPage> {
  final _controller = MobileScannerController(detectionSpeed: DetectionSpeed.noDuplicates);
  bool _done = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue ?? '';
      final code = widget.raw ? (raw.trim().isEmpty ? null : raw.trim()) : normalizeBarcode(raw);
      if (code != null) {
        _done = true;
        Navigator.of(context).pop(code);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          IconButton(
            tooltip: 'Torch',
            icon: const Icon(Icons.flashlight_on_outlined),
            onPressed: _controller.toggleTorch,
          ),
          IconButton(
            tooltip: 'Switch camera',
            icon: const Icon(Icons.cameraswitch_outlined),
            onPressed: _controller.switchCamera,
          ),
        ],
      ),
      body: MobileScanner(
        controller: _controller,
        onDetect: _onDetect,
        errorBuilder: (context, error) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('Camera unavailable: ${error.errorCode.name}', textAlign: TextAlign.center),
          ),
        ),
      ),
    );
  }
}
