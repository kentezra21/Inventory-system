import 'package:flutter/material.dart';

import '../config.dart';

/// Wraps the app in a corner "DEMO" ribbon when running in demo mode.
/// Use as `MaterialApp.router(builder: demoBanner, …)`.
Widget demoBanner(BuildContext context, Widget? child) {
  final app = child ?? const SizedBox.shrink();
  if (!ApiConfig.demoMode) return app;
  return Banner(message: 'DEMO', location: BannerLocation.topEnd, child: app);
}
