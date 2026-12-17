import 'package:century_ai/core/network/api_client.dart';
import 'package:century_ai/data/services/token_service.dart';
import 'package:century_ai/features/camera_pages/data/services/image_edit_service.dart';
import 'package:century_ai/core/auth/current_user.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'image_edit_state.dart';
import 'package:century_ai/core/constants/image_strings.dart'; // For ProductImageModel
import 'dart:io';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import 'package:century_ai/db/repositories/edit_history_repository.dart';
import 'package:century_ai/db/models/edit_history_data.dart';
import 'package:century_ai/db/repositories/selected_images_repository.dart';

class ImageEditCubit extends Cubit<ImageEditState> {
  ImageEditCubit({
    ImageEditService? imageEditService,
    TokenService? tokenService,
    Future<File> Function(String url)? downloadFile,
  }) : _imageEditService = imageEditService ?? ImageEditService(),
       _tokenService = tokenService ?? TokenService(ApiClient.shared.dio),
       _downloadFile = downloadFile,
       super(const ImageEditState());

  final ImageEditService _imageEditService;
  final TokenService _tokenService;
  final Future<File> Function(String url)? _downloadFile;

  void initOriginalImage(
    String imagePath, {
    String? furnitureId,
    String? ownerId,
    String? sessionId,
    String? originalImageUrl,
    String? imageUrl,
  }) {
    // Emit a completely fresh state so nothing from the previous session
    // (selected laminate, generated images, success/error messages) leaks in.
    emit(
      ImageEditState(
        originalImage: imagePath,
        furnitureId: furnitureId,
        ownerId: ownerId,
        sessionId: sessionId,
        originalImageUrl: originalImageUrl,
        imageUrl: imageUrl,
        imageHistory: [imagePath],
        tokenBalance: state.tokenBalance,
      ),
    );
  }

  void selectPattern(Map<String, dynamic> pattern) {
    emit(state.copyWith(selectedPattern: pattern, hasPatternChanged: true));
    _checkAndGenerate();
  }

  void selectArea(Map<String, dynamic> area) {
    emit(state.copyWith(selectedArea: area, hasAreaChanged: true));
    _checkAndGenerate();
  }

  void clearSelection() {
    emit(
      ImageEditState(
        originalImage: state.originalImage,
        currentGeneratedImage: state.currentGeneratedImage,
        generatedHistory: state.generatedHistory,
        furnitureId: state.furnitureId,
        ownerId: state.ownerId,
        sessionId: state.sessionId,
        selectedPattern: null,
        selectedArea: null,
        isGenerating: false,
        hasPatternChanged: false,
        hasAreaChanged: false,
        imageHistory: state.imageHistory,
        tokenBalance: state.tokenBalance,
      ),
    );
  }

  void _checkAndGenerate() {
    final bool isFirstTime = state.generatedHistory.isEmpty;
    final bool bothSelected =
        state.selectedPattern != null && state.selectedArea != null;
    final bool bothChanged = state.hasPatternChanged && state.hasAreaChanged;

    if (bothSelected && !state.isGenerating) {
      if (isFirstTime || bothChanged) {
        generateAIImage();
      }
    }
  }

  /// The current image to use as the base for the next API call.
  /// If we have an edited image, use that; otherwise use the original.
  String? get _currentBaseImage =>
      state.currentGeneratedImage ?? state.originalImage;

  static DateTime _nextUtcMonthStart() {
    final now = DateTime.now().toUtc();
    return DateTime.utc(now.year, now.month + 1, 1);
  }

  void setTokenBalance(TokenBalance balance) {
    emit(state.copyWith(tokenBalance: balance));
  }

  /// Deducts 1 monthly token when the user taps the Apply button.
  ///
  /// Returns the updated [TokenBalance] on success, or `null` when blocked by
  /// the monthly cap (emitting [ImageEditState.limitReachedResetsOn]) or a
  /// network/verification error.
  Future<TokenBalance?> consumeApplyCredit() async {
    emit(state.copyWith(clearError: true, clearLimitReached: true));
    try {
      final updated = await _tokenService.useTokens(
        amount: 1,
        reason: 'apply_save',
      );
      emit(state.copyWith(tokenBalance: updated));
      return updated;
    } on MonthlyTokenLimitException {
      var latest = state.tokenBalance;
      try {
        latest = await _tokenService.getMyTokens();
      } catch (_) {}
      emit(
        state.copyWith(
          tokenBalance: latest,
          limitReachedResetsOn: latest?.resetsOn ?? _nextUtcMonthStart(),
        ),
      );
      return null;
    } catch (_) {
      emit(
        state.copyWith(
          errorMessage: 'Could not verify your monthly credits. Please try again.',
        ),
      );
      return null;
    }
  }

  Future<void> generateAIImage() async {
    if (_currentBaseImage == null ||
        state.selectedPattern == null ||
        state.selectedArea == null)
      return;

    emit(
      state.copyWith(
        isGenerating: true,
        isApplyLoading: true,
        clearError: true,
        clearSuccess: true,
        clearLimitReached: true,
      ),
    );

    TokenBalance? balance = state.tokenBalance;
    if (balance == null) {
      try {
        balance = await _tokenService.getMyTokens();
        emit(state.copyWith(tokenBalance: balance));
      } catch (_) {
        emit(
          state.copyWith(
            isGenerating: false,
            isApplyLoading: false,
            errorMessage: 'Could not verify your monthly credits. Please try again.',
          ),
        );
        return;
      }
    }
    if (balance.isExhausted) {
      emit(
        state.copyWith(
          isGenerating: false,
          isApplyLoading: false,
          tokenBalance: balance,
          limitReachedResetsOn: balance.resetsOn,
        ),
      );
      return;
    }

    try {
      File roomFile;
      final String baseImageToUse = _currentBaseImage!;
      if (baseImageToUse.startsWith('http')) {
        if (_downloadFile case final downloader?) {
          roomFile = await downloader(baseImageToUse);
        } else {
          final dio = Dio();
          final tempDir = await getTemporaryDirectory();
          final tempPath = p.join(
            tempDir.path,
            "temp_edit_${DateTime.now().millisecondsSinceEpoch}.png",
          );
          await dio.download(baseImageToUse, tempPath);
          roomFile = File(tempPath);
        }
      } else {
        roomFile = File(baseImageToUse);
      }

      final textureUrl = state.selectedPattern!["coverImage"]?.toString() ?? "";
      final coordinate = state.selectedArea!;

      final File patternFile;
      if (_downloadFile case final downloader?) {
        patternFile = await downloader(textureUrl);
      } else {
        final tempDir = await Directory.systemTemp.createTemp();
        patternFile = File('${tempDir.path}/pattern_image.png');
        await Dio().download(textureUrl, patternFile.path);
      }

      // Call V4 API — returns the final edited image directly
      final resultFile = await _imageEditService.tryOnFurnitureV4(
        roomImage: roomFile,
        patternImage: patternFile,
        x1: (coordinate['left'] as num?)?.toInt() ?? (coordinate['x'] as num?)?.toInt() ?? 0,
        y1: (coordinate['top'] as num?)?.toInt() ?? (coordinate['y'] as num?)?.toInt() ?? 0,
        x2: (coordinate['right'] as num?)?.toInt() ?? (coordinate['x'] as num?)?.toInt() ?? 0,
        y2: (coordinate['bottom'] as num?)?.toInt() ?? (coordinate['y'] as num?)?.toInt() ?? 0,
        objW: (coordinate['obj_w'] as num?)?.toDouble(),
        objH: (coordinate['obj_h'] as num?)?.toDouble(),
      );

      final newImagePath = resultFile.path;

      final updatedGenHistory = List<Map<String, dynamic>>.from(state.generatedHistory)..add({
        'original': state.originalImage!,
        'generated': newImagePath,
        'laminate': state.selectedPattern,
        'coordinate': coordinate,
      });

      emit(
        ImageEditState(
          originalImage: state.originalImage,
          currentGeneratedImage: newImagePath,
          editedImageFile: newImagePath,
          generatedHistory: updatedGenHistory,
          redoHistory: const [],
          furnitureId: state.furnitureId,
          ownerId: state.ownerId,
          sessionId: state.sessionId,
          selectedPattern: null,
          selectedArea: null,
          isGenerating: false,
          hasPatternChanged: false,
          hasAreaChanged: false,
          tokenBalance: state.tokenBalance,
        ),
      );
    } catch (e) {
      emit(
        state.copyWith(
          isGenerating: false,
          isApplyLoading: false,
          errorMessage: "Failed to generate the design. Please try again.",
        ),
      );
    }
  }

  Future<void> compareImageSelected(ProductImageModel image) async {
    emit(
      state.copyWith(
        isCompareLoading: true,
        clearError: true,
        clearSuccess: true,
      ),
    );

    try {
      await _imageEditService.postCompareImageDetails(
        imageCategory: image.category ?? "Interiors",
        subCategory: image.subcategory ?? "",
        nestedSubCategory: image.nestedSubcategory ?? "",
        interiorFurniture: image.name,
        isTrending: image.isTrending,
        isLiked: false,
      );


      emit(
        state.copyWith(
          isCompareLoading: false,
          successMessage: "Compare image selected details sent.",
        ),
      );
    } catch (e) {
      emit(
        state.copyWith(
          isCompareLoading: false,
          errorMessage: "Failed to send comparison details.",
        ),
      );
    }
  }

  /// Undo: pop the last image from history and restore the previous one.
  void undoLastEdit() {
    if (state.generatedHistory.isEmpty) {
      return;
    }

    final updatedGenHistory = List<Map<String, dynamic>>.from(state.generatedHistory);
    final poppedItem = updatedGenHistory.removeLast();

    final updatedRedoHistory = List<Map<String, dynamic>>.from(state.redoHistory);
    updatedRedoHistory.add(poppedItem);

    final previousImage = updatedGenHistory.isEmpty 
        ? null 
        : updatedGenHistory.last['generated'] as String?;

    emit(
      ImageEditState(
        originalImage: state.originalImage,
        currentGeneratedImage: previousImage,
        editedImageFile: previousImage,
        generatedHistory: updatedGenHistory,
        redoHistory: updatedRedoHistory,
        furnitureId: state.furnitureId,
        ownerId: state.ownerId,
        sessionId: state.sessionId,
        selectedPattern: null,
        selectedArea: null,
        isGenerating: false,
        hasPatternChanged: false,
        hasAreaChanged: false,
        tokenBalance: state.tokenBalance,
      ),
    );
  }

  /// Redo: pop the last image from redoHistory and restore it.
  void redoLastEdit() {
    if (state.redoHistory.isEmpty) {
      return;
    }

    final updatedRedoHistory = List<Map<String, dynamic>>.from(state.redoHistory);
    final poppedItem = updatedRedoHistory.removeLast();

    final updatedGenHistory = List<Map<String, dynamic>>.from(state.generatedHistory);
    updatedGenHistory.add(poppedItem);

    final currentImage = poppedItem['generated'] as String?;

    emit(
      ImageEditState(
        originalImage: state.originalImage,
        currentGeneratedImage: currentImage,
        editedImageFile: currentImage,
        generatedHistory: updatedGenHistory,
        redoHistory: updatedRedoHistory,
        furnitureId: state.furnitureId,
        ownerId: state.ownerId,
        sessionId: state.sessionId,
        selectedPattern: null,
        selectedArea: null,
        isGenerating: false,
        hasPatternChanged: false,
        hasAreaChanged: false,
        tokenBalance: state.tokenBalance,
      ),
    );
  }

  // Deprecated in favor of selectPattern + selectArea automatic flow
  Future<void> applyTextureSelected({
    required File roomImage,
    required String textureUrl,
    required Map<String, dynamic> coordinate,
    required bool isShortTap,
    required bool isLongTap,
  }) async {
    // Forward to new logic for compatibility if needed,
    // but better to use selectPattern/selectArea
    emit(
      state.copyWith(
        selectedPattern: {"coverImage": textureUrl},
        selectedArea: coordinate,
      ),
    );
    await generateAIImage();
  }

  /// Save a specific generated edit to SQLite
  Future<int> saveToDatabase({
    required String imgPath,
    required String localFurnitureId,
    Map<String, dynamic>? laminate,
    String? customSessionId,
    String? parentEditId,
    double? systemArea,
    double? userArea,
  }) async {
    final furnitureId = state.furnitureId ?? localFurnitureId;
    final List<Map<String, dynamic>> sessionLaminates = [];
    for (var hist in state.generatedHistory) {
      if (hist['laminate'] != null) {
        final lam = hist['laminate'] as Map<String, dynamic>;
        if (!sessionLaminates.any((element) => element['id'] == lam['id'])) {
          sessionLaminates.add(lam);
        }
      }
      if (hist['generated'] == imgPath) {
        break;
      }
    }
    if (sessionLaminates.isEmpty && laminate != null) {
      sessionLaminates.add(laminate);
    }

    final owner = state.ownerId ?? CurrentUser.ownerId;
    if (owner != CurrentUser.ownerId) {
      throw StateError('The signed-in account changed.');
    }
    final editId = customSessionId ?? const Uuid().v4();
    final editData = EditHistoryData(
      id: editId,
      furnitureId: furnitureId,
      sessionId: customSessionId ?? state.sessionId ?? "default_session",
      originalImagePath: state.originalImage!,
      editedImagePath: await _persistEditedImage(imgPath, editId),
      editedAt: DateTime.now(),
      ownerId: owner,
      usedLaminates: sessionLaminates.isNotEmpty
          ? jsonEncode(sessionLaminates)
          : null,
      laminateName: laminate?['name']?.toString(),
      laminateSku: laminate?['sku']?.toString(),
      parentEditId: parentEditId,
      systemArea: systemArea,
      userArea: userArea,
    );

    try {
      return await EditHistoryRepository.saveEdit(editData);
    } catch (_) {
      if (editData.editedImagePath != imgPath) {
        await File(editData.editedImagePath).delete();
      }
      rethrow;
    }
  }

  /// Save local images in documents before committing their history row.
  Future<String> _persistEditedImage(String imgPath, String editId) async {
    if (imgPath.startsWith('http')) return imgPath;
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'edits'));
    await dir.create(recursive: true);
    final ext = p.extension(imgPath).isEmpty ? '.png' : p.extension(imgPath);
    final target = p.join(dir.path, '$editId$ext');
    return (await File(imgPath).copy(target)).path;
  }

  Future<void> submitFeedback(String feedbackType) async {
    final owner = state.ownerId ?? CurrentUser.ownerId;
    if (owner != CurrentUser.ownerId) return;
    final currentHistory = state.generatedHistory;
    if (currentHistory.isEmpty) return;

    final lastEdit = currentHistory.last;
    final Map<String, dynamic>? coordinate = lastEdit['coordinate'] as Map<String, dynamic>? ?? state.selectedArea;
    if (coordinate == null) return;

    final String furnitureId = state.furnitureId ?? "3fa85f64-5717-4562-b3fc-2c963f66afa6";
    
    String originalImageUrl = state.originalImageUrl ?? "";
    String imageUrl = state.imageUrl ?? "";

    if (!imageUrl.startsWith('http') || !originalImageUrl.startsWith('http')) {
      try {
        final record = await SelectedImagesRepository.getImage(furnitureId, ownerId: owner);
        if (record != null) {
          if (imageUrl.isEmpty || !imageUrl.startsWith('http')) {
            imageUrl = record.imagePath;
          }
          if (originalImageUrl.isEmpty || !originalImageUrl.startsWith('http')) {
            originalImageUrl = record.originalImageUrl ?? "";
          }
        }
      } catch (_) {
        // The server image URLs below are used when the local lookup fails.
      }
    }
    
    if (!imageUrl.startsWith('http')) {
      imageUrl = "https://firebasestorage.googleapis.com/v0/b/century-ustad.firebasestorage.app/o/furniture%2Fprocessed%2F$furnitureId.jpg?alt=media";
    }
    if (!originalImageUrl.startsWith('http')) {
      originalImageUrl = "https://firebasestorage.googleapis.com/v0/b/century-ustad.firebasestorage.app/o/furniture%2Foriginal%2F$furnitureId.jpg?alt=media";
    }

    final int x1 = (coordinate['left'] as num?)?.toInt() ?? (coordinate['x'] as num?)?.toInt() ?? 100;
    final int y1 = (coordinate['top'] as num?)?.toInt() ?? (coordinate['y'] as num?)?.toInt() ?? 200;
    final int x2 = (coordinate['right'] as num?)?.toInt() ?? (coordinate['x'] as num?)?.toInt() ?? 400;
    final int y2 = (coordinate['bottom'] as num?)?.toInt() ?? (coordinate['y'] as num?)?.toInt() ?? 600;
    final double objW = (coordinate['obj_w'] as num?)?.toDouble() ?? 84.0;
    final double objH = (coordinate['obj_h'] as num?)?.toDouble() ?? 96.0;

    final String editedLocalPath = lastEdit['generated'] as String? ?? state.currentGeneratedImage ?? "";
    if (editedLocalPath.isEmpty) return;

    if (CurrentUser.ownerId != owner) return;
    try {
      final res = await _imageEditService.submitTryOnFeedback(
        imageUrl: imageUrl,
        originalImageUrl: originalImageUrl,
        originalImageId: furnitureId,
        x1: x1,
        y1: y1,
        x2: x2,
        y2: y2,
        objW: objW,
        objH: objH,
        feedback: feedbackType,
      );

      if (CurrentUser.ownerId != owner) return;
      final String? uploadUrl = res['uploadUrl'];
      if (uploadUrl != null && uploadUrl.isNotEmpty) {
        await _imageEditService.uploadEditedImage(
          uploadUrl: uploadUrl,
          imageFile: File(editedLocalPath),
        );
      }

      if (CurrentUser.ownerId != owner) return;
      final String? patternUploadUrl = res['patternUploadUrl'];
      if (patternUploadUrl != null && patternUploadUrl.isNotEmpty) {
        final Map<String, dynamic>? laminate = lastEdit['laminate'] as Map<String, dynamic>? ?? state.selectedPattern;
        final String patternCoverUrl = laminate?['coverImage']?.toString() ?? laminate?['image']?.toString() ?? "";
        
        File? patternFileToUpload;
        if (patternCoverUrl.startsWith('http')) {
          final dio = Dio();
          final tempDir = await getTemporaryDirectory();
          final tempPath = p.join(
            tempDir.path,
            "temp_pattern_${DateTime.now().millisecondsSinceEpoch}.png",
          );
          await dio.download(patternCoverUrl, tempPath);
          patternFileToUpload = File(tempPath);
        } else if (patternCoverUrl.isNotEmpty) {
          patternFileToUpload = File(patternCoverUrl);
        }

        if (patternFileToUpload != null &&
            await patternFileToUpload.exists() &&
            CurrentUser.ownerId == owner) {
          await _imageEditService.uploadEditedImage(
            uploadUrl: patternUploadUrl,
            imageFile: patternFileToUpload,
          );
        }
      }
    } catch (_) {
      debugPrint('Could not submit design feedback');
    }
  }
}
