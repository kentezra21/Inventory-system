import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/sale.dart';
import 'api_exception.dart';
import 'event_source_stub.dart' if (dart.library.js_interop) 'event_source_web.dart';

/// One message from the live event stream (`GET /events/stream`).
class ServerEvent {
  const ServerEvent(this.type, this.data);

  /// `ready`, `sale.created`, `stock.low` or `sync.completed`.
  final String type;
  final Map<String, dynamic> data;

  static const ready = 'ready';
  static const saleCreated = 'sale.created';
  static const stockLow = 'stock.low';
  static const syncCompleted = 'sync.completed';

  /// The event types a client listens for (browsers must name them).
  static const types = [ready, saleCreated, stockLow, syncCompleted];

  @override
  String toString() => 'ServerEvent($type, $data)';
}

/// A sale as announced on the stream: enough for a feed row.
class LiveSale {
  const LiveSale({
    required this.saleId,
    required this.receiptNo,
    required this.cashierName,
    required this.totalCents,
    required this.itemCount,
    required this.offline,
    required this.createdAt,
  });

  factory LiveSale.fromJson(Map<String, dynamic> json) => LiveSale(
    saleId: json['sale_id'] as String,
    receiptNo: (json['receipt_no'] as num).toInt(),
    cashierName: json['cashier_name'] as String? ?? '',
    totalCents: (json['total_cents'] as num).toInt(),
    itemCount: (json['item_count'] as num?)?.toDouble() ?? 0,
    offline: json['offline'] == true,
    createdAt: DateTime.parse(json['created_at'] as String).toLocal(),
  );

  factory LiveSale.fromSale(Sale s) => LiveSale(
    saleId: s.id,
    receiptNo: s.receiptNo,
    cashierName: s.cashierName,
    totalCents: s.totalCents,
    itemCount: s.itemCount,
    offline: false,
    createdAt: s.createdAt.toLocal(),
  );

  final String saleId;
  final int receiptNo;
  final String cashierName;
  final int totalCents;
  final double itemCount;

  /// Made while the till was offline and uploaded later.
  final bool offline;
  final DateTime createdAt;
}

/// Opens the owner/manager live event stream.
///
/// Each call to [connect] opens one connection. The stream ends (with an
/// error) when the connection drops; [LiveEvents] reconnects.
class EventsApi {
  /// [browser] uses the browser's EventSource (needed on the web, where dio
  /// can't stream a response); otherwise the response is streamed with dio.
  const EventsApi(this._dio, {this.browser = false});

  final Dio _dio;
  final bool browser;

  /// A silent connection is presumed dead after this long. The server sends
  /// a heartbeat every 25 s.
  static const idleTimeout = Duration(seconds: 60);

  Stream<ServerEvent> connect() => _open(browser ? _browser : _streamed);

  /// Opens the connection when listened to; cancelling the subscription
  /// aborts the request or closes the connection straight away.
  Stream<ServerEvent> _open(Future<Stream<ServerEvent>> Function(CancelToken) open) {
    final cancel = CancelToken();
    StreamSubscription<ServerEvent>? sub;
    late final StreamController<ServerEvent> out;
    out = StreamController(
      onListen: () async {
        try {
          final events = await open(cancel);
          if (cancel.isCancelled) return;
          sub = events.listen(out.add, onError: out.addError, onDone: out.close);
        } on DioException catch (e) {
          if (cancel.isCancelled) return;
          out
            ..addError(ApiException.fromDio(e))
            ..close();
        } catch (e) {
          if (cancel.isCancelled) return;
          out
            ..addError(e)
            ..close();
        }
      },
      onCancel: () {
        cancel.cancel();
        return sub?.cancel();
      },
    );
    return out.stream;
  }

  Future<Stream<ServerEvent>> _streamed(CancelToken cancel) async {
    final res = await _dio.get<ResponseBody>(
      '/events/stream',
      cancelToken: cancel,
      options: Options(
        responseType: ResponseType.stream,
        receiveTimeout: Duration.zero, // the idle timeout below covers it
        headers: {'Accept': 'text/event-stream'},
      ),
    );
    final lines = res.data!.stream
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .timeout(idleTimeout, onTimeout: (sink) => sink.addError(const ApiException('The live feed went quiet.')));
    return parseSse(lines);
  }

  Future<Stream<ServerEvent>> _browser(CancelToken cancel) async {
    final res = await _dio.post<Map<String, dynamic>>('/events/token', cancelToken: cancel);
    final token = res.data!['token'] as String;
    final url = Uri.parse('${_dio.options.baseUrl}/events/stream').replace(queryParameters: {'token': token});
    return openEventSource(url, ServerEvent.types).map((m) => ServerEvent(m.$1, _decode(m.$2)));
  }
}

/// Parses `text/event-stream` lines into events. Comments (heartbeats) and
/// fields other than `event` and `data` are ignored. The stream ends with an
/// error when the server closes it, since a healthy stream never ends.
Stream<ServerEvent> parseSse(Stream<String> lines) {
  String? type;
  final data = <String>[];
  return lines.transform(
    StreamTransformer.fromHandlers(
      handleData: (line, sink) {
        if (line.isEmpty) {
          if (data.isNotEmpty || type != null) sink.add(ServerEvent(type ?? 'message', _decode(data.join('\n'))));
          type = null;
          data.clear();
        } else if (!line.startsWith(':')) {
          final i = line.indexOf(':');
          final field = i < 0 ? line : line.substring(0, i);
          var value = i < 0 ? '' : line.substring(i + 1);
          if (value.startsWith(' ')) value = value.substring(1);
          if (field == 'event') type = value;
          if (field == 'data') data.add(value);
        }
      },
      handleDone: (sink) {
        sink
          ..addError(const ApiException('The live feed disconnected.'))
          ..close();
      },
    ),
  );
}

Map<String, dynamic> _decode(String raw) {
  try {
    final v = jsonDecode(raw);
    return v is Map<String, dynamic> ? v : const {};
  } on FormatException {
    return const {};
  }
}
