import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'local_db.dart';

/// The till's offline copy of the catalog and its unsent sales. Each shop
/// saved on the device has its own, so switching shops never mixes them.
final localDbProvider = Provider<LocalDb>((ref) {
  final key = ref.watch(currentShopProvider.select((s) => s?.localKey ?? ''));
  final db = LocalDb.open(ApiConfig.demoMode ? 'pos_demo' : (key.isEmpty ? 'pos' : 'pos_$key'));
  ref.onDispose(db.close);
  return db;
});

/// Whether the device has a network connection at all. It can't tell whether
/// the server is reachable; [SyncStatus.online] tracks that.
final connectivityProvider = StreamProvider<bool>((ref) async* {
  bool up(List<ConnectivityResult> r) => r.any((c) => c != ConnectivityResult.none);
  final c = Connectivity();
  yield up(await c.checkConnectivity());
  yield* c.onConnectivityChanged.map(up);
});

/// Sales on this till that the server doesn't have yet, oldest first.
final outboxProvider = StreamProvider<List<OutboxSale>>((ref) => ref.watch(localDbProvider).watchOutbox());

class SyncStatus {
  const SyncStatus({this.online = true, this.syncing = false, this.catalogReady = false, this.lastSynced, this.error});

  /// False once the server couldn't be reached, until it can again.
  final bool online;
  final bool syncing;

  /// The till has a catalog to sell from.
  final bool catalogReady;
  final DateTime? lastSynced;

  /// Why the last sync failed, if it did.
  final String? error;

  SyncStatus copyWith({bool? online, bool? syncing, bool? catalogReady, DateTime? lastSynced, String? error}) =>
      SyncStatus(
        online: online ?? this.online,
        syncing: syncing ?? this.syncing,
        catalogReady: catalogReady ?? this.catalogReady,
        lastSynced: lastSynced ?? this.lastSynced,
        error: error,
      );
}

final syncProvider = NotifierProvider<SyncController, SyncStatus>(SyncController.new);

/// Keeps the till in step with the server while someone is signed in: on
/// start, when the network comes back, every few minutes, and after each
/// sale. It uploads waiting sales first, then pulls catalog changes and stock.
/// Failures retry with exponential backoff.
class SyncController extends Notifier<SyncStatus> {
  static const interval = Duration(minutes: 2);
  static const uploadBatch = 20;

  Timer? _timer;
  Timer? _retry;
  var _failures = 0;
  Future<void>? _running;
  var _again = false;

  @override
  SyncStatus build() {
    final session = ref.watch(authControllerProvider).value;
    ref.onDispose(() {
      _timer?.cancel();
      _retry?.cancel();
    });
    if (session == null) return const SyncStatus();

    _timer = Timer.periodic(interval, (_) => sync());
    ref.listen(connectivityProvider, (prev, next) {
      final up = next.value;
      if (up == true && prev?.value != true) {
        sync();
      } else if (up == false) {
        state = state.copyWith(online: false, error: 'No network connection');
      }
    });
    Future.microtask(() async {
      final ready = await ref.read(localDbProvider).productCount() > 0;
      if (ref.mounted) state = state.copyWith(catalogReady: ready, error: state.error);
      await sync();
    });
    return const SyncStatus();
  }

  User? get _user => ref.read(authControllerProvider).value?.user;

  /// Runs a full sync, or queues one more if a sync is already running.
  Future<void> sync() {
    if (_running != null) {
      _again = true;
      return _running!;
    }
    return _running = _loop().whenComplete(() => _running = null);
  }

  Future<void> _loop() async {
    do {
      _again = false;
      await _syncOnce();
    } while (_again && ref.mounted);
  }

  Future<void> _syncOnce() async {
    if (_user == null || !ref.mounted) return;
    state = state.copyWith(syncing: true, error: state.error);
    try {
      await _upload();
      await _pullCatalog();
      await ref.read(localDbProvider).applyStock(await ref.read(syncApiProvider).stock());
      final now = DateTime.now();
      await ref.read(localDbProvider).setValue(LocalDb.lastSyncKey, now.toIso8601String());
      _failures = 0;
      _retry?.cancel();
      if (ref.mounted) state = state.copyWith(online: true, syncing: false, catalogReady: true, lastSynced: now);
    } on ApiException catch (e) {
      _failed(e);
    }
  }

  void _failed(ApiException e) {
    if (!ref.mounted) return;
    state = state.copyWith(online: !e.isNetworkError, syncing: false, error: e.message);
    _failures++;
    _retry?.cancel();
    // 15 s, 30 s, 1 min, … up to the regular interval.
    final wait = Duration(seconds: min(15 * pow(2, _failures - 1).toInt(), interval.inSeconds));
    _retry = Timer(wait, sync);
  }

  /// Cashiers upload only their own sales; managers and above upload
  /// everyone's, so a till's backlog clears once any manager signs in.
  String? get _uploadFor {
    final user = _user!;
    return user.role.canViewDashboard ? null : user.id;
  }

  Future<void> _upload() async {
    final db = ref.read(localDbProvider);
    while (true) {
      final batch = await db.pending(cashierId: _uploadFor, limit: uploadBatch);
      if (batch.isEmpty) return;
      await _send(batch);
      if (batch.length < uploadBatch) return;
    }
  }

  Future<List<UploadResult>> _send(List<OutboxSale> rows, {Duration? timeout}) async {
    final db = ref.read(localDbProvider);
    final drafts = [for (final r in rows) SaleDraft.fromJson(jsonDecode(r.payload) as Map<String, dynamic>)];
    try {
      final results = await ref.read(syncApiProvider).uploadSales(drafts, timeout: timeout);
      await db.markUploaded([
        for (final r in results)
          if (r.recorded) r.clientSaleId,
      ]);
      for (final r in results.where((r) => !r.recorded)) {
        await db.markRejected(r.clientSaleId, r.error ?? 'Rejected by the server');
      }
      return results;
    } on ApiException catch (e) {
      await db.markFailed(rows.map((r) => r.clientSaleId), e.message);
      rethrow;
    }
  }

  Future<void> _pullCatalog() async {
    final db = ref.read(localDbProvider);
    final api = ref.read(syncApiProvider);
    var cursor = await db.value(LocalDb.catalogCursorKey) ?? '';
    while (true) {
      final page = await api.catalog(since: cursor);
      await db.applyCatalog(page.items, page.nextCursor);
      cursor = page.nextCursor;
      if (!page.hasMore) return;
    }
  }

  /// Tries to upload one sale straight after checkout, giving up quickly on
  /// a bad connection; the regular sync picks it up later. Returns the
  /// recorded sale, or null if it is still waiting.
  Future<UploadResult?> uploadNow(String clientSaleId) async {
    if (ref.read(connectivityProvider).value == false) return null;
    final row = await ref.read(localDbProvider).outboxSale(clientSaleId);
    if (row == null) return null;
    try {
      final results = await _send([row], timeout: const Duration(seconds: 6));
      if (ref.mounted) state = state.copyWith(online: true, error: null);
      return results.firstOrNull;
    } on ApiException catch (e) {
      _failed(e);
      return null;
    }
  }

  /// Looks up a barcode the local catalog doesn't know, in case the product
  /// was added since the last sync. Null when it isn't found or the server
  /// can't be reached.
  Future<Product?> lookUpOnline(String code) async {
    try {
      final p = await ref.read(productsApiProvider).byBarcode(code);
      if (p != null) await ref.read(localDbProvider).upsertProduct(p);
      return p;
    } on ApiException catch (e) {
      if (e.isNetworkError) _failed(e);
      return null;
    }
  }

  Future<void> retryRejected() async {
    await ref.read(localDbProvider).retryRejected();
    await sync();
  }
}
