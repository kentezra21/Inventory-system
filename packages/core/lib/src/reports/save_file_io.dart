import 'dart:io';
import 'dart:typed_data';

import 'package:printing/printing.dart';

/// Saves [bytes] as [name]: into Downloads on a PC, or through the share
/// sheet on a phone (to WhatsApp, email, Drive or Files). Returns where it
/// went.
Future<String> saveFile(String name, Uint8List bytes, String mimeType) async {
  if (Platform.isAndroid || Platform.isIOS) {
    await Printing.sharePdf(bytes: bytes, filename: name);
    return 'the share sheet';
  }
  final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '.';
  final dir = Directory('$home${Platform.pathSeparator}Downloads');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  final file = File('${dir.path}${Platform.pathSeparator}$name');
  await file.writeAsBytes(bytes, flush: true);
  return file.path;
}
