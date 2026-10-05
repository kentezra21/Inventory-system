import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/providers.dart';
import '../config.dart';
import 'events_api.dart';

enum LiveStatus {
  /// Not connecting: signed out, or a role without the dashboard.
  off,
  connecting,
  live,

  /// The connection dropped; retrying with backoff.
  reconnecting,
}

/// Keeps the live event stream connected, reconnecting with backoff, and
/// re-broadcasts its events to any number of listeners.
///
/// After a reconnect it emits a [reconnected] event instead of `ready`:
/// events may have been missed while it was down, so listeners should
/// re-fetch what they show.
class LiveEvents {
  LiveEvents(this._api, {bool enabled = true, this.backoff = defaultBackoff}) {
    if (enabled) unawaited(_run());
  }

  /// Synthetic event: the stream is back after a drop.
  static const reconnected = 'reconnected';

  static Duration defaultBackoff(int attempt) =>
      const [1, 2, 5, 10, 30].map((s) => Duration(seconds: s)).elementAt(attempt.clamp(0, 4));

  final EventsApi _api;
  final Duration Function(int attempt) backoff;

  final _events = StreamController<ServerEvent>.broadcast();
  final status = ValueNotifier(LiveStatus.off);

  StreamSubscription<ServerEvent>? _sub;
  Completer<void>? _wait;
  Timer? _timer;
  var _disposed = false;

  Stream<ServerEvent> get events => _events.stream;

  Future<void> _run() async {
    var attempt = 0;
    var wasLive = false;
    while (!_disposed) {
      status.value = wasLive || attempt > 0 ? LiveStatus.reconnecting : LiveStatus.connecting;
      final done = _wait = Completer<void>();
      _sub = _api.connect().listen(
        (e) {
          if (e.type == ServerEvent.ready) {
            attempt = 0;
            status.value = LiveStatus.live;
            if (wasLive) _events.add(const ServerEvent(reconnected, {}));
            wasLive = true;
          } else {
            _events.add(e);
          }
        },
        onError: (Object _) => _finish(done),
        onDone: () => _finish(done),
        cancelOnError: true,
      );
      await done.future;
      if (_disposed) break;
      status.value = LiveStatus.reconnecting;
      final pause = _wait = Completer<void>();
      _timer = Timer(backoff(attempt++), () => _finish(pause));
      await pause.future;
    }
  }

  void _finish(Completer<void> c) {
    if (!c.isCompleted) c.complete();
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    unawaited(_sub?.cancel());
    final w = _wait;
    if (w != null) _finish(w);
    unawaited(_events.close());
  }
}

/// The connection state, for a "Live" indicator.
final liveStatusProvider = NotifierProvider<LiveStatusNotifier, LiveStatus>(LiveStatusNotifier.new);

class LiveStatusNotifier extends Notifier<LiveStatus> {
  @override
  LiveStatus build() {
    final status = ref.watch(liveEventsProvider).status;
    void update() => state = status.value;
    status.addListener(update);
    ref.onDispose(() => status.removeListener(update));
    return status.value;
  }
}

final eventsApiProvider = Provider<EventsApi>(
  (ref) => EventsApi(ref.watch(apiClientProvider).dio, browser: kIsWeb && !ApiConfig.demoMode),
);

/// The live event stream for the signed-in owner, admin or manager. Other
/// roles (and signed-out users) get a connection that stays [LiveStatus.off].
final liveEventsProvider = Provider<LiveEvents>((ref) {
  final role = ref.watch(authControllerProvider.select((s) => (s.value?.user.id, s.value?.user.role)));
  final live = LiveEvents(ref.watch(eventsApiProvider), enabled: role.$2?.canViewDashboard ?? false);
  ref.onDispose(live.dispose);
  return live;
});
