import 'package:json_annotation/json_annotation.dart';

part 'user.g.dart';

enum Role {
  owner,
  admin,
  manager,
  @JsonValue('stock_clerk')
  stockClerk,
  cashier;

  /// Roles that may see sales reports and the live dashboard.
  bool get canViewDashboard => this == owner || this == manager || this == admin;

  /// Roles that may create and edit products and stock.
  bool get canManageCatalog => this != cashier;
}

@JsonSerializable(fieldRename: FieldRename.snake)
class User {
  const User({
    required this.id,
    required this.email,
    required this.name,
    required this.role,
    required this.active,
    required this.createdAt,
  });

  factory User.fromJson(Map<String, dynamic> json) => _$UserFromJson(json);

  final String id;
  final String email;
  final String name;
  final Role role;
  final bool active;
  final DateTime createdAt;

  Map<String, dynamic> toJson() => _$UserToJson(this);
}
