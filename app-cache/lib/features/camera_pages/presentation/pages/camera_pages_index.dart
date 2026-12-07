import 'dart:io';
import 'dart:async';
import 'package:image/image.dart' as img;
import 'package:camera/camera.dart';
import 'package:native_device_orientation/native_device_orientation.dart';
import 'package:century_ai/features/home/presentation/widgets/home_drawer.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:century_ai/router/app_routes.dart';
import 'package:century_ai/core/constants/colors.dart';
import 'package:century_ai/cubit/upload/upload_cubit.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart' show Permission, PermissionActions, PermissionStatusGetters, openAppSettings;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/services.dart';
import 'package:get_storage/get_storage.dart';
import 'package:century_ai/features/camera_pages/presentation/widgets/camera_tips_bottom_sheet.dart';

class CameraPagesIndex extends StatefulWidget {
  final bool fromColorPicker;
  final File? originalImage;
  const CameraPagesIndex({
    super.key,
    this.fromColorPicker = false,
    this.originalImage,
  });

  @override
  State<CameraPagesIndex> createState() => _CameraPagesIndexState();
}

class _CameraPagesIndexState extends State<CameraPagesIndex>
    with WidgetsBindingObserver {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  CameraController? _controller;
  bool _isReady = false;
  bool _initializingCamera = false;
  bool _cameraPaused = false;
  bool _cameraPermissionDenied = false;
  bool _returningFromSettings = false;
  bool _pickingPhoto = false;
  bool _takingPhoto = false;
  String? _cameraError;
  Future<void>? _cameraRelease;

  final double _bottomBarHeight = 140;

  bool _isImageTaken = false;
  File? _capturedFile;
  bool _isUploading = false; // NEW: track upload-in-progress state
  FlashMode _flashMode = FlashMode.off;
  FlashMode _selectedFlashMode = FlashMode.off;

  double _minZoomLevel = 1.0;
  double _maxZoomLevel = 1.0;
  double _currentZoomLevel = 1.0;
  double _baseZoomLevel = 1.0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    _initCamera();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = GetStorage();
      final bool dontShow = box.read<bool>('dont_show_camera_tips') ?? false;
      if (!dontShow) {
        CameraTipsBottomSheet.show(context);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _cameraPaused = true;
      if (_isReady) {
        setState(() => _isReady = false);
        _cameraRelease = _releaseCamera();
      }
    } else if (state == AppLifecycleState.resumed) {
      _cameraPaused = false;
      if (_returningFromSettings) {
        _returningFromSettings = false;
        unawaited(_recoverAfterSettings());
      } else if (_cameraError == null) {
        unawaited(_initCamera());
      }
    }
  }

  Future<void> _openCameraSettings() async {
    _returningFromSettings = true;
    try {
      if (await openAppSettings()) return;
    } on PlatformException {
      // Keep retry and gallery available if Settings cannot be opened.
    }
    _returningFromSettings = false;
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open app settings')),
      );
    }
  }

  Future<void> _recoverAfterSettings() async {
    try {
      final permission = await Permission.camera.status;
      if (!mounted || !permission.isGranted) return;
      await _initCamera();
    } on PlatformException {
      // The existing recovery screen still offers Retry and gallery.
    }
  }

  Future<void> _releaseCamera() async {
    final controller = _controller;
    _controller = null;
    try {
      await controller?.dispose();
    } catch (error) {
      debugPrint('Could not release the camera: $error');
    }
  }

  Future<void> _initCamera() async {
    if (_initializingCamera || _isReady || _cameraPaused) return;
    _initializingCamera = true;
    setState(() {
      _cameraError = null;
      _cameraPermissionDenied = false;
    });

    try {
      await _cameraRelease;
      _cameraRelease = null;
      if (!mounted || _cameraPaused) return;

      final cameras = await availableCameras();
      if (!mounted || _cameraPaused) return;
      if (cameras.isEmpty) {
        setState(() => _cameraError = 'No camera is available on this device.');
        return;
      }

      final controller = CameraController(
        cameras.first,
        ResolutionPreset.high,
        enableAudio: false,
      );
      _controller = controller;
      await controller.initialize();
      if (!mounted || _cameraPaused) return;

      try {
        await controller.unlockCaptureOrientation();
        _minZoomLevel = await controller.getMinZoomLevel();
        _maxZoomLevel = await controller.getMaxZoomLevel();
        _currentZoomLevel = _minZoomLevel;
        await controller.setFlashMode(
          _flashMode == FlashMode.always ? FlashMode.torch : _flashMode,
        );
        _selectedFlashMode = _flashMode;
      } on CameraException catch (error) {
        debugPrint('Could not configure camera options: ${error.code}');
      }

      if (mounted && !_cameraPaused) setState(() => _isReady = true);
    } catch (error) {
      if (!mounted) return;
      final code = error is CameraException ? error.code : null;
      final denied = code == 'CameraAccessDenied' ||
          code == 'CameraAccessDeniedWithoutPrompt';
      setState(() {
        _cameraPermissionDenied = denied;
        _cameraError = denied
            ? 'Allow camera access to take a photo.'
            : code == 'CameraAccessRestricted'
                ? 'Camera access is restricted on this device.'
                : 'The camera could not start.';
      });
    } finally {
      if (!_isReady) await _releaseCamera();
      _initializingCamera = false;
      // Resume may have arrived while the old initialization was releasing.
      if (mounted && !_cameraPaused && !_isReady && _cameraError == null) {
        unawaited(_initCamera());
      }
    }
  }

  Future<void> _toggleFlash() async {
    if (_controller == null || !_controller!.value.isInitialized) return;

    FlashMode nextMode;
    switch (_flashMode) {
      case FlashMode.off:
        nextMode = FlashMode.auto;
        break;
      case FlashMode.auto:
        nextMode = FlashMode.always;
        break;
      case FlashMode.always:
      case FlashMode.torch:
        nextMode = FlashMode.off;
        break;
    }

    try {
      // If we are setting to always, use torch so the flash light stays on continuously
      await _controller!.setFlashMode(
        nextMode == FlashMode.always ? FlashMode.torch : nextMode,
      );
      if (mounted) {
        setState(() {
          _flashMode = nextMode;
          _selectedFlashMode = nextMode;
        });
      }
    } catch (e) {
      debugPrint('Error toggling flash mode: $e');
    }
  }

  IconData _getFlashIcon() {
    switch (_flashMode) {
      case FlashMode.off:
        return Icons.flash_off_rounded;
      case FlashMode.auto:
        return Icons.flash_auto_rounded;
      case FlashMode.always:
        return Icons.flash_on_rounded;
      case FlashMode.torch:
        return Icons.highlight_rounded;
    }
  }

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
    ]);
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_releaseCamera());
    super.dispose();
  }

  Future<File> _fixOrientation(
    File file, {
    required Orientation screenOrientation,
    required NativeDeviceOrientation deviceOrientation,
  }) async {
    try {
      final bytes = await file.readAsBytes();

      final fixedBytes = await compute(_normalizeImageOrientation, {
        'bytes': bytes,
        'screenOrientation': screenOrientation.name,
        'deviceOrientation': deviceOrientation.toString(),
      });

      await file.writeAsBytes(fixedBytes, flush: true);

      // Important: remove Flutter's cached version of the old pixels.
      await FileImage(file).evict();

      return file;
    } catch (e) {
      debugPrint('❌ Orientation fix failed: $e');
      return file;
    }
  }

  static Uint8List _normalizeImageOrientation(
    Map<String, dynamic> params,
  ) {
    final Uint8List bytes = params['bytes'];
    final String screenOrientation = params['screenOrientation'];
    final String deviceOrientation = params['deviceOrientation'];

    final decoded = img.decodeImage(bytes);
    if (decoded == null) return bytes;

    // STEP 1:
    // Apply the camera's EXIF orientation exactly once.
    img.Image result = img.bakeOrientation(decoded);

    final bool wantsLandscape =
        screenOrientation == Orientation.landscape.name ||
        deviceOrientation.contains('landscapeLeft') ||
        deviceOrientation.contains('landscapeRight');

    final bool currentlyLandscape =
        result.width > result.height;

    debugPrint(
      '📸 Screen: $screenOrientation | '
      'Device: $deviceOrientation | '
      'After EXIF: ${result.width}x${result.height}',
    );

    // STEP 2:
    // Only rotate if the final pixel dimensions don't match the screen.
    if (wantsLandscape != currentlyLandscape) {
      int angle = 90;

      if (deviceOrientation.contains('landscapeLeft')) {
        angle = 270;
      } else if (deviceOrientation.contains('landscapeRight')) {
        angle = 90;
      }

      result = img.copyRotate(result, angle: angle);
    }

    // Handle upside-down portrait.
    if (!wantsLandscape &&
        deviceOrientation.contains('portraitDown')) {
      result = img.copyRotate(result, angle: 180);
    }

    // Prevent another reader from rotating it again.
    result.exif.imageIfd.orientation = 1;

    debugPrint(
      '✅ Final image: ${result.width}x${result.height}',
    );

    return Uint8List.fromList(
      img.encodeJpg(result, quality: 95),
    );
  }


  /// Step 1: just capture + crop, then show for confirmation.
  /// Keep the capture local until the user confirms it.
  Future<void> _capture() async {
    if (_takingPhoto || _pickingPhoto) return;
    _takingPhoto = true;
    try {
      await _takePhoto();
    } finally {
      _takingPhoto = false;
    }
  }

  Future<void> _takePhoto() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;

    final screenOrientation = MediaQuery.orientationOf(context);
    final NativeDeviceOrientation deviceOrientation;
    final XFile file;
    try {
      deviceOrientation =
          await NativeDeviceOrientationCommunicator().orientation(useSensor: true);
      if (!mounted || _controller != controller) return;

      if (_flashMode == FlashMode.auto) {
        try {
          await controller.setFlashMode(FlashMode.always);
        } on CameraException catch (error) {
          debugPrint('Could not set capture flash: ${error.code}');
        }
      }
      if (!mounted || _controller != controller) return;
      file = await controller.takePicture();
    } on CameraException catch (error) {
      if (!mounted || _controller != controller) return;
      final denied = error.code == 'CameraAccessDenied' ||
          error.code == 'CameraAccessDeniedWithoutPrompt';
      setState(() {
        _isReady = false;
        _cameraPermissionDenied = denied;
        _cameraError = denied
            ? 'Allow camera access to take a photo.'
            : 'The camera could not take a photo.';
      });
      _cameraRelease = _releaseCamera();
      return;
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not take a photo')),
        );
      }
      return;
    }
    File imageFile = File(file.path);
    imageFile = await _fixOrientation(
      imageFile,
      screenOrientation: screenOrientation,
      deviceOrientation: deviceOrientation,
    );

    if (!mounted) return;

    // Small local loading indicator just for the crop step
    setState(() => _isUploading = true);

    try {
      if (_controller == controller) {
        try {
          await controller.setFlashMode(FlashMode.off);
        } on CameraException catch (error) {
          debugPrint('Could not reset capture flash: ${error.code}');
        }
      }

      final croppedFile = imageFile;

      if (!mounted) return;
      setState(() {
        _isImageTaken = true;
        _capturedFile = croppedFile;
        _isUploading = false;
        _flashMode = FlashMode.off;
      });

    } catch (e) {
      if (mounted) {
        setState(() => _isUploading = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("Error processing image: $e")));
      }
    }
  }

  /// User tapped "Retake" — discard captured image, go back to live preview.
  void _retakePhoto() {
    context.read<UploadCubit>().reset();

    // Restore the user's previously selected flash mode on the camera controller
    try {
      if (_controller != null && _controller!.value.isInitialized) {
        _controller!.setFlashMode(
          _selectedFlashMode == FlashMode.always
              ? FlashMode.torch
              : _selectedFlashMode,
        );
      }
    } catch (e) {
      debugPrint('Error restoring flash mode on retake: $e');
    }

    setState(() {
      _isImageTaken = false;
      _capturedFile = null;
      _flashMode = _selectedFlashMode;
    });
  }

  /// Step 2: user confirmed — navigate instantly to ImagePreviewPage.
  Future<void> _confirmPhoto() async {
    if (_capturedFile == null) return;
    final croppedFile = _capturedFile!;

    if (widget.fromColorPicker) {
      context.pop(croppedFile);
      return;
    } else {
      final upload = context.read<UploadCubit>();
      unawaited(upload.startUpload(croppedFile));
      unawaited(upload.confirm());
      context.pushReplacement(
        AppRoutes.imageUploadPreview,
        extra: {
          'imageFile': croppedFile,
          'image_category': "Uploaded Image",
          'sub_category': "User Upload",
        },
      );
    }
  }

  Future<void> _pickFromGallery() async {
    if (_pickingPhoto || _takingPhoto) return;
    _pickingPhoto = true;
    try {
      await _selectGalleryPhoto();
    } finally {
      _pickingPhoto = false;
    }
  }

  Future<void> _selectGalleryPhoto() async {
    final XFile? image;
    try {
      image = await ImagePicker().pickImage(source: ImageSource.gallery);
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open the photo picker')),
        );
      }
      return;
    }
    if (image == null || !mounted) return;

    File imageFile = File(image.path);

    // Resize if either dimension exceeds 1024 px.
    try {
      final lowerPath = image.path.toLowerCase();
      final bytes = await imageFile.readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded != null && (decoded.width > 1024 || decoded.height > 1024)) {
        final resized = img.copyResize(
          decoded,
          width: decoded.width > decoded.height ? 1024 : -1,
          height: decoded.height >= decoded.width ? 1024 : -1,
        );
        final isJpeg =
            lowerPath.endsWith('.jpg') || lowerPath.endsWith('.jpeg');
        final encoded = isJpeg
            ? img.encodeJpg(resized, quality: 90)
            : img.encodePng(resized);
        final resizedFile = File(
          '${imageFile.parent.path}/resized_${image.name}',
        );
        await resizedFile.writeAsBytes(encoded);
        imageFile = resizedFile;
        debugPrint(
          '🖼️ Image resized from ${decoded.width}x${decoded.height} '
          'to ${resized.width}x${resized.height}',
        );
      }
    } catch (e) {
      debugPrint('⚠️ Image resize failed, uploading original: $e');
    }

    if (!mounted) return;
    if (widget.fromColorPicker) {
      context.pop(imageFile);
      return;
    } else {
      final upload = context.read<UploadCubit>();
      unawaited(upload.startUpload(imageFile));
      unawaited(upload.confirm());
      context.pushReplacement(
        AppRoutes.imageUploadPreview,
        extra: {
          'imageFile': imageFile,
          'image_category': "Uploaded Image",
          'sub_category': "User Upload",
        },
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_isReady) {
      return Scaffold(
        appBar: AppBar(title: const Text('Camera')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_cameraError == null)
                  const CircularProgressIndicator()
                else ...[
                  Text(_cameraError!, textAlign: TextAlign.center),
                  TextButton(onPressed: _initCamera, child: const Text('Retry')),
                  if (_cameraPermissionDenied)
                    TextButton(
                      onPressed: _openCameraSettings,
                      child: const Text('Open app settings'),
                    ),
                ],
                TextButton(
                  onPressed: _pickFromGallery,
                  child: const Text('Choose from gallery'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      key: _scaffoldKey,
      drawer: const HomeDrawer(),
      backgroundColor: Colors.white,
      body: Stack(
        children: [
          // 📷 Camera Preview or Captured Image Preview
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            bottom: _bottomBarHeight,
            child: RepaintBoundary(
              child: _isImageTaken && _capturedFile != null
                  ? Container(
                      color: Colors.white,
                      child: Center(
                        child: Image.file(_capturedFile!, fit: BoxFit.contain),
                      ),
                    )
                  : GestureDetector(
                      onScaleStart: (details) {
                        _baseZoomLevel = _currentZoomLevel;
                      },
                      onScaleUpdate: (details) async {
                        if (_controller == null ||
                            !_controller!.value.isInitialized)
                          return;
                        double newZoom = _baseZoomLevel * details.scale;
                        newZoom = newZoom.clamp(_minZoomLevel, _maxZoomLevel);
                        if (newZoom != _currentZoomLevel) {
                          _currentZoomLevel = newZoom;
                          try {
                            await _controller!.setZoomLevel(newZoom);
                          } catch (e) {
                            debugPrint('Error setting zoom: $e');
                          }
                        }
                      },
                      child: Center(
                        child: AspectRatio(
                          aspectRatio: 1 / _controller!.value.aspectRatio,
                          child: CameraPreview(_controller!),
                        ),
                      ),
                    ),
            ),
          ),

          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            height: _bottomBarHeight,
            child: Container(color: Colors.white),
          ),

          // 🔘 Bottom controls — swap based on whether image is captured
          Positioned(
            bottom: (_bottomBarHeight / 2) - 36,
            left: 0,
            right: 0,
            child: Center(
              child: _isImageTaken ? _buildConfirmRow() : _buildCaptureRow(),
            ),
          ),

          Positioned(
            top: 40,
            left: 0,
            right: 0,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  icon: Icon(Icons.clear, color: Colors.white),
                  onPressed: () => {context.pop()},
                ),
                if (!_isImageTaken)
                  IconButton(
                    icon: Icon(_getFlashIcon(), color: Colors.white),
                    onPressed: _toggleFlash,
                  ),
              ],
            ),
          ),

          if (!_isImageTaken)
            Positioned(
              bottom: 45,
              left: 7,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    icon: Icon(Icons.arrow_back_ios, color: Colors.black),
                    onPressed: () => context.pop(),
                  ),
                ],
              ),
            ),

          if (_isUploading)
            const Positioned.fill(
              child: ColoredBox(
                color: Colors.black26,
                child: Center(
                  child: CircularProgressIndicator(color: TColors.primary),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // Original: menu / capture / gallery
  Widget _buildCaptureRow() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceAround,
      children: [
        const SizedBox(width: 5),
        GestureDetector(
          onTap: () => Scaffold.of(context).openDrawer(),
          child: _circleButton(child: const Icon(Icons.menu, size: 24)),
        ),
        GestureDetector(
          onTap: _capture,
          child: _circleButton(
            size: 72,
            child: const Icon(Icons.camera_alt, size: 36),
          ),
        ),
        GestureDetector(
          onTap: _pickFromGallery,
          child: _circleButton(child: const Icon(Icons.file_upload_outlined)),
        ),
        const SizedBox(width: 5),
      ],
    );
  }

  // NEW: Retake / Use Photo confirmation row
  Widget _buildConfirmRow() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        // Retake
        GestureDetector(
          onTap: _retakePhoto,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(30),
              border: Border.all(color: TColors.primary, width: 1.5),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.refresh, color: TColors.primary),
                SizedBox(width: 6),
                Text(
                  "Retake",
                  style: TextStyle(
                    color: TColors.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
        // Use Photo (confirm)
        GestureDetector(
          onTap: _confirmPhoto,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
            decoration: BoxDecoration(
              color: TColors.primary,
              borderRadius: BorderRadius.circular(30),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.check, color: Colors.white),
                SizedBox(width: 6),
                Text(
                  "Use Photo",
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _circleButton({double size = 50, required Widget child}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: const [
          BoxShadow(
            blurRadius: 3,
            color: Color(0xFF646464),
            offset: Offset(0, 2),
          ),
        ],
        color: Colors.white,
      ),
      child: Center(child: child),
    );
  }
}
