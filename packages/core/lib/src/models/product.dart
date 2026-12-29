import 'package:json_annotation/json_annotation.dart';

part 'product.g.dart';

/// A catalog product. Money is in minor units (cents); tax in basis points.
@JsonSerializable(fieldRename: FieldRename.snake)
class Product {
  const Product({
    required this.id,
    required this.sku,
    required this.name,
    required this.description,
    required this.categoryId,
    required this.priceCents,
    required this.costCents,
    required this.taxRateBp,
    required this.trackStock,
    required this.active,
    required this.barcodes,
    required this.createdAt,
    required this.updatedAt,
    this.reorderLevel = 0,
    this.stockQty = 0,
    this.unit = 'pcs',
  });

  factory Product.fromJson(Map<String, dynamic> json) => _$ProductFromJson(json);

  final String id;
  final String sku;
  final String name;
  final String description;
  final String? categoryId;
  final int priceCents;
  final int costCents;
  final int taxRateBp;
  final bool trackStock;
  final bool active;
  final List<String> barcodes;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Stock is low at or below this on-hand quantity; 0 means no threshold.
  @JsonKey(defaultValue: 0)
  final double reorderLevel;

  /// On hand, summed across locations.
  @JsonKey(defaultValue: 0)
  final double stockQty;

  /// What it's sold and counted in: one of [unitCodes]. Anything but
  /// pieces takes decimals (2.5 m).
  @JsonKey(defaultValue: 'pcs')
  final String unit;

  StockStatus get stockStatus => stockStatusOf(stockQty, reorderLevel);

  Map<String, dynamic> toJson() => _$ProductToJson(this);
}

enum StockStatus { inStock, low, out }

/// Out at zero or below; low at or below a non-zero reorder level.
StockStatus stockStatusOf(double qty, double reorderLevel) {
  if (qty <= 0) return StockStatus.out;
  if (qty <= reorderLevel) return StockStatus.low;
  return StockStatus.inStock;
}

/// Fields for creating a product.
@JsonSerializable(fieldRename: FieldRename.snake, includeIfNull: false, createFactory: false)
class ProductDraft {
  const ProductDraft({
    required this.sku,
    required this.name,
    required this.priceCents,
    this.description = '',
    this.categoryId,
    this.costCents = 0,
    this.taxRateBp = 0,
    this.trackStock = true,
    this.reorderLevel = 0,
    this.barcodes = const [],
    this.unit = 'pcs',
  });

  final String sku;
  final String name;
  final String description;
  final String? categoryId;
  final int priceCents;
  final int costCents;
  final int taxRateBp;
  final bool trackStock;
  final double reorderLevel;
  final List<String> barcodes;
  final String unit;

  Map<String, dynamic> toJson() => _$ProductDraftToJson(this);
}
