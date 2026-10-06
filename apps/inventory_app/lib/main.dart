import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'router.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final container = ProviderContainer(overrides: [clientAppProvider.overrideWithValue(ClientApp.inventory)]);
  // Network failures and crashes go to the developer console via the shop's server.
  container.read(telemetryProvider)
    ?..captureErrors()
    ..start();
  runApp(UncontrolledProviderScope(container: container, child: const InventoryApp()));
}

class InventoryApp extends ConsumerWidget {
  const InventoryApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      title: 'Dukaflow Inventory',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      builder: demoBanner,
      routerConfig: ref.watch(routerProvider),
    );
  }
}
