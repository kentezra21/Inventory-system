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
    this.inventoryAccess = false,
  });

  factory User.fromJson(Map<String, dynamic> json) => _$UserFromJson(json);

  final String id;
  final String email;
  final String name;
  final Role role;
  final bool active;
  final DateTime createdAt;

  /// An employee (cashier) a manager has allowed to use the Inventory app for
  /// stock taking. Managers and stock clerks don't need it.
  @JsonKey(defaultValue: false)
  final bool inventoryAccess;

  /// An employee: sells at the till, and nothing else unless allowed.
  bool get isEmployee => role == Role.cashier;

  /// Whether this person can open the Inventory app at all.
  bool get canUseInventory => !isEmployee || inventoryAccess;

  /// Whether this person may enter stock (still only while capture is on).
  bool get canEnterStock => role.canManageCatalog || inventoryAccess;

  User copyWith({bool? inventoryAccess, bool? active}) => User(
    id: id,
    email: email,
    name: name,
    role: role,
    active: active ?? this.active,
    createdAt: createdAt,
    inventoryAccess: inventoryAccess ?? this.inventoryAccess,
  );

  Map<String, dynamic> toJson() => _$UserToJson(this);
}
