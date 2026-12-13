// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'user.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

User _$UserFromJson(Map<String, dynamic> json) => User(
  id: json['id'] as String,
  email: json['email'] as String,
  name: json['name'] as String,
  role: $enumDecode(_$RoleEnumMap, json['role']),
  active: json['active'] as bool,
  createdAt: DateTime.parse(json['created_at'] as String),
  inventoryAccess: json['inventory_access'] as bool? ?? false,
  canScan: json['can_scan'] as bool? ?? false,
);

Map<String, dynamic> _$UserToJson(User instance) => <String, dynamic>{
  'id': instance.id,
  'email': instance.email,
  'name': instance.name,
  'role': _$RoleEnumMap[instance.role]!,
  'active': instance.active,
  'created_at': instance.createdAt.toIso8601String(),
  'inventory_access': instance.inventoryAccess,
  'can_scan': instance.canScan,
};

const _$RoleEnumMap = {
  Role.owner: 'owner',
  Role.admin: 'admin',
  Role.manager: 'manager',
  Role.stockClerk: 'stock_clerk',
  Role.cashier: 'cashier',
};
