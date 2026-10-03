/// Trims whitespace and control characters that scanners often append, and
/// returns null if nothing usable is left. Mirrors the backend's
/// `NormalizeBarcode`, so both apps send the same value the server stores.
String? normalizeBarcode(String raw) {
  final code = raw.replaceAll(RegExp(r'^[\s\x00-\x1F\x7F]+|[\s\x00-\x1F\x7F]+$'), '');
  if (code.isEmpty || code.length > 64 || code.contains(RegExp(r'[\s\x00-\x1F\x7F]'))) return null;
  return code;
}

/// Turns a keystroke stream into barcodes.
///
/// USB/Bluetooth "keyboard wedge" scanners type the code very fast and finish
/// with Enter. Keys arriving further apart than [maxKeyInterval] are treated
/// as human typing and reset the buffer.
class WedgeBuffer {
  WedgeBuffer({this.minLength = 4, this.maxKeyInterval = const Duration(milliseconds: 60)});

  final int minLength;
  final Duration maxKeyInterval;

  final _buffer = StringBuffer();
  DateTime? _lastKey;

  /// Feeds a printable character. Returns nothing; call [enter] on Enter.
  void add(String char, DateTime at) {
    if (_lastKey != null && at.difference(_lastKey!) > maxKeyInterval) _buffer.clear();
    _buffer.write(char);
    _lastKey = at;
  }

  /// Handles Enter. Returns the scanned barcode, or null if the buffered
  /// keys don't look like a scan.
  String? enter(DateTime at) {
    final stale = _lastKey == null || at.difference(_lastKey!) > maxKeyInterval;
    final value = _buffer.toString();
    reset();
    if (stale || value.length < minLength) return null;
    return normalizeBarcode(value);
  }

  void reset() {
    _buffer.clear();
    _lastKey = null;
  }
}
