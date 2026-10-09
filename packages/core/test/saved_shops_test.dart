import 'dart:convert';

import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('an owner’s shops are saved, each with its own data on the device', () async {
    final storage = InMemoryTokenStorage();
    final c = ProviderContainer(
      overrides: [
        savedShopsStorageProvider.overrideWithValue(storage),
        serverAddressStorageProvider.overrideWithValue(InMemoryTokenStorage()),
      ],
    );
    addTearDown(c.dispose);
    final shops = c.read(savedShopsProvider.notifier);

    await shops.remember('http://192.168.1.20:8080', email: 'jane@shop.co.ke');
    await shops.remember('http://10.0.0.5:8080', name: 'Kilimani');
    await shops.remember('http://192.168.1.20:8080', name: 'Westlands');
    final list = c.read(savedShopsProvider);
    expect(list.map((s) => (s.label, s.email, s.localKey)), [
      ('Westlands', 'jane@shop.co.ke', ''), // the first keeps the till's existing data
      ('Kilimani', '', '10_0_0_5_8080'),
    ]);
    expect(jsonDecode((await storage.read())!), hasLength(2));

    await c.read(serverAddressProvider.notifier).switchTo('http://10.0.0.5:8080');
    expect(c.read(currentShopProvider)?.name, 'Kilimani');

    // A fresh start reads the list back.
    final again = ProviderContainer(overrides: [savedShopsStorageProvider.overrideWithValue(storage)]);
    addTearDown(again.dispose);
    await again.read(savedShopsProvider.notifier).load();
    expect(again.read(savedShopsProvider).map((s) => s.url), ['http://192.168.1.20:8080', 'http://10.0.0.5:8080']);

    await shops.forget('http://192.168.1.20:8080');
    expect(c.read(savedShopsProvider).map((s) => s.label), ['Kilimani']);
    await shops.remember('http://192.168.1.21:8080');
    expect(c.read(savedShopsProvider).last.localKey, '', reason: 'the first data name is free again');
  });
}
