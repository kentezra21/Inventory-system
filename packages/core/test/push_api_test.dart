import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Dio as(DemoBackend demo, String role) =>
      Dio(BaseOptions(baseUrl: 'http://demo', headers: {'Authorization': 'Bearer demo.$role'}))
        ..httpClientAdapter = demo;

  test('sales alerts: on for the owner, off for managers, and each phone can change', () async {
    final demo = DemoBackend(latency: Duration.zero);
    final owner = PushApi(as(demo, 'owner'));
    final manager = PushApi(as(demo, 'manager'));

    expect(await owner.register('owner-phone', platform: 'android'), isTrue);
    expect(await manager.register('manager-phone', platform: 'android'), isFalse);

    expect(await manager.register('manager-phone', platform: 'android', sales: true), isTrue);
    expect(await manager.register('manager-phone', platform: 'android'), isTrue, reason: 'the choice is kept');
    expect(await owner.register('owner-phone', platform: 'android', sales: false), isFalse);

    await owner.unregister('owner-phone');
    expect(demo.pushDevices, {'manager-phone'});
    expect(PushApi(as(demo, 'cashier')).register('till-phone', platform: 'android'), throwsA(isA<ApiException>()));
  });
}
