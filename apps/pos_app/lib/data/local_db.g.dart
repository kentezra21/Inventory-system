// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'local_db.dart';

// ignore_for_file: type=lint
class $LocalProductsTable extends LocalProducts
    with TableInfo<$LocalProductsTable, LocalProduct> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $LocalProductsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _jsonMeta = const VerificationMeta('json');
  @override
  late final GeneratedColumn<String> json = GeneratedColumn<String>(
    'json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameKeyMeta = const VerificationMeta(
    'nameKey',
  );
  @override
  late final GeneratedColumn<String> nameKey = GeneratedColumn<String>(
    'name_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _skuKeyMeta = const VerificationMeta('skuKey');
  @override
  late final GeneratedColumn<String> skuKey = GeneratedColumn<String>(
    'sku_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _activeMeta = const VerificationMeta('active');
  @override
  late final GeneratedColumn<bool> active = GeneratedColumn<bool>(
    'active',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("active" IN (0, 1))',
    ),
  );
  static const VerificationMeta _stockQtyMeta = const VerificationMeta(
    'stockQty',
  );
  @override
  late final GeneratedColumn<double> stockQty = GeneratedColumn<double>(
    'stock_qty',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    json,
    nameKey,
    skuKey,
    active,
    stockQty,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'local_products';
  @override
  VerificationContext validateIntegrity(
    Insertable<LocalProduct> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('json')) {
      context.handle(
        _jsonMeta,
        json.isAcceptableOrUnknown(data['json']!, _jsonMeta),
      );
    } else if (isInserting) {
      context.missing(_jsonMeta);
    }
    if (data.containsKey('name_key')) {
      context.handle(
        _nameKeyMeta,
        nameKey.isAcceptableOrUnknown(data['name_key']!, _nameKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_nameKeyMeta);
    }
    if (data.containsKey('sku_key')) {
      context.handle(
        _skuKeyMeta,
        skuKey.isAcceptableOrUnknown(data['sku_key']!, _skuKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_skuKeyMeta);
    }
    if (data.containsKey('active')) {
      context.handle(
        _activeMeta,
        active.isAcceptableOrUnknown(data['active']!, _activeMeta),
      );
    } else if (isInserting) {
      context.missing(_activeMeta);
    }
    if (data.containsKey('stock_qty')) {
      context.handle(
        _stockQtyMeta,
        stockQty.isAcceptableOrUnknown(data['stock_qty']!, _stockQtyMeta),
      );
    } else if (isInserting) {
      context.missing(_stockQtyMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  LocalProduct map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LocalProduct(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      json: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}json'],
      )!,
      nameKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name_key'],
      )!,
      skuKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}sku_key'],
      )!,
      active: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}active'],
      )!,
      stockQty: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}stock_qty'],
      )!,
    );
  }

  @override
  $LocalProductsTable createAlias(String alias) {
    return $LocalProductsTable(attachedDatabase, alias);
  }
}

class LocalProduct extends DataClass implements Insertable<LocalProduct> {
  final String id;
  final String json;
  final String nameKey;
  final String skuKey;
  final bool active;
  final double stockQty;
  const LocalProduct({
    required this.id,
    required this.json,
    required this.nameKey,
    required this.skuKey,
    required this.active,
    required this.stockQty,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['json'] = Variable<String>(json);
    map['name_key'] = Variable<String>(nameKey);
    map['sku_key'] = Variable<String>(skuKey);
    map['active'] = Variable<bool>(active);
    map['stock_qty'] = Variable<double>(stockQty);
    return map;
  }

  LocalProductsCompanion toCompanion(bool nullToAbsent) {
    return LocalProductsCompanion(
      id: Value(id),
      json: Value(json),
      nameKey: Value(nameKey),
      skuKey: Value(skuKey),
      active: Value(active),
      stockQty: Value(stockQty),
    );
  }

  factory LocalProduct.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LocalProduct(
      id: serializer.fromJson<String>(json['id']),
      json: serializer.fromJson<String>(json['json']),
      nameKey: serializer.fromJson<String>(json['nameKey']),
      skuKey: serializer.fromJson<String>(json['skuKey']),
      active: serializer.fromJson<bool>(json['active']),
      stockQty: serializer.fromJson<double>(json['stockQty']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'json': serializer.toJson<String>(json),
      'nameKey': serializer.toJson<String>(nameKey),
      'skuKey': serializer.toJson<String>(skuKey),
      'active': serializer.toJson<bool>(active),
      'stockQty': serializer.toJson<double>(stockQty),
    };
  }

  LocalProduct copyWith({
    String? id,
    String? json,
    String? nameKey,
    String? skuKey,
    bool? active,
    double? stockQty,
  }) => LocalProduct(
    id: id ?? this.id,
    json: json ?? this.json,
    nameKey: nameKey ?? this.nameKey,
    skuKey: skuKey ?? this.skuKey,
    active: active ?? this.active,
    stockQty: stockQty ?? this.stockQty,
  );
  LocalProduct copyWithCompanion(LocalProductsCompanion data) {
    return LocalProduct(
      id: data.id.present ? data.id.value : this.id,
      json: data.json.present ? data.json.value : this.json,
      nameKey: data.nameKey.present ? data.nameKey.value : this.nameKey,
      skuKey: data.skuKey.present ? data.skuKey.value : this.skuKey,
      active: data.active.present ? data.active.value : this.active,
      stockQty: data.stockQty.present ? data.stockQty.value : this.stockQty,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LocalProduct(')
          ..write('id: $id, ')
          ..write('json: $json, ')
          ..write('nameKey: $nameKey, ')
          ..write('skuKey: $skuKey, ')
          ..write('active: $active, ')
          ..write('stockQty: $stockQty')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, json, nameKey, skuKey, active, stockQty);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LocalProduct &&
          other.id == this.id &&
          other.json == this.json &&
          other.nameKey == this.nameKey &&
          other.skuKey == this.skuKey &&
          other.active == this.active &&
          other.stockQty == this.stockQty);
}

class LocalProductsCompanion extends UpdateCompanion<LocalProduct> {
  final Value<String> id;
  final Value<String> json;
  final Value<String> nameKey;
  final Value<String> skuKey;
  final Value<bool> active;
  final Value<double> stockQty;
  final Value<int> rowid;
  const LocalProductsCompanion({
    this.id = const Value.absent(),
    this.json = const Value.absent(),
    this.nameKey = const Value.absent(),
    this.skuKey = const Value.absent(),
    this.active = const Value.absent(),
    this.stockQty = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LocalProductsCompanion.insert({
    required String id,
    required String json,
    required String nameKey,
    required String skuKey,
    required bool active,
    required double stockQty,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       json = Value(json),
       nameKey = Value(nameKey),
       skuKey = Value(skuKey),
       active = Value(active),
       stockQty = Value(stockQty);
  static Insertable<LocalProduct> custom({
    Expression<String>? id,
    Expression<String>? json,
    Expression<String>? nameKey,
    Expression<String>? skuKey,
    Expression<bool>? active,
    Expression<double>? stockQty,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (json != null) 'json': json,
      if (nameKey != null) 'name_key': nameKey,
      if (skuKey != null) 'sku_key': skuKey,
      if (active != null) 'active': active,
      if (stockQty != null) 'stock_qty': stockQty,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LocalProductsCompanion copyWith({
    Value<String>? id,
    Value<String>? json,
    Value<String>? nameKey,
    Value<String>? skuKey,
    Value<bool>? active,
    Value<double>? stockQty,
    Value<int>? rowid,
  }) {
    return LocalProductsCompanion(
      id: id ?? this.id,
      json: json ?? this.json,
      nameKey: nameKey ?? this.nameKey,
      skuKey: skuKey ?? this.skuKey,
      active: active ?? this.active,
      stockQty: stockQty ?? this.stockQty,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (json.present) {
      map['json'] = Variable<String>(json.value);
    }
    if (nameKey.present) {
      map['name_key'] = Variable<String>(nameKey.value);
    }
    if (skuKey.present) {
      map['sku_key'] = Variable<String>(skuKey.value);
    }
    if (active.present) {
      map['active'] = Variable<bool>(active.value);
    }
    if (stockQty.present) {
      map['stock_qty'] = Variable<double>(stockQty.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LocalProductsCompanion(')
          ..write('id: $id, ')
          ..write('json: $json, ')
          ..write('nameKey: $nameKey, ')
          ..write('skuKey: $skuKey, ')
          ..write('active: $active, ')
          ..write('stockQty: $stockQty, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $LocalBarcodesTable extends LocalBarcodes
    with TableInfo<$LocalBarcodesTable, LocalBarcode> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $LocalBarcodesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _codeMeta = const VerificationMeta('code');
  @override
  late final GeneratedColumn<String> code = GeneratedColumn<String>(
    'code',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _productIdMeta = const VerificationMeta(
    'productId',
  );
  @override
  late final GeneratedColumn<String> productId = GeneratedColumn<String>(
    'product_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [code, productId];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'local_barcodes';
  @override
  VerificationContext validateIntegrity(
    Insertable<LocalBarcode> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('code')) {
      context.handle(
        _codeMeta,
        code.isAcceptableOrUnknown(data['code']!, _codeMeta),
      );
    } else if (isInserting) {
      context.missing(_codeMeta);
    }
    if (data.containsKey('product_id')) {
      context.handle(
        _productIdMeta,
        productId.isAcceptableOrUnknown(data['product_id']!, _productIdMeta),
      );
    } else if (isInserting) {
      context.missing(_productIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {code};
  @override
  LocalBarcode map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LocalBarcode(
      code: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}code'],
      )!,
      productId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}product_id'],
      )!,
    );
  }

  @override
  $LocalBarcodesTable createAlias(String alias) {
    return $LocalBarcodesTable(attachedDatabase, alias);
  }
}

class LocalBarcode extends DataClass implements Insertable<LocalBarcode> {
  final String code;
  final String productId;
  const LocalBarcode({required this.code, required this.productId});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['code'] = Variable<String>(code);
    map['product_id'] = Variable<String>(productId);
    return map;
  }

  LocalBarcodesCompanion toCompanion(bool nullToAbsent) {
    return LocalBarcodesCompanion(
      code: Value(code),
      productId: Value(productId),
    );
  }

  factory LocalBarcode.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LocalBarcode(
      code: serializer.fromJson<String>(json['code']),
      productId: serializer.fromJson<String>(json['productId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'code': serializer.toJson<String>(code),
      'productId': serializer.toJson<String>(productId),
    };
  }

  LocalBarcode copyWith({String? code, String? productId}) => LocalBarcode(
    code: code ?? this.code,
    productId: productId ?? this.productId,
  );
  LocalBarcode copyWithCompanion(LocalBarcodesCompanion data) {
    return LocalBarcode(
      code: data.code.present ? data.code.value : this.code,
      productId: data.productId.present ? data.productId.value : this.productId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LocalBarcode(')
          ..write('code: $code, ')
          ..write('productId: $productId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(code, productId);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LocalBarcode &&
          other.code == this.code &&
          other.productId == this.productId);
}

class LocalBarcodesCompanion extends UpdateCompanion<LocalBarcode> {
  final Value<String> code;
  final Value<String> productId;
  final Value<int> rowid;
  const LocalBarcodesCompanion({
    this.code = const Value.absent(),
    this.productId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LocalBarcodesCompanion.insert({
    required String code,
    required String productId,
    this.rowid = const Value.absent(),
  }) : code = Value(code),
       productId = Value(productId);
  static Insertable<LocalBarcode> custom({
    Expression<String>? code,
    Expression<String>? productId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (code != null) 'code': code,
      if (productId != null) 'product_id': productId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LocalBarcodesCompanion copyWith({
    Value<String>? code,
    Value<String>? productId,
    Value<int>? rowid,
  }) {
    return LocalBarcodesCompanion(
      code: code ?? this.code,
      productId: productId ?? this.productId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (code.present) {
      map['code'] = Variable<String>(code.value);
    }
    if (productId.present) {
      map['product_id'] = Variable<String>(productId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LocalBarcodesCompanion(')
          ..write('code: $code, ')
          ..write('productId: $productId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SyncStateTable extends SyncState
    with TableInfo<$SyncStateTable, SyncStateData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SyncStateTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  @override
  late final GeneratedColumn<String> key = GeneratedColumn<String>(
    'key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _valueMeta = const VerificationMeta('value');
  @override
  late final GeneratedColumn<String> value = GeneratedColumn<String>(
    'value',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [key, value];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'sync_state';
  @override
  VerificationContext validateIntegrity(
    Insertable<SyncStateData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('key')) {
      context.handle(
        _keyMeta,
        key.isAcceptableOrUnknown(data['key']!, _keyMeta),
      );
    } else if (isInserting) {
      context.missing(_keyMeta);
    }
    if (data.containsKey('value')) {
      context.handle(
        _valueMeta,
        value.isAcceptableOrUnknown(data['value']!, _valueMeta),
      );
    } else if (isInserting) {
      context.missing(_valueMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {key};
  @override
  SyncStateData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SyncStateData(
      key: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}key'],
      )!,
      value: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}value'],
      )!,
    );
  }

  @override
  $SyncStateTable createAlias(String alias) {
    return $SyncStateTable(attachedDatabase, alias);
  }
}

class SyncStateData extends DataClass implements Insertable<SyncStateData> {
  final String key;
  final String value;
  const SyncStateData({required this.key, required this.value});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['key'] = Variable<String>(key);
    map['value'] = Variable<String>(value);
    return map;
  }

  SyncStateCompanion toCompanion(bool nullToAbsent) {
    return SyncStateCompanion(key: Value(key), value: Value(value));
  }

  factory SyncStateData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SyncStateData(
      key: serializer.fromJson<String>(json['key']),
      value: serializer.fromJson<String>(json['value']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'key': serializer.toJson<String>(key),
      'value': serializer.toJson<String>(value),
    };
  }

  SyncStateData copyWith({String? key, String? value}) =>
      SyncStateData(key: key ?? this.key, value: value ?? this.value);
  SyncStateData copyWithCompanion(SyncStateCompanion data) {
    return SyncStateData(
      key: data.key.present ? data.key.value : this.key,
      value: data.value.present ? data.value.value : this.value,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SyncStateData(')
          ..write('key: $key, ')
          ..write('value: $value')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(key, value);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SyncStateData &&
          other.key == this.key &&
          other.value == this.value);
}

class SyncStateCompanion extends UpdateCompanion<SyncStateData> {
  final Value<String> key;
  final Value<String> value;
  final Value<int> rowid;
  const SyncStateCompanion({
    this.key = const Value.absent(),
    this.value = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SyncStateCompanion.insert({
    required String key,
    required String value,
    this.rowid = const Value.absent(),
  }) : key = Value(key),
       value = Value(value);
  static Insertable<SyncStateData> custom({
    Expression<String>? key,
    Expression<String>? value,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (key != null) 'key': key,
      if (value != null) 'value': value,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SyncStateCompanion copyWith({
    Value<String>? key,
    Value<String>? value,
    Value<int>? rowid,
  }) {
    return SyncStateCompanion(
      key: key ?? this.key,
      value: value ?? this.value,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (key.present) {
      map['key'] = Variable<String>(key.value);
    }
    if (value.present) {
      map['value'] = Variable<String>(value.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SyncStateCompanion(')
          ..write('key: $key, ')
          ..write('value: $value, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $OutboxSalesTable extends OutboxSales
    with TableInfo<$OutboxSalesTable, OutboxSale> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $OutboxSalesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _clientSaleIdMeta = const VerificationMeta(
    'clientSaleId',
  );
  @override
  late final GeneratedColumn<String> clientSaleId = GeneratedColumn<String>(
    'client_sale_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _cashierIdMeta = const VerificationMeta(
    'cashierId',
  );
  @override
  late final GeneratedColumn<String> cashierId = GeneratedColumn<String>(
    'cashier_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _payloadMeta = const VerificationMeta(
    'payload',
  );
  @override
  late final GeneratedColumn<String> payload = GeneratedColumn<String>(
    'payload',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _totalCentsMeta = const VerificationMeta(
    'totalCents',
  );
  @override
  late final GeneratedColumn<int> totalCents = GeneratedColumn<int>(
    'total_cents',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _attemptsMeta = const VerificationMeta(
    'attempts',
  );
  @override
  late final GeneratedColumn<int> attempts = GeneratedColumn<int>(
    'attempts',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _lastErrorMeta = const VerificationMeta(
    'lastError',
  );
  @override
  late final GeneratedColumn<String> lastError = GeneratedColumn<String>(
    'last_error',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _rejectedMeta = const VerificationMeta(
    'rejected',
  );
  @override
  late final GeneratedColumn<bool> rejected = GeneratedColumn<bool>(
    'rejected',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("rejected" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [
    clientSaleId,
    cashierId,
    payload,
    totalCents,
    createdAt,
    attempts,
    lastError,
    rejected,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'outbox_sales';
  @override
  VerificationContext validateIntegrity(
    Insertable<OutboxSale> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('client_sale_id')) {
      context.handle(
        _clientSaleIdMeta,
        clientSaleId.isAcceptableOrUnknown(
          data['client_sale_id']!,
          _clientSaleIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_clientSaleIdMeta);
    }
    if (data.containsKey('cashier_id')) {
      context.handle(
        _cashierIdMeta,
        cashierId.isAcceptableOrUnknown(data['cashier_id']!, _cashierIdMeta),
      );
    } else if (isInserting) {
      context.missing(_cashierIdMeta);
    }
    if (data.containsKey('payload')) {
      context.handle(
        _payloadMeta,
        payload.isAcceptableOrUnknown(data['payload']!, _payloadMeta),
      );
    } else if (isInserting) {
      context.missing(_payloadMeta);
    }
    if (data.containsKey('total_cents')) {
      context.handle(
        _totalCentsMeta,
        totalCents.isAcceptableOrUnknown(data['total_cents']!, _totalCentsMeta),
      );
    } else if (isInserting) {
      context.missing(_totalCentsMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('attempts')) {
      context.handle(
        _attemptsMeta,
        attempts.isAcceptableOrUnknown(data['attempts']!, _attemptsMeta),
      );
    }
    if (data.containsKey('last_error')) {
      context.handle(
        _lastErrorMeta,
        lastError.isAcceptableOrUnknown(data['last_error']!, _lastErrorMeta),
      );
    }
    if (data.containsKey('rejected')) {
      context.handle(
        _rejectedMeta,
        rejected.isAcceptableOrUnknown(data['rejected']!, _rejectedMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {clientSaleId};
  @override
  OutboxSale map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return OutboxSale(
      clientSaleId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}client_sale_id'],
      )!,
      cashierId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}cashier_id'],
      )!,
      payload: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload'],
      )!,
      totalCents: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}total_cents'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
      attempts: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}attempts'],
      )!,
      lastError: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}last_error'],
      ),
      rejected: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}rejected'],
      )!,
    );
  }

  @override
  $OutboxSalesTable createAlias(String alias) {
    return $OutboxSalesTable(attachedDatabase, alias);
  }
}

class OutboxSale extends DataClass implements Insertable<OutboxSale> {
  final String clientSaleId;
  final String cashierId;
  final String payload;
  final int totalCents;
  final DateTime createdAt;
  final int attempts;
  final String? lastError;
  final bool rejected;
  const OutboxSale({
    required this.clientSaleId,
    required this.cashierId,
    required this.payload,
    required this.totalCents,
    required this.createdAt,
    required this.attempts,
    this.lastError,
    required this.rejected,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['client_sale_id'] = Variable<String>(clientSaleId);
    map['cashier_id'] = Variable<String>(cashierId);
    map['payload'] = Variable<String>(payload);
    map['total_cents'] = Variable<int>(totalCents);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['attempts'] = Variable<int>(attempts);
    if (!nullToAbsent || lastError != null) {
      map['last_error'] = Variable<String>(lastError);
    }
    map['rejected'] = Variable<bool>(rejected);
    return map;
  }

  OutboxSalesCompanion toCompanion(bool nullToAbsent) {
    return OutboxSalesCompanion(
      clientSaleId: Value(clientSaleId),
      cashierId: Value(cashierId),
      payload: Value(payload),
      totalCents: Value(totalCents),
      createdAt: Value(createdAt),
      attempts: Value(attempts),
      lastError: lastError == null && nullToAbsent
          ? const Value.absent()
          : Value(lastError),
      rejected: Value(rejected),
    );
  }

  factory OutboxSale.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return OutboxSale(
      clientSaleId: serializer.fromJson<String>(json['clientSaleId']),
      cashierId: serializer.fromJson<String>(json['cashierId']),
      payload: serializer.fromJson<String>(json['payload']),
      totalCents: serializer.fromJson<int>(json['totalCents']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      attempts: serializer.fromJson<int>(json['attempts']),
      lastError: serializer.fromJson<String?>(json['lastError']),
      rejected: serializer.fromJson<bool>(json['rejected']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'clientSaleId': serializer.toJson<String>(clientSaleId),
      'cashierId': serializer.toJson<String>(cashierId),
      'payload': serializer.toJson<String>(payload),
      'totalCents': serializer.toJson<int>(totalCents),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'attempts': serializer.toJson<int>(attempts),
      'lastError': serializer.toJson<String?>(lastError),
      'rejected': serializer.toJson<bool>(rejected),
    };
  }

  OutboxSale copyWith({
    String? clientSaleId,
    String? cashierId,
    String? payload,
    int? totalCents,
    DateTime? createdAt,
    int? attempts,
    Value<String?> lastError = const Value.absent(),
    bool? rejected,
  }) => OutboxSale(
    clientSaleId: clientSaleId ?? this.clientSaleId,
    cashierId: cashierId ?? this.cashierId,
    payload: payload ?? this.payload,
    totalCents: totalCents ?? this.totalCents,
    createdAt: createdAt ?? this.createdAt,
    attempts: attempts ?? this.attempts,
    lastError: lastError.present ? lastError.value : this.lastError,
    rejected: rejected ?? this.rejected,
  );
  OutboxSale copyWithCompanion(OutboxSalesCompanion data) {
    return OutboxSale(
      clientSaleId: data.clientSaleId.present
          ? data.clientSaleId.value
          : this.clientSaleId,
      cashierId: data.cashierId.present ? data.cashierId.value : this.cashierId,
      payload: data.payload.present ? data.payload.value : this.payload,
      totalCents: data.totalCents.present
          ? data.totalCents.value
          : this.totalCents,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      attempts: data.attempts.present ? data.attempts.value : this.attempts,
      lastError: data.lastError.present ? data.lastError.value : this.lastError,
      rejected: data.rejected.present ? data.rejected.value : this.rejected,
    );
  }

  @override
  String toString() {
    return (StringBuffer('OutboxSale(')
          ..write('clientSaleId: $clientSaleId, ')
          ..write('cashierId: $cashierId, ')
          ..write('payload: $payload, ')
          ..write('totalCents: $totalCents, ')
          ..write('createdAt: $createdAt, ')
          ..write('attempts: $attempts, ')
          ..write('lastError: $lastError, ')
          ..write('rejected: $rejected')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    clientSaleId,
    cashierId,
    payload,
    totalCents,
    createdAt,
    attempts,
    lastError,
    rejected,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is OutboxSale &&
          other.clientSaleId == this.clientSaleId &&
          other.cashierId == this.cashierId &&
          other.payload == this.payload &&
          other.totalCents == this.totalCents &&
          other.createdAt == this.createdAt &&
          other.attempts == this.attempts &&
          other.lastError == this.lastError &&
          other.rejected == this.rejected);
}

class OutboxSalesCompanion extends UpdateCompanion<OutboxSale> {
  final Value<String> clientSaleId;
  final Value<String> cashierId;
  final Value<String> payload;
  final Value<int> totalCents;
  final Value<DateTime> createdAt;
  final Value<int> attempts;
  final Value<String?> lastError;
  final Value<bool> rejected;
  final Value<int> rowid;
  const OutboxSalesCompanion({
    this.clientSaleId = const Value.absent(),
    this.cashierId = const Value.absent(),
    this.payload = const Value.absent(),
    this.totalCents = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.attempts = const Value.absent(),
    this.lastError = const Value.absent(),
    this.rejected = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  OutboxSalesCompanion.insert({
    required String clientSaleId,
    required String cashierId,
    required String payload,
    required int totalCents,
    required DateTime createdAt,
    this.attempts = const Value.absent(),
    this.lastError = const Value.absent(),
    this.rejected = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : clientSaleId = Value(clientSaleId),
       cashierId = Value(cashierId),
       payload = Value(payload),
       totalCents = Value(totalCents),
       createdAt = Value(createdAt);
  static Insertable<OutboxSale> custom({
    Expression<String>? clientSaleId,
    Expression<String>? cashierId,
    Expression<String>? payload,
    Expression<int>? totalCents,
    Expression<DateTime>? createdAt,
    Expression<int>? attempts,
    Expression<String>? lastError,
    Expression<bool>? rejected,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (clientSaleId != null) 'client_sale_id': clientSaleId,
      if (cashierId != null) 'cashier_id': cashierId,
      if (payload != null) 'payload': payload,
      if (totalCents != null) 'total_cents': totalCents,
      if (createdAt != null) 'created_at': createdAt,
      if (attempts != null) 'attempts': attempts,
      if (lastError != null) 'last_error': lastError,
      if (rejected != null) 'rejected': rejected,
      if (rowid != null) 'rowid': rowid,
    });
  }

  OutboxSalesCompanion copyWith({
    Value<String>? clientSaleId,
    Value<String>? cashierId,
    Value<String>? payload,
    Value<int>? totalCents,
    Value<DateTime>? createdAt,
    Value<int>? attempts,
    Value<String?>? lastError,
    Value<bool>? rejected,
    Value<int>? rowid,
  }) {
    return OutboxSalesCompanion(
      clientSaleId: clientSaleId ?? this.clientSaleId,
      cashierId: cashierId ?? this.cashierId,
      payload: payload ?? this.payload,
      totalCents: totalCents ?? this.totalCents,
      createdAt: createdAt ?? this.createdAt,
      attempts: attempts ?? this.attempts,
      lastError: lastError ?? this.lastError,
      rejected: rejected ?? this.rejected,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (clientSaleId.present) {
      map['client_sale_id'] = Variable<String>(clientSaleId.value);
    }
    if (cashierId.present) {
      map['cashier_id'] = Variable<String>(cashierId.value);
    }
    if (payload.present) {
      map['payload'] = Variable<String>(payload.value);
    }
    if (totalCents.present) {
      map['total_cents'] = Variable<int>(totalCents.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (attempts.present) {
      map['attempts'] = Variable<int>(attempts.value);
    }
    if (lastError.present) {
      map['last_error'] = Variable<String>(lastError.value);
    }
    if (rejected.present) {
      map['rejected'] = Variable<bool>(rejected.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('OutboxSalesCompanion(')
          ..write('clientSaleId: $clientSaleId, ')
          ..write('cashierId: $cashierId, ')
          ..write('payload: $payload, ')
          ..write('totalCents: $totalCents, ')
          ..write('createdAt: $createdAt, ')
          ..write('attempts: $attempts, ')
          ..write('lastError: $lastError, ')
          ..write('rejected: $rejected, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$LocalDb extends GeneratedDatabase {
  _$LocalDb(QueryExecutor e) : super(e);
  $LocalDbManager get managers => $LocalDbManager(this);
  late final $LocalProductsTable localProducts = $LocalProductsTable(this);
  late final $LocalBarcodesTable localBarcodes = $LocalBarcodesTable(this);
  late final $SyncStateTable syncState = $SyncStateTable(this);
  late final $OutboxSalesTable outboxSales = $OutboxSalesTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    localProducts,
    localBarcodes,
    syncState,
    outboxSales,
  ];
}

typedef $$LocalProductsTableCreateCompanionBuilder =
    LocalProductsCompanion Function({
      required String id,
      required String json,
      required String nameKey,
      required String skuKey,
      required bool active,
      required double stockQty,
      Value<int> rowid,
    });
typedef $$LocalProductsTableUpdateCompanionBuilder =
    LocalProductsCompanion Function({
      Value<String> id,
      Value<String> json,
      Value<String> nameKey,
      Value<String> skuKey,
      Value<bool> active,
      Value<double> stockQty,
      Value<int> rowid,
    });

class $$LocalProductsTableFilterComposer
    extends Composer<_$LocalDb, $LocalProductsTable> {
  $$LocalProductsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get nameKey => $composableBuilder(
    column: $table.nameKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get skuKey => $composableBuilder(
    column: $table.skuKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get active => $composableBuilder(
    column: $table.active,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get stockQty => $composableBuilder(
    column: $table.stockQty,
    builder: (column) => ColumnFilters(column),
  );
}

class $$LocalProductsTableOrderingComposer
    extends Composer<_$LocalDb, $LocalProductsTable> {
  $$LocalProductsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get nameKey => $composableBuilder(
    column: $table.nameKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get skuKey => $composableBuilder(
    column: $table.skuKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get active => $composableBuilder(
    column: $table.active,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get stockQty => $composableBuilder(
    column: $table.stockQty,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$LocalProductsTableAnnotationComposer
    extends Composer<_$LocalDb, $LocalProductsTable> {
  $$LocalProductsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => column);

  GeneratedColumn<String> get nameKey =>
      $composableBuilder(column: $table.nameKey, builder: (column) => column);

  GeneratedColumn<String> get skuKey =>
      $composableBuilder(column: $table.skuKey, builder: (column) => column);

  GeneratedColumn<bool> get active =>
      $composableBuilder(column: $table.active, builder: (column) => column);

  GeneratedColumn<double> get stockQty =>
      $composableBuilder(column: $table.stockQty, builder: (column) => column);
}

class $$LocalProductsTableTableManager
    extends
        RootTableManager<
          _$LocalDb,
          $LocalProductsTable,
          LocalProduct,
          $$LocalProductsTableFilterComposer,
          $$LocalProductsTableOrderingComposer,
          $$LocalProductsTableAnnotationComposer,
          $$LocalProductsTableCreateCompanionBuilder,
          $$LocalProductsTableUpdateCompanionBuilder,
          (
            LocalProduct,
            BaseReferences<_$LocalDb, $LocalProductsTable, LocalProduct>,
          ),
          LocalProduct,
          PrefetchHooks Function()
        > {
  $$LocalProductsTableTableManager(_$LocalDb db, $LocalProductsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$LocalProductsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$LocalProductsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$LocalProductsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> json = const Value.absent(),
                Value<String> nameKey = const Value.absent(),
                Value<String> skuKey = const Value.absent(),
                Value<bool> active = const Value.absent(),
                Value<double> stockQty = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LocalProductsCompanion(
                id: id,
                json: json,
                nameKey: nameKey,
                skuKey: skuKey,
                active: active,
                stockQty: stockQty,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String json,
                required String nameKey,
                required String skuKey,
                required bool active,
                required double stockQty,
                Value<int> rowid = const Value.absent(),
              }) => LocalProductsCompanion.insert(
                id: id,
                json: json,
                nameKey: nameKey,
                skuKey: skuKey,
                active: active,
                stockQty: stockQty,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$LocalProductsTable, LocalProduct>(table),
                  BaseReferences<_$LocalDb, $LocalProductsTable, LocalProduct>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$LocalProductsTableProcessedTableManager =
    ProcessedTableManager<
      _$LocalDb,
      $LocalProductsTable,
      LocalProduct,
      $$LocalProductsTableFilterComposer,
      $$LocalProductsTableOrderingComposer,
      $$LocalProductsTableAnnotationComposer,
      $$LocalProductsTableCreateCompanionBuilder,
      $$LocalProductsTableUpdateCompanionBuilder,
      (
        LocalProduct,
        BaseReferences<_$LocalDb, $LocalProductsTable, LocalProduct>,
      ),
      LocalProduct,
      PrefetchHooks Function()
    >;
typedef $$LocalBarcodesTableCreateCompanionBuilder =
    LocalBarcodesCompanion Function({
      required String code,
      required String productId,
      Value<int> rowid,
    });
typedef $$LocalBarcodesTableUpdateCompanionBuilder =
    LocalBarcodesCompanion Function({
      Value<String> code,
      Value<String> productId,
      Value<int> rowid,
    });

class $$LocalBarcodesTableFilterComposer
    extends Composer<_$LocalDb, $LocalBarcodesTable> {
  $$LocalBarcodesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get code => $composableBuilder(
    column: $table.code,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get productId => $composableBuilder(
    column: $table.productId,
    builder: (column) => ColumnFilters(column),
  );
}

class $$LocalBarcodesTableOrderingComposer
    extends Composer<_$LocalDb, $LocalBarcodesTable> {
  $$LocalBarcodesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get code => $composableBuilder(
    column: $table.code,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get productId => $composableBuilder(
    column: $table.productId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$LocalBarcodesTableAnnotationComposer
    extends Composer<_$LocalDb, $LocalBarcodesTable> {
  $$LocalBarcodesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get code =>
      $composableBuilder(column: $table.code, builder: (column) => column);

  GeneratedColumn<String> get productId =>
      $composableBuilder(column: $table.productId, builder: (column) => column);
}

class $$LocalBarcodesTableTableManager
    extends
        RootTableManager<
          _$LocalDb,
          $LocalBarcodesTable,
          LocalBarcode,
          $$LocalBarcodesTableFilterComposer,
          $$LocalBarcodesTableOrderingComposer,
          $$LocalBarcodesTableAnnotationComposer,
          $$LocalBarcodesTableCreateCompanionBuilder,
          $$LocalBarcodesTableUpdateCompanionBuilder,
          (
            LocalBarcode,
            BaseReferences<_$LocalDb, $LocalBarcodesTable, LocalBarcode>,
          ),
          LocalBarcode,
          PrefetchHooks Function()
        > {
  $$LocalBarcodesTableTableManager(_$LocalDb db, $LocalBarcodesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$LocalBarcodesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$LocalBarcodesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$LocalBarcodesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> code = const Value.absent(),
                Value<String> productId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LocalBarcodesCompanion(
                code: code,
                productId: productId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String code,
                required String productId,
                Value<int> rowid = const Value.absent(),
              }) => LocalBarcodesCompanion.insert(
                code: code,
                productId: productId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$LocalBarcodesTable, LocalBarcode>(table),
                  BaseReferences<_$LocalDb, $LocalBarcodesTable, LocalBarcode>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$LocalBarcodesTableProcessedTableManager =
    ProcessedTableManager<
      _$LocalDb,
      $LocalBarcodesTable,
      LocalBarcode,
      $$LocalBarcodesTableFilterComposer,
      $$LocalBarcodesTableOrderingComposer,
      $$LocalBarcodesTableAnnotationComposer,
      $$LocalBarcodesTableCreateCompanionBuilder,
      $$LocalBarcodesTableUpdateCompanionBuilder,
      (
        LocalBarcode,
        BaseReferences<_$LocalDb, $LocalBarcodesTable, LocalBarcode>,
      ),
      LocalBarcode,
      PrefetchHooks Function()
    >;
typedef $$SyncStateTableCreateCompanionBuilder =
    SyncStateCompanion Function({
      required String key,
      required String value,
      Value<int> rowid,
    });
typedef $$SyncStateTableUpdateCompanionBuilder =
    SyncStateCompanion Function({
      Value<String> key,
      Value<String> value,
      Value<int> rowid,
    });

class $$SyncStateTableFilterComposer
    extends Composer<_$LocalDb, $SyncStateTable> {
  $$SyncStateTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SyncStateTableOrderingComposer
    extends Composer<_$LocalDb, $SyncStateTable> {
  $$SyncStateTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SyncStateTableAnnotationComposer
    extends Composer<_$LocalDb, $SyncStateTable> {
  $$SyncStateTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => column);

  GeneratedColumn<String> get value =>
      $composableBuilder(column: $table.value, builder: (column) => column);
}

class $$SyncStateTableTableManager
    extends
        RootTableManager<
          _$LocalDb,
          $SyncStateTable,
          SyncStateData,
          $$SyncStateTableFilterComposer,
          $$SyncStateTableOrderingComposer,
          $$SyncStateTableAnnotationComposer,
          $$SyncStateTableCreateCompanionBuilder,
          $$SyncStateTableUpdateCompanionBuilder,
          (
            SyncStateData,
            BaseReferences<_$LocalDb, $SyncStateTable, SyncStateData>,
          ),
          SyncStateData,
          PrefetchHooks Function()
        > {
  $$SyncStateTableTableManager(_$LocalDb db, $SyncStateTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SyncStateTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SyncStateTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SyncStateTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> key = const Value.absent(),
                Value<String> value = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SyncStateCompanion(key: key, value: value, rowid: rowid),
          createCompanionCallback:
              ({
                required String key,
                required String value,
                Value<int> rowid = const Value.absent(),
              }) => SyncStateCompanion.insert(
                key: key,
                value: value,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$SyncStateTable, SyncStateData>(table),
                  BaseReferences<_$LocalDb, $SyncStateTable, SyncStateData>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SyncStateTableProcessedTableManager =
    ProcessedTableManager<
      _$LocalDb,
      $SyncStateTable,
      SyncStateData,
      $$SyncStateTableFilterComposer,
      $$SyncStateTableOrderingComposer,
      $$SyncStateTableAnnotationComposer,
      $$SyncStateTableCreateCompanionBuilder,
      $$SyncStateTableUpdateCompanionBuilder,
      (
        SyncStateData,
        BaseReferences<_$LocalDb, $SyncStateTable, SyncStateData>,
      ),
      SyncStateData,
      PrefetchHooks Function()
    >;
typedef $$OutboxSalesTableCreateCompanionBuilder =
    OutboxSalesCompanion Function({
      required String clientSaleId,
      required String cashierId,
      required String payload,
      required int totalCents,
      required DateTime createdAt,
      Value<int> attempts,
      Value<String?> lastError,
      Value<bool> rejected,
      Value<int> rowid,
    });
typedef $$OutboxSalesTableUpdateCompanionBuilder =
    OutboxSalesCompanion Function({
      Value<String> clientSaleId,
      Value<String> cashierId,
      Value<String> payload,
      Value<int> totalCents,
      Value<DateTime> createdAt,
      Value<int> attempts,
      Value<String?> lastError,
      Value<bool> rejected,
      Value<int> rowid,
    });

class $$OutboxSalesTableFilterComposer
    extends Composer<_$LocalDb, $OutboxSalesTable> {
  $$OutboxSalesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get clientSaleId => $composableBuilder(
    column: $table.clientSaleId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get cashierId => $composableBuilder(
    column: $table.cashierId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get totalCents => $composableBuilder(
    column: $table.totalCents,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get attempts => $composableBuilder(
    column: $table.attempts,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get lastError => $composableBuilder(
    column: $table.lastError,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get rejected => $composableBuilder(
    column: $table.rejected,
    builder: (column) => ColumnFilters(column),
  );
}

class $$OutboxSalesTableOrderingComposer
    extends Composer<_$LocalDb, $OutboxSalesTable> {
  $$OutboxSalesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get clientSaleId => $composableBuilder(
    column: $table.clientSaleId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get cashierId => $composableBuilder(
    column: $table.cashierId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get totalCents => $composableBuilder(
    column: $table.totalCents,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get attempts => $composableBuilder(
    column: $table.attempts,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get lastError => $composableBuilder(
    column: $table.lastError,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get rejected => $composableBuilder(
    column: $table.rejected,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$OutboxSalesTableAnnotationComposer
    extends Composer<_$LocalDb, $OutboxSalesTable> {
  $$OutboxSalesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get clientSaleId => $composableBuilder(
    column: $table.clientSaleId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get cashierId =>
      $composableBuilder(column: $table.cashierId, builder: (column) => column);

  GeneratedColumn<String> get payload =>
      $composableBuilder(column: $table.payload, builder: (column) => column);

  GeneratedColumn<int> get totalCents => $composableBuilder(
    column: $table.totalCents,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<int> get attempts =>
      $composableBuilder(column: $table.attempts, builder: (column) => column);

  GeneratedColumn<String> get lastError =>
      $composableBuilder(column: $table.lastError, builder: (column) => column);

  GeneratedColumn<bool> get rejected =>
      $composableBuilder(column: $table.rejected, builder: (column) => column);
}

class $$OutboxSalesTableTableManager
    extends
        RootTableManager<
          _$LocalDb,
          $OutboxSalesTable,
          OutboxSale,
          $$OutboxSalesTableFilterComposer,
          $$OutboxSalesTableOrderingComposer,
          $$OutboxSalesTableAnnotationComposer,
          $$OutboxSalesTableCreateCompanionBuilder,
          $$OutboxSalesTableUpdateCompanionBuilder,
          (
            OutboxSale,
            BaseReferences<_$LocalDb, $OutboxSalesTable, OutboxSale>,
          ),
          OutboxSale,
          PrefetchHooks Function()
        > {
  $$OutboxSalesTableTableManager(_$LocalDb db, $OutboxSalesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$OutboxSalesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$OutboxSalesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$OutboxSalesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> clientSaleId = const Value.absent(),
                Value<String> cashierId = const Value.absent(),
                Value<String> payload = const Value.absent(),
                Value<int> totalCents = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> attempts = const Value.absent(),
                Value<String?> lastError = const Value.absent(),
                Value<bool> rejected = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => OutboxSalesCompanion(
                clientSaleId: clientSaleId,
                cashierId: cashierId,
                payload: payload,
                totalCents: totalCents,
                createdAt: createdAt,
                attempts: attempts,
                lastError: lastError,
                rejected: rejected,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String clientSaleId,
                required String cashierId,
                required String payload,
                required int totalCents,
                required DateTime createdAt,
                Value<int> attempts = const Value.absent(),
                Value<String?> lastError = const Value.absent(),
                Value<bool> rejected = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => OutboxSalesCompanion.insert(
                clientSaleId: clientSaleId,
                cashierId: cashierId,
                payload: payload,
                totalCents: totalCents,
                createdAt: createdAt,
                attempts: attempts,
                lastError: lastError,
                rejected: rejected,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$OutboxSalesTable, OutboxSale>(table),
                  BaseReferences<_$LocalDb, $OutboxSalesTable, OutboxSale>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$OutboxSalesTableProcessedTableManager =
    ProcessedTableManager<
      _$LocalDb,
      $OutboxSalesTable,
      OutboxSale,
      $$OutboxSalesTableFilterComposer,
      $$OutboxSalesTableOrderingComposer,
      $$OutboxSalesTableAnnotationComposer,
      $$OutboxSalesTableCreateCompanionBuilder,
      $$OutboxSalesTableUpdateCompanionBuilder,
      (OutboxSale, BaseReferences<_$LocalDb, $OutboxSalesTable, OutboxSale>),
      OutboxSale,
      PrefetchHooks Function()
    >;

class $LocalDbManager {
  final _$LocalDb _db;
  $LocalDbManager(this._db);
  $$LocalProductsTableTableManager get localProducts =>
      $$LocalProductsTableTableManager(_db, _db.localProducts);
  $$LocalBarcodesTableTableManager get localBarcodes =>
      $$LocalBarcodesTableTableManager(_db, _db.localBarcodes);
  $$SyncStateTableTableManager get syncState =>
      $$SyncStateTableTableManager(_db, _db.syncState);
  $$OutboxSalesTableTableManager get outboxSales =>
      $$OutboxSalesTableTableManager(_db, _db.outboxSales);
}
