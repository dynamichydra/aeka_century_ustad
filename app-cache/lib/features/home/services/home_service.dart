import 'package:flutter/material.dart';

class HomeService {
  Future<void> filterProducts({
    required String query,
    required bool isExterior,
    required bool isTrending,
    required bool isLiked,
    required String category,
  }) async {
    print("--- HomeService: Sending Request ---");
    final params = {
      'query': query,
      'mode': isExterior ? 'Exterior' : 'Interior',
      'trending': isTrending,
      'liked': isLiked,
      'category': category,
    };

    print("Request Parameters: $params");
    debugPrint("-----------------------------------");
  }
}
