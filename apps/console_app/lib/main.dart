import 'package:core/core.dart' show AppTheme, demoBanner;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'router.dart';

void main() {
  runApp(const ProviderScope(child: ConsoleApp()));
}

/// Dukaflow Console: the developer's view of every shop running Dukaflow.
class ConsoleApp extends ConsumerWidget {
  const ConsoleApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      title: 'Dukaflow Console',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      builder: demoBanner,
      routerConfig: ref.watch(routerProvider),
    );
  }
}
