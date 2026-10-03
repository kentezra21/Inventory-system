import 'package:json_annotation/json_annotation.dart';

import 'user.dart';

part 'auth_session.g.dart';

/// The token pair and user returned by `/auth/login` and `/auth/refresh`.
@JsonSerializable(fieldRename: FieldRename.snake, explicitToJson: true)
class AuthSession {
  const AuthSession({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    required this.user,
  });

  factory AuthSession.fromJson(Map<String, dynamic> json) => _$AuthSessionFromJson(json);

  final String accessToken;
  final String refreshToken;
  final DateTime expiresAt;
  final User user;

  Map<String, dynamic> toJson() => _$AuthSessionToJson(this);
}
