// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'product.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

Product _$ProductFromJson(Map<String, dynamic> json) => Product(
  id: json['id'] as String,
  sku: json['sku'] as String,
  name: json['name'] as String,
  description: json['description'] as String,
  categoryId: json['category_id'] as String?,
  priceCents: (json['price_cents'] as num).toInt(),
  costCents: (json['cost_cents'] as num).toInt(),
  taxRateBp: (json['tax_rate_bp'] as num).toInt(),
  trackStock: json['track_stock'] as bool,
  active: json['active'] as bool,
  barcodes: (json['barcodes'] as List<dynamic>)
      .map((e) => e as String)
      .toList(),
  createdAt: DateTime.parse(json['created_at'] as String),
  updatedAt: DateTime.parse(json['updated_at'] as String),
  reorderLevel: (json['reorder_level'] as num?)?.toDouble() ?? 0,
  stockQty: (json['stock_qty'] as num?)?.toDouble() ?? 0,
  unit: json['unit'] as String? ?? 'pcs',
);

Map<String, dynamic> _$ProductToJson(Product instance) => <String, dynamic>{
  'id': instance.id,
  'sku': instance.sku,
  'name': instance.name,
  'description': instance.description,
  'category_id': instance.categoryId,
  'price_cents': instance.priceCents,
  'cost_cents': instance.costCents,
  'tax_rate_bp': instance.taxRateBp,
  'track_stock': instance.trackStock,
  'active': instance.active,
  'barcodes': instance.barcodes,
  'created_at': instance.createdAt.toIso8601String(),
  'updated_at': instance.updatedAt.toIso8601String(),
  'reorder_level': instance.reorderLevel,
  'stock_qty': instance.stockQty,
  'unit': instance.unit,
};

Map<String, dynamic> _$ProductDraftToJson(ProductDraft instance) =>
    <String, dynamic>{
      'sku': instance.sku,
      'name': instance.name,
      'description': instance.description,
      'category_id': ?instance.categoryId,
      'price_cents': instance.priceCents,
      'cost_cents': instance.costCents,
      'tax_rate_bp': instance.taxRateBp,
      'track_stock': instance.trackStock,
      'reorder_level': instance.reorderLevel,
      'barcodes': instance.barcodes,
      'unit': instance.unit,
    };
