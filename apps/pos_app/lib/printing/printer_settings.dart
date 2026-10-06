import 'dart:convert';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// How this till reaches its receipt printer.
enum PrinterKind {
  /// No printer: receipts show on screen only.
  none,

  /// A thermal printer on the shop network (most have a LAN port), sent
  /// ESC/POS on port 9100.
  network,

  /// A printer installed in Windows (USB thermal printers usually are), sent
  /// ESC/POS through the Windows print queue.
  windows,

  /// A Bluetooth printer paired in Android settings, or the printer built
  /// into a POS handheld.
  bluetooth,

  /// Any printer, through the system's print dialog, or straight to an
  /// installed printer chosen here. For office printers and the web.
  system;

  String get label => switch (this) {
    none => 'No printer',
    network => 'Network printer',
    windows => 'USB or Windows printer',
    bluetooth => 'Bluetooth printer',
    system => 'Print dialog',
  };

  String get description => switch (this) {
    none => 'Receipts show on screen only.',
    network => 'A receipt printer plugged into the shop router, found by its IP address.',
    windows => 'A receipt printer installed in Windows, usually by USB.',
    bluetooth => 'A printer paired in Android Bluetooth settings, or the one built into the till.',
    system => 'Any printer, using the system print dialog or a printer installed on this computer.',
  };

  /// Kinds that send ESC/POS straight to a thermal printer, so they can cut
  /// paper and open the cash drawer.
  bool get isThermal => this == network || this == windows || this == bluetooth;
}

/// The kinds this platform can use.
List<PrinterKind> availablePrinterKinds({bool? web, TargetPlatform? platform}) {
  if (web ?? kIsWeb) return const [PrinterKind.none, PrinterKind.system];
  return switch (platform ?? defaultTargetPlatform) {
    TargetPlatform.android => const [PrinterKind.none, PrinterKind.bluetooth, PrinterKind.network, PrinterKind.system],
    TargetPlatform.windows => const [PrinterKind.none, PrinterKind.windows, PrinterKind.network, PrinterKind.system],
    _ => const [PrinterKind.none, PrinterKind.network, PrinterKind.system],
  };
}

/// This till's receipt printer. Kept on the device: each till has its own.
@immutable
class PrinterSettings {
  const PrinterSettings({
    this.kind = PrinterKind.none,
    this.address = '',
    this.name = '',
    this.paperMm = 80,
    this.autoPrint = true,
    this.copies = 1,
    this.openDrawer = false,
  });

  factory PrinterSettings.fromJson(Map<String, dynamic> j) => PrinterSettings(
    kind: PrinterKind.values.asNameMap()[j['kind']] ?? PrinterKind.none,
    address: j['address'] as String? ?? '',
    name: j['name'] as String? ?? '',
    paperMm: j['paper_mm'] == 58 ? 58 : 80,
    autoPrint: j['auto_print'] as bool? ?? true,
    copies: ((j['copies'] as num?)?.toInt() ?? 1).clamp(1, 3),
    openDrawer: j['open_drawer'] as bool? ?? false,
  );

  final PrinterKind kind;

  /// Network: "192.168.1.50" or "192.168.1.50:9100". Windows: the printer's
  /// name. Bluetooth: its address. Print dialog: an installed printer to
  /// print to without the dialog, or empty to show the dialog.
  final String address;

  /// What to call the printer on screen.
  final String name;

  /// 58 or 80 mm paper rolls.
  final int paperMm;

  /// Print the receipt as soon as a sale completes.
  final bool autoPrint;

  /// Receipts per sale (some shops keep one).
  final int copies;

  /// Open the cash drawer plugged into the printer on cash sales.
  final bool openDrawer;

  bool get isSet => kind != PrinterKind.none && (kind == PrinterKind.system || address.isNotEmpty);

  int get columns => columnsFor(paperMm);

  String get displayName => switch (kind) {
    PrinterKind.none => 'No printer',
    PrinterKind.system when address.isEmpty => 'Print dialog',
    _ => name.isNotEmpty ? name : address,
  };

  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'address': address,
    'name': name,
    'paper_mm': paperMm,
    'auto_print': autoPrint,
    'copies': copies,
    'open_drawer': openDrawer,
  };

  PrinterSettings copyWith({
    PrinterKind? kind,
    String? address,
    String? name,
    int? paperMm,
    bool? autoPrint,
    int? copies,
    bool? openDrawer,
  }) => PrinterSettings(
    kind: kind ?? this.kind,
    address: address ?? this.address,
    name: name ?? this.name,
    paperMm: paperMm ?? this.paperMm,
    autoPrint: autoPrint ?? this.autoPrint,
    copies: copies ?? this.copies,
    openDrawer: openDrawer ?? this.openDrawer,
  );

  @override
  bool operator ==(Object other) => other is PrinterSettings && jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// Where this till keeps its printer settings.
final printerStorageProvider = Provider<TokenStorage>(
  (ref) => SecureTokenStorage(key: ApiConfig.demoMode ? 'demo_printer_settings' : 'printer_settings'),
);

final printerSettingsProvider = AsyncNotifierProvider<PrinterSettingsController, PrinterSettings>(
  PrinterSettingsController.new,
);

class PrinterSettingsController extends AsyncNotifier<PrinterSettings> {
  @override
  Future<PrinterSettings> build() async {
    try {
      final raw = await ref.read(printerStorageProvider).read();
      if (raw == null || raw.isEmpty) return const PrinterSettings();
      return PrinterSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      // Unreadable settings: start again rather than stop the till.
      return const PrinterSettings();
    }
  }

  Future<void> save(PrinterSettings settings) async {
    state = AsyncData(settings);
    await ref.read(printerStorageProvider).write(jsonEncode(settings.toJson()));
  }
}
