import 'package:json_annotation/json_annotation.dart';

import 'product.dart';

part 'sale.g.dart';

/// [credit]: the customer owes it and pays it off later (Pro).
enum PaymentMethod { cash, card, mobile, other, credit }

/// How much of a sale has been paid: [unpaid] while all of it is owed on
/// credit, [partial] while some is, [paid] once nothing is.
enum PaymentStatus { paid, partial, unpaid }

/// Money received later against a sale made on credit.
@JsonSerializable(fieldRename: FieldRename.snake, createToJson: false)
class CreditPayment {
  const CreditPayment({
    required this.id,
    required this.method,
    required this.amountCents,
    required this.createdAt,
    this.reference = '',
    this.receivedBy = '',
  });

  factory CreditPayment.fromJson(Map<String, dynamic> json) => _$CreditPaymentFromJson(json);

  final String id;
  final PaymentMethod method;
  final int amountCents;
  @JsonKey(defaultValue: '')
  final String reference;
  @JsonKey(defaultValue: '')
  final String receivedBy;
  final DateTime createdAt;
}

@JsonSerializable(fieldRename: FieldRename.snake)
class SaleItem {
  const SaleItem({
    required this.productId,
    required this.name,
    required this.qty,
    required this.unitPriceCents,
    required this.taxRateBp,
    required this.lineTotalCents,
    this.unit = 'pcs',
  });

  factory SaleItem.fromJson(Map<String, dynamic> json) => _$SaleItemFromJson(json);

  final String productId;
  final String name;
  final double qty;

  /// The product's unit when it was sold (pcs, m, kg…).
  @JsonKey(defaultValue: 'pcs')
  final String unit;
  final int unitPriceCents;
  final int taxRateBp;

  /// Before the sale-level discount.
  final int lineTotalCents;

  Map<String, dynamic> toJson() => _$SaleItemToJson(this);
}

@JsonSerializable(fieldRename: FieldRename.snake)
class Payment {
  const Payment({required this.method, required this.amountCents, this.reference = ''});

  factory Payment.fromJson(Map<String, dynamic> json) => _$PaymentFromJson(json);

  final PaymentMethod method;

  /// On a recorded sale: the amount applied (cash is net of change). In a
  /// [SaleDraft]: what the customer handed over.
  final int amountCents;
  final String reference;

  Map<String, dynamic> toJson() => _$PaymentToJson(this);
}

/// On-hand quantity right after a sale.
@JsonSerializable(fieldRename: FieldRename.snake, createToJson: false)
class StockAfterSale {
  const StockAfterSale({required this.productId, required this.qty, required this.reorderLevel});

  factory StockAfterSale.fromJson(Map<String, dynamic> json) => _$StockAfterSaleFromJson(json);

  final String productId;
  final double qty;
  final double reorderLevel;
}

@JsonSerializable(fieldRename: FieldRename.snake, createToJson: false)
class Sale {
  const Sale({
    required this.id,
    required this.clientSaleId,
    required this.receiptNo,
    required this.locationId,
    required this.cashierId,
    required this.cashierName,
    required this.subtotalCents,
    required this.taxCents,
    required this.discountCents,
    required this.totalCents,
    required this.status,
    required this.needsReview,
    required this.createdAt,
    required this.itemCount,
    this.items = const [],
    this.payments = const [],
    this.changeCents,
    this.duplicate = false,
    this.stockAfter = const [],
    this.customerName = '',
    this.customerPhone = '',
    this.creditCents = 0,
    this.repaidCents = 0,
    this.balanceCents = 0,
    this.paymentStatus = PaymentStatus.paid,
    this.creditPayments = const [],
  });

  factory Sale.fromJson(Map<String, dynamic> json) => _$SaleFromJson(json);

  final String id;
  final String clientSaleId;
  final int receiptNo;
  final String locationId;
  final String cashierId;
  final String cashierName;

  /// Excluding tax, after the discount.
  final int subtotalCents;
  final int taxCents;
  final int discountCents;

  /// What the customer paid.
  final int totalCents;
  final String status;

  /// True when more was sold than was on hand.
  final bool needsReview;
  final DateTime createdAt;
  final double itemCount;
  @JsonKey(defaultValue: [])
  final List<SaleItem> items;
  @JsonKey(defaultValue: [])
  final List<Payment> payments;

  /// Only on a newly created sale: cash to hand back.
  final int? changeCents;

  /// True when this sale had already been recorded (a retried request).
  @JsonKey(defaultValue: false)
  final bool duplicate;

  /// Only on a newly created sale.
  @JsonKey(defaultValue: [])
  final List<StockAfterSale> stockAfter;

  /// The customer, when the cashier recorded one.
  @JsonKey(defaultValue: '')
  final String customerName;
  @JsonKey(defaultValue: '')
  final String customerPhone;

  /// What was owed on credit when the sale was made, what has been paid off
  /// since, and what's still owed.
  @JsonKey(defaultValue: 0)
  final int creditCents;
  @JsonKey(defaultValue: 0)
  final int repaidCents;
  @JsonKey(defaultValue: 0)
  final int balanceCents;
  @JsonKey(unknownEnumValue: PaymentStatus.paid, defaultValue: PaymentStatus.paid)
  final PaymentStatus paymentStatus;

  /// Money received since, oldest first (only on one sale).
  @JsonKey(defaultValue: [])
  final List<CreditPayment> creditPayments;

  /// True when any of the sale was on credit.
  bool get onCredit => creditCents > 0;

  int get grossCents => totalCents + discountCents;

  /// True for a sale saved on the till that the server hasn't recorded yet;
  /// it has no receipt number.
  bool get isPending => status == pendingStatus;

  static const pendingStatus = 'pending';
}

class SaleLineDraft {
  const SaleLineDraft(this.productId, this.qty, {this.unitPriceCents, this.taxRateBp, this.name});

  /// A line as rung up, with the price it was sold at. Uploads from the till
  /// keep these values even if the catalog has changed since.
  factory SaleLineDraft.snapshot(Product product, double qty) => SaleLineDraft(
    product.id,
    qty,
    unitPriceCents: product.priceCents,
    taxRateBp: product.taxRateBp,
    name: product.name,
  );

  factory SaleLineDraft.fromJson(Map<String, dynamic> json) => SaleLineDraft(
    json['product_id'] as String,
    (json['qty'] as num).toDouble(),
    unitPriceCents: (json['unit_price_cents'] as num?)?.toInt(),
    taxRateBp: (json['tax_rate_bp'] as num?)?.toInt(),
    name: json['name'] as String?,
  );

  final String productId;
  final double qty;
  final int? unitPriceCents;
  final int? taxRateBp;
  final String? name;

  Map<String, dynamic> toJson() => {
    'product_id': productId,
    'qty': qty,
    if (unitPriceCents != null) 'unit_price_cents': unitPriceCents,
    if (taxRateBp != null) 'tax_rate_bp': taxRateBp,
    if (name != null) 'name': name,
  };
}

/// A sale to record. Generate [clientSaleId] once per sale and reuse it on
/// retries so the server never records it twice.
class SaleDraft {
  const SaleDraft({
    required this.clientSaleId,
    required this.items,
    required this.payments,
    this.discountCents = 0,
    this.createdAt,
    this.cashierId,
    this.customerName = '',
    this.customerPhone = '',
  });

  factory SaleDraft.fromJson(Map<String, dynamic> json) => SaleDraft(
    clientSaleId: json['client_sale_id'] as String,
    discountCents: (json['discount_cents'] as num?)?.toInt() ?? 0,
    createdAt: json['created_at'] == null ? null : DateTime.parse(json['created_at'] as String),
    cashierId: json['cashier_id'] as String?,
    customerName: json['customer_name'] as String? ?? '',
    customerPhone: json['customer_phone'] as String? ?? '',
    items: [for (final i in json['items'] as List) SaleLineDraft.fromJson(i as Map<String, dynamic>)],
    payments: [for (final p in json['payments'] as List) Payment.fromJson(p as Map<String, dynamic>)],
  );

  final String clientSaleId;
  final List<SaleLineDraft> items;
  final List<Payment> payments;
  final int discountCents;
  final DateTime? createdAt;

  /// Who rang the sale up, for uploads made later by someone else.
  final String? cashierId;

  /// An optional customer, for customer reports and finding receipts.
  final String customerName;
  final String customerPhone;

  Map<String, dynamic> toJson() => {
    'client_sale_id': clientSaleId,
    if (cashierId != null) 'cashier_id': cashierId,
    'discount_cents': discountCents,
    if (createdAt != null) 'created_at': createdAt!.toUtc().toIso8601String(),
    if (customerName.isNotEmpty) 'customer_name': customerName,
    if (customerPhone.isNotEmpty) 'customer_phone': customerPhone,
    'items': [for (final i in items) i.toJson()],
    'payments': [for (final p in payments) p.toJson()],
  };
}

@JsonSerializable(fieldRename: FieldRename.snake, createToJson: false)
class MethodTotal {
  const MethodTotal({required this.method, required this.amountCents, required this.count});

  factory MethodTotal.fromJson(Map<String, dynamic> json) => _$MethodTotalFromJson(json);

  final PaymentMethod method;
  final int amountCents;
  final int count;
}

/// End-of-day style roll-up of completed sales.
@JsonSerializable(fieldRename: FieldRename.snake, createToJson: false)
class SalesSummary {
  const SalesSummary({
    required this.saleCount,
    required this.itemCount,
    required this.grossCents,
    required this.discountCents,
    required this.totalCents,
    required this.taxCents,
    required this.byMethod,
    this.costCents,
  });

  factory SalesSummary.fromJson(Map<String, dynamic> json) => _$SalesSummaryFromJson(json);

  final int saleCount;
  final double itemCount;

  /// Before discounts.
  final int grossCents;
  final int discountCents;

  /// Taken from customers.
  final int totalCents;
  final int taxCents;

  /// Cost of goods sold; only returned to owners, admins and managers.
  final int? costCents;
  final List<MethodTotal> byMethod;
}
