import 'package:dio/dio.dart';

class MonthlyTokenLimitException implements Exception {
  const MonthlyTokenLimitException([
    this.message = 'Monthly token limit reached',
  ]);

  final String message;

  @override
  String toString() => message;
}

class TokenBalance {
  const TokenBalance({
    required this.uid,
    required this.totalTokens,
    required this.usedTokens,
    required this.remainingTokens,
    required this.periodMonth,
    required this.resetsOn,
  });

  final String uid;
  final int totalTokens;
  final int usedTokens;
  final int remainingTokens;
  final String periodMonth;
  final DateTime resetsOn;

  bool hasAtLeast(int amount) => remainingTokens >= amount;
  bool get isExhausted => remainingTokens <= 0;

  factory TokenBalance.fromJson(Map<String, dynamic> json) {
    return TokenBalance(
      uid: json['uid'] as String,
      totalTokens: (json['totalTokens'] as num).toInt(),
      usedTokens: (json['usedTokens'] as num).toInt(),
      remainingTokens: (json['remainingTokens'] as num).toInt(),
      periodMonth: json['periodMonth'] as String,
      resetsOn: DateTime.parse(json['resetsOn'] as String),
    );
  }

  TokenBalance copyWith({
    String? uid,
    int? totalTokens,
    int? usedTokens,
    int? remainingTokens,
    String? periodMonth,
    DateTime? resetsOn,
  }) {
    return TokenBalance(
      uid: uid ?? this.uid,
      totalTokens: totalTokens ?? this.totalTokens,
      usedTokens: usedTokens ?? this.usedTokens,
      remainingTokens: remainingTokens ?? this.remainingTokens,
      periodMonth: periodMonth ?? this.periodMonth,
      resetsOn: resetsOn ?? this.resetsOn,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TokenBalance &&
          runtimeType == other.runtimeType &&
          uid == other.uid &&
          totalTokens == other.totalTokens &&
          usedTokens == other.usedTokens &&
          remainingTokens == other.remainingTokens &&
          periodMonth == other.periodMonth &&
          resetsOn == other.resetsOn;

  @override
  int get hashCode => Object.hash(
    uid,
    totalTokens,
    usedTokens,
    remainingTokens,
    periodMonth,
    resetsOn,
  );
}

class TokenPage {
  const TokenPage({
    required this.items,
    required this.total,
    required this.limit,
    required this.offset,
  });

  final List<TokenBalance> items;
  final int total;
  final int limit;
  final int offset;

  factory TokenPage.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'] as List? ?? const [];
    return TokenPage(
      items: rawItems
          .whereType<Map>()
          .map((e) => TokenBalance.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      total: (json['total'] as num?)?.toInt() ?? 0,
      limit: (json['limit'] as num?)?.toInt() ?? 50,
      offset: (json['offset'] as num?)?.toInt() ?? 0,
    );
  }
}

class TokenService {
  TokenService(this._dio);

  final Dio _dio;

  /// Fetch (or lazily create / rollover) the current user's monthly token balance.
  Future<TokenBalance> getMyTokens() async {
    final res = await _dio.get<Map<String, dynamic>>('/tokens/me');
    return TokenBalance.fromJson(res.data!);
  }

  /// Deduct [amount] tokens. Throws [MonthlyTokenLimitException] on HTTP 403.
  Future<TokenBalance> useTokens({
    int amount = 1,
    String? reason,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/tokens/use',
        data: {
          'amount': amount,
          if (reason != null && reason.isNotEmpty) 'reason': reason,
        },
      );
      return TokenBalance.fromJson(res.data!);
    } on DioException catch (e) {
      if (e.response?.statusCode == 403) {
        final detail = e.response?.data is Map
            ? e.response?.data['detail']?.toString()
            : null;
        throw MonthlyTokenLimitException(
          detail ?? 'Monthly token limit reached',
        );
      }
      rethrow;
    }
  }

  /// Query paginated token records (`POST /tokens/data`).
  Future<TokenPage> queryTokens({
    List<String>? uids,
    String? periodMonth,
    int limit = 50,
    int offset = 0,
  }) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/tokens/data',
      data: {
        'uids': uids,
        if (periodMonth != null) 'periodMonth': periodMonth,
        'limit': limit,
        'offset': offset,
      },
    );
    return TokenPage.fromJson(res.data!);
  }

  /// Fetch balance for a specific [uid] (`GET /tokens/{uid}`).
  Future<TokenBalance> getTokensByUid(String uid) async {
    final res = await _dio.get<Map<String, dynamic>>('/tokens/$uid');
    return TokenBalance.fromJson(res.data!);
  }
}
