import 'package:century_ai/core/auth/current_user.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:century_ai/cubit/upload/upload_state.dart';
import 'package:century_ai/data/repositories/upload_repository.dart';
import 'package:century_ai/db/models/selected_image_data.dart';
import 'package:century_ai/db/repositories/selected_images_repository.dart';

class UploadCubit extends Cubit<UploadState> {
  final UploadRepository _uploadRepository;
  Object? _currentSessionToken;
  String? _uploadOwner;

  UploadCubit(this._uploadRepository) : super(const UploadState());

  Future<void> startUpload(File croppedFile) async {
    final sessionToken = Object();
    final owner = CurrentUser.ownerId;
    _currentSessionToken = sessionToken;
    _uploadOwner = owner;

    bool isCurrentUpload() =>
        !isClosed &&
        identical(_currentSessionToken, sessionToken) &&
        CurrentUser.ownerId == owner;

    emit(UploadState(uploadInProgress: true, croppedFile: croppedFile));

    try {
      // Step 1: POST /upload/init
      final initData = await _uploadRepository.initUpload();
      if (!isCurrentUpload()) return;

      final uploadId = initData['uploadId'] as String;
      final uploadUrl = initData['uploadUrl'] as String;
      final storagePath = initData['storagePath'] as String;

      emit(state.copyWith(uploadId: uploadId, storagePath: storagePath));

      // Step 2: Upload binary image to uploadUrl
      await _uploadRepository.uploadBinary(uploadUrl, croppedFile);
      if (!isCurrentUpload()) return;

      // Step 3: Call POST /upload/{uploadId}/complete
      final completeData = await _uploadRepository.completeUpload(
        uploadId,
        storagePath,
      );
      if (!isCurrentUpload()) return;

      final imageId =
          (completeData['imageId'] ??
                  completeData['itemId'] ??
                  completeData['furnitureId'] ??
                  completeData['id'])
              ?.toString();
      final applicationType = completeData['applicationType']?.toString();

      emit(
        state.copyWith(
          uploadInProgress: false,
          uploadCompleted: true,
          imageId: imageId,
          applicationType: applicationType,
        ),
      );

      // If user has already clicked "Use Photo" (confirm), save to SQLite
      if (state.isConfirmed && imageId != null) {
        await _saveToSQLite(imageId, croppedFile, applicationType, owner);
      }
    } catch (e) {
      if (isCurrentUpload()) {
        emit(
          state.copyWith(
            uploadInProgress: false,
            errorMessage: 'Could not upload the photo. Please try again.',
          ),
        );
      }
    }
  }

  Future<void> confirm() async {
    final owner = _uploadOwner;
    if (owner == null || CurrentUser.ownerId != owner) return;
    emit(state.copyWith(isConfirmed: true));
    // If upload is already completed, save to SQLite now
    if (state.uploadCompleted &&
        state.imageId != null &&
        state.croppedFile != null) {
      await _saveToSQLite(
        state.imageId!,
        state.croppedFile!,
        state.applicationType,
        owner,
      );
    }
  }

  Future<void> _saveToSQLite(
    String imageId,
    File file,
    String? applicationType,
    String owner,
  ) async {
    try {
      final imageBytes = await compute((File f) => f.readAsBytesSync(), file);
      await SelectedImagesRepository.saveImage(
        SelectedImageData(
          id: imageId,
          imageData: imageBytes,
          imagePath: file.path,
          category: 'Uploaded Image',
          subcategory: 'User Upload',
          selectedAt: DateTime.now(),
          applicationType: applicationType,
        ),
        ownerId: owner,
      );
    } catch (_) {
      debugPrint('Could not cache the uploaded photo');
    }
  }

  void reset() {
    _currentSessionToken = null;
    _uploadOwner = null;
    emit(const UploadState());
  }
}
