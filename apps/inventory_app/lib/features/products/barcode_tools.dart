import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether this shop's plan includes making barcodes and printing labels.
/// When it doesn't, explains how to get it and returns false.
Future<bool> checkBarcodeLabels(BuildContext context, WidgetRef ref) async {
  final license = ref.read(licenseInfoProvider);
  if (license.has(Feature.barcodeLabels)) return true;
  await showContactSupport(context, license, feature: Feature.barcodeLabels);
  return false;
}

/// A new in-store barcode that no product uses yet.
Future<String> newStoreBarcode(WidgetRef ref) async {
  final api = ref.read(productsApiProvider);
  for (var i = 0; i < 5; i++) {
    final code = generateStoreBarcode();
    if (await api.byBarcode(code) == null) return code;
  }
  throw const ApiException('Couldn’t find an unused barcode. Try again.');
}

/// Opens the label dialog for [product]'s barcodes (one label design per code).
Future<void> printProductLabels(BuildContext context, WidgetRef ref, Product product) async {
  if (!await checkBarcodeLabels(context, ref) || !context.mounted) return;
  await showBarcodeLabelsDialog(context, [
    for (final code in product.barcodes)
      BarcodeLabel(name: product.name, code: code, price: formatCents(product.priceCents)),
  ]);
}

/// The small "Pro" tag shown on locked barcode buttons.
class ProTag extends ConsumerWidget {
  const ProTag({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(licenseInfoProvider).has(Feature.barcodeLabels)) return const SizedBox.shrink();
    return const Padding(padding: EdgeInsets.only(left: 6), child: Icon(Icons.lock_outline_rounded, size: 14));
  }
}
