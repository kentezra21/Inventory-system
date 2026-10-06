import 'package:json_annotation/json_annotation.dart';

import 'product.dart';

part 'stock.g.dart';

@JsonSerializable(fieldRename: FieldRename.snake, createToJson: false)
class Location {
  const Location({required this.id, required this.name, required this.kind});

  factory Location.fromJson(Map<String, dynamic> json) => _$LocationFromJson(json);

  final String id;
  final String name;
  final String kind;
}

/// A product's on-hand quantity at one location.
@JsonSerializable(fieldRename: FieldRename.snake, createToJson: false)
class StockLevel {
  const StockLevel({
    required this.productId,
    required this.sku,
    required this.name,
    required this.locationId,
    required this.qty,
    required this.reorderLevel,
    this.updatedAt,
  });

  factory StockLevel.fromJson(Map<String, dynamic> json) => _$StockLevelFromJson(json);

  final String productId;
  final String sku;
  final String name;
  final String locationId;
  final double qty;
  final double reorderLevel;

  /// Null when the product has never had stock at this location.
  final DateTime? updatedAt;

  StockStatus get status => stockStatusOf(qty, reorderLevel);
}

/// Counts of stock-tracked products by status.
@JsonSerializable(fieldRename: FieldRename.snake, createToJson: false)
class StockSummary {
  const StockSummary({required this.tracked, required this.low, required this.out});

  factory StockSummary.fromJson(Map<String, dynamic> json) => _$StockSummaryFromJson(json);

  final int tracked;

  /// At or below the reorder level, including out of stock.
  final int low;
  final int out;
}

class StockLevels {
  const StockLevels({required this.items, required this.summary, required this.locationId});

  final List<StockLevel> items;
  final StockSummary summary;
  final String locationId;
}

enum MovementType {
  receive,
  sale,
  adjust,
  @JsonValue('transfer_in')
  transferIn,
  @JsonValue('transfer_out')
  transferOut,
  @JsonValue('return')
  returned,
}

/// One row of the stock ledger.
@JsonSerializable(fieldRename: FieldRename.snake, createToJson: false)
class StockMovement {
  const StockMovement({
    required this.id,
    required this.productId,
    required this.productName,
    required this.locationId,
    required this.type,
    required this.delta,
    required this.qtyAfter,
    required this.note,
    required this.createdAt,
    this.userId,
    this.userName,
    this.expiryDate,
  });

  factory StockMovement.fromJson(Map<String, dynamic> json) => _$StockMovementFromJson(json);

  final String id;
  final String productId;
  final String productName;
  final String locationId;
  final MovementType type;
  final double delta;

  /// On hand at this location right after the movement.
  final double qtyAfter;
  final String note;
  final String? userId;
  final String? userName;

  /// When received goods expire (YYYY-MM-DD), if recorded.
  final String? expiryDate;
  final DateTime createdAt;
}
