import 'package:json_annotation/json_annotation.dart';

part 'report.g.dart';

@JsonSerializable(fieldRename: FieldRename.snake, createToJson: false)
class DayTotal {
  const DayTotal({required this.date, required this.totalCents, required this.saleCount});

  factory DayTotal.fromJson(Map<String, dynamic> json) => _$DayTotalFromJson(json);

  /// `YYYY-MM-DD` in the shop's time zone.
  final String date;
  final int totalCents;
  final int saleCount;

  DateTime get day => DateTime.parse(date);
}

@JsonSerializable(fieldRename: FieldRename.snake, createToJson: false)
class TopProduct {
  const TopProduct({required this.productId, required this.name, required this.qty, required this.revenueCents});

  factory TopProduct.fromJson(Map<String, dynamic> json) => _$TopProductFromJson(json);

  final String productId;
  final String name;
  final double qty;
  final int revenueCents;
}

/// Revenue in one hour of the shop's day.
@JsonSerializable(fieldRename: FieldRename.snake, createToJson: false)
class HourTotal {
  const HourTotal({required this.hour, required this.totalCents, required this.saleCount});

  factory HourTotal.fromJson(Map<String, dynamic> json) => _$HourTotalFromJson(json);

  /// 0 to 23.
  final int hour;
  final int totalCents;
  final int saleCount;
}

/// One cashier's or one location's share of the sales in a range.
@JsonSerializable(fieldRename: FieldRename.snake, createToJson: false)
class GroupTotal {
  const GroupTotal({
    required this.id,
    required this.name,
    required this.totalCents,
    required this.saleCount,
    required this.itemCount,
  });

  factory GroupTotal.fromJson(Map<String, dynamic> json) => _$GroupTotalFromJson(json);

  final String id;
  final String name;
  final int totalCents;
  final int saleCount;
  final double itemCount;
}

/// What the stock on hand is worth.
@JsonSerializable(fieldRename: FieldRename.snake, createToJson: false)
class StockValue {
  const StockValue({required this.costCents, required this.retailCents, required this.units, required this.products});

  factory StockValue.fromJson(Map<String, dynamic> json) => _$StockValueFromJson(json);

  final int costCents;
  final int retailCents;
  final double units;
  final int products;
}

/// When a product is expected to run out, from its recent sales rate.
@JsonSerializable(fieldRename: FieldRename.snake, createToJson: false)
class StockForecast {
  const StockForecast({
    required this.productId,
    required this.name,
    required this.sku,
    required this.qty,
    required this.reorderLevel,
    required this.soldInWindow,
    required this.avgDaily,
    required this.suggestedOrder,
    this.daysLeft,
    this.stockoutDate,
  });

  factory StockForecast.fromJson(Map<String, dynamic> json) => _$StockForecastFromJson(json);

  final String productId;
  final String name;
  final String sku;
  final double qty;
  final double reorderLevel;
  final double soldInWindow;
  final double avgDaily;

  /// Null when nothing sold in the window.
  final double? daysLeft;
  final String? stockoutDate;
  final double suggestedOrder;
}
