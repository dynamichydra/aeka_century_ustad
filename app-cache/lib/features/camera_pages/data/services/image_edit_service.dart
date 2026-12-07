import 'package:century_ai/data/services/api_service.dart';
import 'dart:io';

class ImageEditService {
  final ApiService _apiService = ApiService();

  /// Post Compare Image Details
  Future<dynamic> postCompareImageDetails({
    required String imageCategory,
    required String subCategory,
    required String nestedSubCategory,
    required String interiorFurniture,
    required bool isTrending,
    required bool isLiked,
  }) async {}

  Future<File> tryOnFurnitureV4({
    required File roomImage,
    required File patternImage,
    required int x1,
    required int y1,
    required int x2,
    required int y2,
    double? objW,
    double? objH,
  }) async {
    final bytes = await _apiService.tryOnFurnitureV4(
      roomImage: roomImage,
      patternImage: patternImage,
      left: x1,
      top: y1,
      right: x2,
      bottom: y2,
      objW: objW,
      objH: objH,
    );

    // Save bytes to a temporary file
    final tempDir = await Directory.systemTemp.createTemp();
    final file = File('${tempDir.path}/tryon_v4_result_${DateTime.now().millisecondsSinceEpoch}.png');
    await file.writeAsBytes(bytes);
    return file;
  }

  Future<Map<String, dynamic>> submitTryOnFeedback({
    required String imageUrl,
    required String originalImageUrl,
    required String originalImageId,
    required int x1,
    required int y1,
    required int x2,
    required int y2,
    required double objW,
    required double objH,
    required String feedback,
  }) async {
    return await _apiService.submitTryOnFeedback(
      imageUrl: imageUrl,
      originalImageUrl: originalImageUrl,
      originalImageId: originalImageId,
      x1: x1,
      y1: y1,
      x2: x2,
      y2: y2,
      objW: objW,
      objH: objH,
      feedback: feedback,
    );
  }

  Future<void> uploadEditedImage({
    required String uploadUrl,
    required File imageFile,
  }) async {
    await _apiService.uploadEditedImage(
      uploadUrl: uploadUrl,
      imageFile: imageFile,
    );
  }
}
