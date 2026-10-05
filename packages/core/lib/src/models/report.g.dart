// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'report.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

DayTotal _$DayTotalFromJson(Map<String, dynamic> json) => DayTotal(
  date: json['date'] as String,
  totalCents: (json['total_cents'] as num).toInt(),
  saleCount: (json['sale_count'] as num).toInt(),
);

TopProduct _$TopProductFromJson(Map<String, dynamic> json) => TopProduct(
  productId: json['product_id'] as String,
  name: json['name'] as String,
  qty: (json['qty'] as num).toDouble(),
  revenueCents: (json['revenue_cents'] as num).toInt(),
);

HourTotal _$HourTotalFromJson(Map<String, dynamic> json) => HourTotal(
  hour: (json['hour'] as num).toInt(),
  totalCents: (json['total_cents'] as num).toInt(),
  saleCount: (json['sale_count'] as num).toInt(),
);

GroupTotal _$GroupTotalFromJson(Map<String, dynamic> json) => GroupTotal(
  id: json['id'] as String,
  name: json['name'] as String,
  totalCents: (json['total_cents'] as num).toInt(),
  saleCount: (json['sale_count'] as num).toInt(),
  itemCount: (json['item_count'] as num).toDouble(),
);

StockValue _$StockValueFromJson(Map<String, dynamic> json) => StockValue(
  costCents: (json['cost_cents'] as num).toInt(),
  retailCents: (json['retail_cents'] as num).toInt(),
  units: (json['units'] as num).toDouble(),
  products: (json['products'] as num).toInt(),
);

StockForecast _$StockForecastFromJson(Map<String, dynamic> json) =>
    StockForecast(
      productId: json['product_id'] as String,
      name: json['name'] as String,
      sku: json['sku'] as String,
      qty: (json['qty'] as num).toDouble(),
      reorderLevel: (json['reorder_level'] as num).toDouble(),
      soldInWindow: (json['sold_in_window'] as num).toDouble(),
      avgDaily: (json['avg_daily'] as num).toDouble(),
      suggestedOrder: (json['suggested_order'] as num).toDouble(),
      daysLeft: (json['days_left'] as num?)?.toDouble(),
      stockoutDate: json['stockout_date'] as String?,
    );
