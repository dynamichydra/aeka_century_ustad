import 'package:century_ai/data/models/auth_session.dart';
import 'package:century_ai/data/repositories/auth_repository.dart';
import 'package:equatable/equatable.dart';

enum AuthStatus { initial, loading, otpSent, authenticated, blocked, error }

class AuthState extends Equatable {
  final AuthStatus status;
  final String phone;
  final AuthSession? session;
  final AuthBlockReason? blockReason;
  final String? errorMessage;

  const AuthState({
    this.status = AuthStatus.initial,
    this.phone = '',
    this.session,
    this.blockReason,
    this.errorMessage,
  });

  AuthState copyWith({
    AuthStatus? status,
    String? phone,
    AuthSession? session,
    AuthBlockReason? blockReason,
    String? errorMessage,
  }) {
    return AuthState(
      status: status ?? this.status,
      phone: phone ?? this.phone,
      session: session ?? this.session,
      blockReason: blockReason,
      errorMessage: errorMessage,
    );
  }

  @override
  List<Object?> get props => [status, phone, session, blockReason, errorMessage];
}
