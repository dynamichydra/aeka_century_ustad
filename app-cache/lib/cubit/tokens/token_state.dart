import 'package:century_ai/data/services/token_service.dart';
import 'package:equatable/equatable.dart';

class TokenState extends Equatable {
  final TokenBalance? balance;
  final bool isLoading;
  final String? errorMessage;

  const TokenState({
    this.balance,
    this.isLoading = false,
    this.errorMessage,
  });

  TokenState copyWith({
    TokenBalance? balance,
    bool? isLoading,
    String? errorMessage,
    bool clearBalance = false,
    bool clearError = false,
  }) {
    return TokenState(
      balance: clearBalance ? null : (balance ?? this.balance),
      isLoading: isLoading ?? this.isLoading,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }

  @override
  List<Object?> get props => [balance, isLoading, errorMessage];
}
