import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../printing/receipt_printer.dart';

/// Customers who bought on credit: find one and record what they pay (Pro).
class CreditPage extends ConsumerWidget {
  const CreditPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allowed = ref.watch(licenseInfoProvider).has(Feature.creditSales);
    return Scaffold(
      appBar: AppBar(title: const Text('Credit')),
      body: allowed
          ? CreditBook(onPrint: (s) => ref.read(receiptPrinterProvider).printSale(s, copy: true))
          : const Padding(
              padding: EdgeInsets.all(24),
              child: ProLock(
                feature: Feature.creditSales,
                child: EmptyState(
                  icon: Icons.schedule_outlined,
                  title: 'Sell on credit',
                  message: 'Let regular customers pay later, and track what they owe until it is paid off.',
                ),
              ),
            ),
    );
  }
}
