// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sale.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

CreditPayment _$CreditPaymentFromJson(Map<String, dynamic> json) =>
    CreditPayment(
      id: json['id'] as String,
      method: $enumDecode(_$PaymentMethodEnumMap, json['method']),
      amountCents: (json['amount_cents'] as num).toInt(),
      createdAt: DateTime.parse(json['created_at'] as String),
      reference: json['reference'] as String? ?? '',
      receivedBy: json['received_by'] as String? ?? '',
    );

const _$PaymentMethodEnumMap = {
  PaymentMethod.cash: 'cash',
  PaymentMethod.card: 'card',
  PaymentMethod.mobile: 'mobile',
  PaymentMethod.other: 'other',
  PaymentMethod.credit: 'credit',
};

SaleItem _$SaleItemFromJson(Map<String, dynamic> json) => SaleItem(
  productId: json['product_id'] as String,
  name: json['name'] as String,
  qty: (json['qty'] as num).toDouble(),
  unitPriceCents: (json['unit_price_cents'] as num).toInt(),
  taxRateBp: (json['tax_rate_bp'] as num).toInt(),
  lineTotalCents: (json['line_total_cents'] as num).toInt(),
  unit: json['unit'] as String? ?? 'pcs',
);

Map<String, dynamic> _$SaleItemToJson(SaleItem instance) => <String, dynamic>{
  'product_id': instance.productId,
  'name': instance.name,
  'qty': instance.qty,
  'unit': instance.unit,
  'unit_price_cents': instance.unitPriceCents,
  'tax_rate_bp': instance.taxRateBp,
  'line_total_cents': instance.lineTotalCents,
};

Payment _$PaymentFromJson(Map<String, dynamic> json) => Payment(
  method: $enumDecode(_$PaymentMethodEnumMap, json['method']),
  amountCents: (json['amount_cents'] as num).toInt(),
  reference: json['reference'] as String? ?? '',
);

Map<String, dynamic> _$PaymentToJson(Payment instance) => <String, dynamic>{
  'method': _$PaymentMethodEnumMap[instance.method]!,
  'amount_cents': instance.amountCents,
  'reference': instance.reference,
};

StockAfterSale _$StockAfterSaleFromJson(Map<String, dynamic> json) =>
    StockAfterSale(
      productId: json['product_id'] as String,
      qty: (json['qty'] as num).toDouble(),
      reorderLevel: (json['reorder_level'] as num).toDouble(),
    );

Sale _$SaleFromJson(Map<String, dynamic> json) => Sale(
  id: json['id'] as String,
  clientSaleId: json['client_sale_id'] as String,
  receiptNo: (json['receipt_no'] as num).toInt(),
  locationId: json['location_id'] as String,
  cashierId: json['cashier_id'] as String,
  cashierName: json['cashier_name'] as String,
  subtotalCents: (json['subtotal_cents'] as num).toInt(),
  taxCents: (json['tax_cents'] as num).toInt(),
  discountCents: (json['discount_cents'] as num).toInt(),
  totalCents: (json['total_cents'] as num).toInt(),
  status: json['status'] as String,
  needsReview: json['needs_review'] as bool,
  createdAt: DateTime.parse(json['created_at'] as String),
  itemCount: (json['item_count'] as num).toDouble(),
  items:
      (json['items'] as List<dynamic>?)
          ?.map((e) => SaleItem.fromJson(e as Map<String, dynamic>))
          .toList() ??
      [],
  payments:
      (json['payments'] as List<dynamic>?)
          ?.map((e) => Payment.fromJson(e as Map<String, dynamic>))
          .toList() ??
      [],
  changeCents: (json['change_cents'] as num?)?.toInt(),
  duplicate: json['duplicate'] as bool? ?? false,
  stockAfter:
      (json['stock_after'] as List<dynamic>?)
          ?.map((e) => StockAfterSale.fromJson(e as Map<String, dynamic>))
          .toList() ??
      [],
  customerName: json['customer_name'] as String? ?? '',
  customerPhone: json['customer_phone'] as String? ?? '',
  creditCents: (json['credit_cents'] as num?)?.toInt() ?? 0,
  repaidCents: (json['repaid_cents'] as num?)?.toInt() ?? 0,
  balanceCents: (json['balance_cents'] as num?)?.toInt() ?? 0,
  paymentStatus:
      $enumDecodeNullable(
        _$PaymentStatusEnumMap,
        json['payment_status'],
        unknownValue: PaymentStatus.paid,
      ) ??
      PaymentStatus.paid,
  creditPayments:
      (json['credit_payments'] as List<dynamic>?)
          ?.map((e) => CreditPayment.fromJson(e as Map<String, dynamic>))
          .toList() ??
      [],
);

const _$PaymentStatusEnumMap = {
  PaymentStatus.paid: 'paid',
  PaymentStatus.partial: 'partial',
  PaymentStatus.unpaid: 'unpaid',
};

MethodTotal _$MethodTotalFromJson(Map<String, dynamic> json) => MethodTotal(
  method: $enumDecode(_$PaymentMethodEnumMap, json['method']),
  amountCents: (json['amount_cents'] as num).toInt(),
  count: (json['count'] as num).toInt(),
);

SalesSummary _$SalesSummaryFromJson(Map<String, dynamic> json) => SalesSummary(
  saleCount: (json['sale_count'] as num).toInt(),
  itemCount: (json['item_count'] as num).toDouble(),
  grossCents: (json['gross_cents'] as num).toInt(),
  discountCents: (json['discount_cents'] as num).toInt(),
  totalCents: (json['total_cents'] as num).toInt(),
  taxCents: (json['tax_cents'] as num).toInt(),
  byMethod: (json['by_method'] as List<dynamic>)
      .map((e) => MethodTotal.fromJson(e as Map<String, dynamic>))
      .toList(),
  costCents: (json['cost_cents'] as num?)?.toInt(),
);
