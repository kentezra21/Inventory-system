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

  Map<String, dynamic> toJson() => _$ProductToJson(this);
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
    this.barcodes = const [],
  });

  final String sku;
  final String name;
  final String description;
  final String? categoryId;
  final int priceCents;
  final int costCents;
  final int taxRateBp;
  final bool trackStock;
  final List<String> barcodes;

  Map<String, dynamic> toJson() => _$ProductDraftToJson(this);
}
