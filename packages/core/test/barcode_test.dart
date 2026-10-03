import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('normalizeBarcode', () {
    test('trims scanner suffixes', () {
      expect(normalizeBarcode(' 5901234123457\r\n'), '5901234123457');
    });
    test('rejects empty, inner whitespace and overlong values', () {
      expect(normalizeBarcode('  '), isNull);
      expect(normalizeBarcode('ABC 123'), isNull);
      expect(normalizeBarcode('1' * 65), isNull);
    });
  });

  group('WedgeBuffer', () {
    final t0 = DateTime(2026);
    Duration ms(int n) => Duration(milliseconds: n);

    test('fast keys followed by Enter are a scan', () {
      final b = WedgeBuffer();
      var t = t0;
      for (final c in '5901234123457'.split('')) {
        b.add(c, t);
        t = t.add(ms(5));
      }
      expect(b.enter(t), '5901234123457');
    });

    test('slow (human) typing is not a scan', () {
      final b = WedgeBuffer();
      var t = t0;
      for (final c in '12345'.split('')) {
        b.add(c, t);
        t = t.add(ms(200));
      }
      expect(b.enter(t), isNull);
    });

    test('a pause resets the buffer', () {
      final b = WedgeBuffer();
      b.add('9', t0);
      var t = t0.add(ms(500));
      for (final c in '1234'.split('')) {
        b.add(c, t);
        t = t.add(ms(5));
      }
      expect(b.enter(t), '1234');
    });

    test('too short is ignored', () {
      final b = WedgeBuffer()..add('1', t0);
      expect(b.enter(t0.add(ms(5))), isNull);
    });
  });
}
