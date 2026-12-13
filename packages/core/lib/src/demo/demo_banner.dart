import 'package:flutter/material.dart';

import '../config.dart';

/// `--dart-define=DEMO_RIBBON=false` leaves the ribbon off, for recording
/// promotional videos on the demo data.
const _demoRibbon = bool.fromEnvironment('DEMO_RIBBON', defaultValue: true);

/// Wraps the app in a corner "DEMO" ribbon when running in demo mode.
/// Use as `MaterialApp.router(builder: demoBanner, …)`.
Widget demoBanner(BuildContext context, Widget? child) {
  final app = child ?? const SizedBox.shrink();
  if (!ApiConfig.demoMode || !_demoRibbon) return app;
  return Banner(message: 'DEMO', location: BannerLocation.topEnd, child: app);
}
