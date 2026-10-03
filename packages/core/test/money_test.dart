import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('formatCents', () {
    expect(formatCents(0), '0.00');
    expect(formatCents(5), '0.05');
    expect(formatCents(123456789), '1,234,567.89');
    expect(formatCents(-250, symbol: 'KES '), '-KES 2.50');
  });

  test('parseCents', () {
    expect(parseCents('12'), 1200);
    expect(parseCents('12.5'), 1250);
    expect(parseCents('1,234.56'), 123456);
    expect(parseCents('1.234'), isNull);
    expect(parseCents('abc'), isNull);
    expect(parseCents('-1'), isNull);
  });
}
