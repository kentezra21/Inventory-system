// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'stock.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

Location _$LocationFromJson(Map<String, dynamic> json) => Location(
  id: json['id'] as String,
  name: json['name'] as String,
  kind: json['kind'] as String,
);

StockLevel _$StockLevelFromJson(Map<String, dynamic> json) => StockLevel(
  productId: json['product_id'] as String,
  sku: json['sku'] as String,
  name: json['name'] as String,
  locationId: json['location_id'] as String,
  qty: (json['qty'] as num).toDouble(),
  reorderLevel: (json['reorder_level'] as num).toDouble(),
  updatedAt: json['updated_at'] == null
      ? null
      : DateTime.parse(json['updated_at'] as String),
);

StockSummary _$StockSummaryFromJson(Map<String, dynamic> json) => StockSummary(
  tracked: (json['tracked'] as num).toInt(),
  low: (json['low'] as num).toInt(),
  out: (json['out'] as num).toInt(),
);

StockMovement _$StockMovementFromJson(Map<String, dynamic> json) =>
    StockMovement(
      id: json['id'] as String,
      productId: json['product_id'] as String,
      productName: json['product_name'] as String,
      locationId: json['location_id'] as String,
      type: $enumDecode(_$MovementTypeEnumMap, json['type']),
      delta: (json['delta'] as num).toDouble(),
      qtyAfter: (json['qty_after'] as num).toDouble(),
      note: json['note'] as String,
      createdAt: DateTime.parse(json['created_at'] as String),
      userId: json['user_id'] as String?,
      userName: json['user_name'] as String?,
      expiryDate: json['expiry_date'] as String?,
    );

const _$MovementTypeEnumMap = {
  MovementType.receive: 'receive',
  MovementType.sale: 'sale',
  MovementType.adjust: 'adjust',
  MovementType.transferIn: 'transfer_in',
  MovementType.transferOut: 'transfer_out',
  MovementType.returned: 'return',
};
