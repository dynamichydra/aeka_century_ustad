import 'package:dio/dio.dart';

class DesignNavigatorClient {
  static const String baseUrl = "https://designnavigator.centuryply.com/api/";

  static const String token = "JYKcj98luq3W0FFtKBFpU1QHGkI8J6CEQkah2Y-BAEA";

  late Dio dio;

  DesignNavigatorClient() {
    dio = Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: null,
        receiveTimeout: null,
        headers: {
          "Authorization": "Bearer $token",
          "Content-Type": "application/json",
        },
      ),
    );
  }

  Future<dynamic> post(String endpoint, Map<String, dynamic> data) async {
    final response = await dio.post(endpoint, data: data);
    return response.data;
  }
}
