import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'api_exception.dart';

/// Opens a browser EventSource and yields (event type, data) pairs.
///
/// EventSource would reconnect by itself, but with the same URL and so the
/// same, by then expired, stream token. Instead the first error ends the
/// stream and the caller reconnects with a fresh token.
Stream<(String, String)> openEventSource(Uri url, List<String> types) {
  late final web.EventSource source;
  late final StreamController<(String, String)> controller;
  controller = StreamController(
    onListen: () {
      source = web.EventSource(url.toString());
      for (final type in types) {
        source.addEventListener(
          type,
          (web.MessageEvent e) {
            final data = e.data;
            controller.add((type, data.isA<JSString>() ? (data as JSString).toDart : ''));
          }.toJS,
        );
      }
      source.onerror = (web.Event _) {
        source.close();
        controller
          ..addError(const ApiException('The live feed disconnected.'))
          ..close();
      }.toJS;
    },
    onCancel: () => source.close(),
  );
  return controller.stream;
}
