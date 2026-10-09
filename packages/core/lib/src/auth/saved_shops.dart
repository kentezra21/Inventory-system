import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/server_address.dart';
import '../config.dart';
import '../license/license.dart';
import 'providers.dart';
import 'session_store.dart';

/// A shop this device has signed in to. An owner with several shops keeps
/// them all here and switches between them; each keeps its own session (and,
/// in the POS, its own offline sales).
class SavedShop {
  const SavedShop({required this.url, required this.name, this.email = '', required this.localKey});

  factory SavedShop.fromJson(Map<String, dynamic> j) => SavedShop(
    url: j['url'] as String,
    name: j['name'] as String? ?? '',
    email: j['email'] as String? ?? '',
    localKey: j['local_key'] as String? ?? '',
  );

  /// The shop server's origin, e.g. `http://192.168.1.20:8080`.
  final String url;

  /// The shop's name, or its address until the name is known.
  final String name;

  /// Who last signed in there from this device.
  final String email;

  /// Names this shop's data on the device (the POS's offline database). The
  /// first shop keeps the name used before there could be several ('').
  final String localKey;

  /// The address without `http://`, for showing.
  String get address => url.replaceFirst(RegExp('^https?://'), '');

  String get label => name.isEmpty ? address : name;

  SavedShop copyWith({String? name, String? email}) =>
      SavedShop(url: url, name: name ?? this.name, email: email ?? this.email, localKey: localKey);

  Map<String, dynamic> toJson() => {'url': url, 'name': name, 'email': email, 'local_key': localKey};
}

/// Where the list of shops is kept on this device.
final savedShopsStorageProvider = Provider<TokenStorage?>(
  (ref) => SecureTokenStorage(key: ApiConfig.demoMode ? 'demo_saved_shops' : 'saved_shops'),
);

/// The shops this device has signed in to, in the order they were added.
/// Only phones and PCs set up with a server address keep a list; web apps
/// opened from a shop's server belong to that shop.
final savedShopsProvider = NotifierProvider<SavedShops, List<SavedShop>>(SavedShops.new);

/// The saved shop the app is talking to now, if it has been signed in to.
final currentShopProvider = Provider<SavedShop?>((ref) {
  final url = ref.watch(serverAddressProvider);
  for (final s in ref.watch(savedShopsProvider)) {
    if (s.url == url) return s;
  }
  return null;
});

class SavedShops extends Notifier<List<SavedShop>> {
  @override
  List<SavedShop> build() => const [];

  /// Reads the saved list; call once at start-up.
  Future<void> load() async {
    if (!ServerAddress.changeable) return;
    try {
      final raw = await ref.read(savedShopsStorageProvider)?.read();
      if (raw == null) return;
      state = [for (final j in jsonDecode(raw) as List) SavedShop.fromJson(j as Map<String, dynamic>)];
    } catch (_) {
      // No secure storage, or an unreadable list: start without one.
    }
  }

  /// Adds the shop at [url] (or updates it) after someone signs in there.
  Future<SavedShop> remember(String url, {String? name, String? email}) async {
    final i = state.indexWhere((s) => s.url == url);
    final SavedShop shop;
    if (i >= 0) {
      shop = state[i].copyWith(name: (name ?? '').isEmpty ? null : name, email: email);
      state = [...state]..[i] = shop;
    } else {
      shop = SavedShop(url: url, name: name ?? '', email: email ?? '', localKey: _newLocalKey(url));
      state = [...state, shop];
    }
    await _save();
    return shop;
  }

  /// Looks up the name of the shop at [url] when it's the one the app is
  /// talking to: the name it was signed up with, or its receipt name.
  Future<void> refreshName(String url) async {
    if (ref.read(serverAddressProvider) != url || !state.any((s) => s.url == url)) return;
    var name = '';
    try {
      name = (await ref.read(licenseApiProvider).activation()).shopName;
      if (name.isEmpty) name = (await ref.read(settingsApiProvider).receipt()).shopName;
    } catch (_) {
      return; // offline: keep the name we have
    }
    if (!ref.mounted) return;
    final i = state.indexWhere((s) => s.url == url);
    if (name.trim().isEmpty || i < 0 || state[i].name == name.trim()) return;
    state = [...state]..[i] = state[i].copyWith(name: name.trim());
    await _save();
  }

  /// Drops a shop from the list. Its session is signed out.
  Future<void> forget(String url) async {
    state = [
      for (final s in state)
        if (s.url != url) s,
    ];
    await _save();
    try {
      await sessionStorageFor(url).delete();
    } catch (_) {}
  }

  String _newLocalKey(String url) {
    if (!state.any((s) => s.localKey.isEmpty)) return '';
    final base = url.replaceFirst(RegExp('^https?://'), '').replaceAll(RegExp('[^A-Za-z0-9]+'), '_');
    var key = base;
    for (var n = 2; state.any((s) => s.localKey == key); n++) {
      key = '${base}_$n';
    }
    return key;
  }

  Future<void> _save() async {
    try {
      await ref.read(savedShopsStorageProvider)?.write(jsonEncode([for (final s in state) s.toJson()]));
    } catch (_) {}
  }
}

/// The session storage of the shop at [url]. Sessions are kept per shop, so
/// switching shops doesn't sign anyone out. A session saved before there
/// could be several shops is moved to the shop the device was set up with.
TokenStorage sessionStorageFor(String url) => _ShopSessionStorage(url);

class _ShopSessionStorage implements TokenStorage {
  _ShopSessionStorage(String url) : _own = SecureTokenStorage(key: 'auth_session@$url'), _legacy = SecureTokenStorage();

  final TokenStorage _own;
  final TokenStorage _legacy;

  @override
  Future<String?> read() async {
    final own = await _own.read();
    if (own != null) return own;
    final old = await _legacy.read();
    if (old != null) {
      await _own.write(old);
      await _legacy.delete();
    }
    return old;
  }

  @override
  Future<void> write(String value) => _own.write(value);

  @override
  Future<void> delete() => _own.delete();
}
