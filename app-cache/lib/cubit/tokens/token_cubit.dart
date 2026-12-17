import 'package:century_ai/cubit/tokens/token_state.dart';
import 'package:century_ai/data/services/token_service.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class TokenCubit extends Cubit<TokenState> {
  TokenCubit(this._tokenService) : super(const TokenState());

  final TokenService _tokenService;

  Future<TokenBalance?> loadBalance() async {
    emit(state.copyWith(isLoading: true, clearError: true));
    try {
      final balance = await _tokenService.getMyTokens();
      emit(state.copyWith(balance: balance, isLoading: false, clearError: true));
      return balance;
    } catch (_) {
      emit(
        state.copyWith(
          isLoading: false,
          errorMessage: 'Could not load token balance.',
        ),
      );
      return null;
    }
  }

  void setBalance(TokenBalance balance) {
    emit(state.copyWith(balance: balance, isLoading: false, clearError: true));
  }

  Future<TokenBalance> consumeTokens({
    int amount = 1,
    String reason = 'tryon_generate',
  }) async {
    try {
      final updated = await _tokenService.useTokens(
        amount: amount,
        reason: reason,
      );
      emit(state.copyWith(balance: updated, clearError: true));
      return updated;
    } on MonthlyTokenLimitException {
      // Refresh server balance best-effort so remaining/resetsOn stay current.
      try {
        final latest = await _tokenService.getMyTokens();
        emit(state.copyWith(balance: latest, clearError: true));
      } catch (_) {}
      rethrow;
    }
  }

  void clear() => emit(const TokenState());
}
