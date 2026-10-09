import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'router.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final container = ProviderContainer(overrides: [clientAppProvider.overrideWithValue(ClientApp.pos)]);
  // Network failures and crashes go to the developer console via the shop's server.
  // The server limits which devices may scan; it knows them by this id.
  await container.read(deviceIdentityProvider).load();
  // Phones and PCs remember which shop server they were set up with.
  await container.read(serverAddressProvider.notifier).load();
  await container.read(savedShopsProvider.notifier).load();
  container.read(telemetryProvider)
    ?..captureErrors()
    ..start();
  runApp(UncontrolledProviderScope(container: container, child: const PosApp()));
}

class PosApp extends ConsumerWidget {
  const PosApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      title: 'NK Flow POS',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      builder: (context, child) => LicenseKeeper(child: demoBanner(context, child)),
      routerConfig: ref.watch(routerProvider),
    );
  }
}
