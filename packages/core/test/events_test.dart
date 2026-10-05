import 'dart:async';

import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

/// Hands out scripted connections: each is a stream controller the test drives.
class FakeEvents extends EventsApi {
  FakeEvents() : super(Dio());

  final connections = <StreamController<ServerEvent>>[];

  @override
  Stream<ServerEvent> connect() {
    final c = StreamController<ServerEvent>();
    connections.add(c);
    return c.stream;
  }
}

void main() {
  test('parseSse reads events, joins data lines and skips heartbeats', () async {
    final lines = Stream.fromIterable([
      'retry: 3000',
      'event: ready',
      'data: {}',
      '',
      ': ping',
      '',
      'event: sale.created',
      'data: {"total_cents":',
      'data: 2500}',
      '',
    ]);
    final events = <ServerEvent>[];
    await expectLater(parseSse(lines).forEach(events.add), throwsA(isA<ApiException>()));
    expect(events.map((e) => e.type), ['ready', 'sale.created']);
    expect(events.last.data, {'total_cents': 2500});
  });

  group('demo backend stream', () {
    late SessionStore sessions;
    late AuthApi auth;
    late ProductsApi products;
    late SalesApi sales;
    late EventsApi events;

    setUp(() {
      final demo = DemoBackend(latency: Duration.zero, walkInEvery: const Duration(hours: 1));
      sessions = SessionStore(InMemoryTokenStorage());
      final client = ApiClient(
        baseUrl: 'http://demo',
        sessions: sessions,
        dio: Dio()..httpClientAdapter = demo,
        plainDio: Dio()..httpClientAdapter = demo,
      );
      auth = AuthApi(client.dio);
      products = ProductsApi(client.dio);
      sales = SalesApi(client.dio);
      events = EventsApi(client.dio);
    });

    test('announces a sale and the stock it runs out', () async {
      sessions.save(await auth.login('manager@shop.com', 'x'));
      final received = <ServerEvent>[];
      final ready = Completer<void>();
      final sub = events.connect().listen((e) {
        received.add(e);
        if (e.type == ServerEvent.ready) ready.complete();
      });
      await ready.future;

      // Cooking oil opens at 3 with a reorder level of 6: selling 3 runs it out.
      final oil = (await products.byBarcode('6161100440019'))!;
      await sales.create(
        SaleDraft(
          clientSaleId: const Uuid().v4(),
          items: [SaleLineDraft(oil.id, 3)],
          payments: const [Payment(method: PaymentMethod.card, amountCents: 118500)],
        ),
      );
      await pumpEventQueue();
      await sub.cancel();

      expect(received.map((e) => e.type), ['ready', 'sale.created', 'stock.low']);
      final sale = LiveSale.fromJson(received[1].data);
      expect(sale.totalCents, 118500);
      expect(sale.offline, isFalse);
      expect(received[2].data['status'], 'out');
    });

    test('is for managers only', () async {
      sessions.save(await auth.login('cashier@shop.com', 'x'));
      await expectLater(events.connect().first, throwsA(isA<ApiException>()));
    });
  });

  group('LiveEvents', () {
    test('goes live on ready and reconnects after a drop', () async {
      final api = FakeEvents();
      final live = LiveEvents(api, backoff: (_) => Duration.zero);
      final got = <String>[];
      live.events.listen((e) => got.add(e.type));
      expect(live.status.value, LiveStatus.connecting);

      api.connections.single.add(const ServerEvent(ServerEvent.ready, {}));
      await pumpEventQueue();
      expect(live.status.value, LiveStatus.live);

      api.connections.single.add(const ServerEvent(ServerEvent.saleCreated, {}));
      api.connections.single.addError(const ApiException('dropped'));
      await pumpEventQueue();
      expect(api.connections, hasLength(2));
      expect(live.status.value, LiveStatus.reconnecting);

      api.connections.last.add(const ServerEvent(ServerEvent.ready, {}));
      await pumpEventQueue();
      expect(live.status.value, LiveStatus.live);
      // The first ready is swallowed; the second says "you may have missed some".
      expect(got, [ServerEvent.saleCreated, LiveEvents.reconnected]);

      live.dispose();
      await pumpEventQueue();
      expect(api.connections.last.hasListener, isFalse);
    });

    test('stays off when disabled', () async {
      final api = FakeEvents();
      final live = LiveEvents(api, enabled: false);
      await pumpEventQueue();
      expect(api.connections, isEmpty);
      expect(live.status.value, LiveStatus.off);
      live.dispose();
    });
  });
}
