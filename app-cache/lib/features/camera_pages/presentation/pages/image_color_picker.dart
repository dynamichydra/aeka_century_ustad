import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:century_ai/features/camera_pages/presentation/widgets/persisted_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:century_ai/router/app_routes.dart';

class ImageColorPickerPage extends StatefulWidget {
  final File imageFile;
  final File? originalImage;

  const ImageColorPickerPage({
    super.key,
    required this.imageFile,
    this.originalImage,
  });

  @override
  State<ImageColorPickerPage> createState() => _ImageColorPickerPageState();
}

class _ImageColorPickerPageState extends State<ImageColorPickerPage> {
  GlobalKey _imageKey = GlobalKey();
  Offset _touchPos = Offset.zero;
  Color _primaryColor = const Color(0xFFE5E5E5);
  Color _complimentaryColor1 = const Color(0xFFE5E5E5);
  Color _complimentaryColor2 = const Color(0xFFCDCDCD);

  ui.Image? _cachedImage;
  ByteData? _pixelData;
  late File _currentImage;
  final ImagePicker _picker = ImagePicker();
  bool _isCapturing = false;
  bool _isDraggingTarget = false;

  double? _imageAspectRatio;
  bool _imageLoadError = false;
  double _dragX = 0.0;
  double _dragY = 0.0;
  ImageStream? _imageStream;
  ImageStreamListener? _imageStreamListener;

  bool get _isNetworkSource => _currentImage.path.startsWith('http');

  void _clearStreamListener() {
    if (_imageStream != null && _imageStreamListener != null) {
      _imageStream!.removeListener(_imageStreamListener!);
    }
    _imageStream = null;
    _imageStreamListener = null;
  }

  void _setImage(File newImage) {
    setState(() {
      _currentImage = newImage;
      _cachedImage = null;
      _pixelData = null;
      _imageAspectRatio = null;
      _imageLoadError = false;
      _dragX = 0.0;
      _dragY = 0.0;
      _imageKey = GlobalKey();
    });
    _resolveImageSize();
  }

  void _resolveImageSize() {
    _clearStreamListener();
    if (!mounted) return;
    if (!_isNetworkSource && !_currentImage.existsSync()) {
      setState(() => _imageLoadError = true);
      return;
    }

    final ImageProvider imageProvider = _isNetworkSource
        ? CachedNetworkImageProvider(_currentImage.path)
        : FileImage(_currentImage);
    final ImageStream stream = imageProvider.resolve(
      const ImageConfiguration(),
    );
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (ImageInfo info, bool synchronousCall) {
        void applyResolvedSize() {
          if (!mounted) return;
          final size = MediaQuery.sizeOf(context);
          setState(() {
            _imageAspectRatio = info.image.width / info.image.height;
            _imageLoadError = false;
            if (_touchPos == Offset.zero) {
              _touchPos = Offset(size.width / 2, size.height * 0.3);
            }
            _dragX = 0.0;
            _dragY = 0.0;
          });
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _captureBoundary();
          });
        }

        // If ImageCache resolves synchronously inside initState/build, defer
        // reading MediaQuery / calling setState until the current frame completes.
        if (synchronousCall) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            applyResolvedSize();
            _clearStreamListener();
          });
        } else {
          applyResolvedSize();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _clearStreamListener();
          });
        }
      },
      onError: (exception, stackTrace) {
        debugPrint("Error loading image size: $exception");
        if (mounted) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() => _imageLoadError = true);
            _clearStreamListener();
          });
        }
      },
    );
    _imageStream = stream;
    _imageStreamListener = listener;
    stream.addListener(listener);
  }

  @override
  void initState() {
    super.initState();
    _currentImage = widget.imageFile;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _resolveImageSize();
    });
  }

  @override
  void dispose() {
    _clearStreamListener();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final XFile? pickedFile = await _picker.pickImage(source: source);
      if (pickedFile != null && mounted) {
        _setImage(File(pickedFile.path));
      }
    } catch (e) {
      debugPrint("Error picking image: $e");
    }
  }

  Future<void> _captureBoundary() async {
    if (_isCapturing) return;
    _isCapturing = true;
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;

      // Small delay to ensure image paint completed
      await Future.delayed(const Duration(milliseconds: 100));
      if (!mounted) return;

      final RenderRepaintBoundary? boundary =
          _imageKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null || !boundary.hasSize) return;

      final ui.Image img = await boundary.toImage(pixelRatio: 1.0);
      final ByteData? data = await img.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (mounted) {
        setState(() {
          _cachedImage = img;
          _pixelData = data;
        });
        _pickColorAt(_touchPos);
      }
    } catch (e) {
      debugPrint("Error capturing boundary: $e");
    } finally {
      _isCapturing = false;
    }
  }

  void _pickColorAt(Offset localPos) {
    if (_pixelData == null || _cachedImage == null) return;

    final int x = localPos.dx.toInt().clamp(0, _cachedImage!.width - 1);
    final int y = localPos.dy.toInt().clamp(0, _cachedImage!.height - 1);

    final int byteOffset = (y * _cachedImage!.width + x) * 4;

    if (byteOffset + 3 >= _pixelData!.lengthInBytes) return;

    final int r = _pixelData!.getUint8(byteOffset);
    final int g = _pixelData!.getUint8(byteOffset + 1);
    final int b = _pixelData!.getUint8(byteOffset + 2);
    final int a = _pixelData!.getUint8(byteOffset + 3);

    if (a == 0) return;

    final color = Color.fromARGB(a, r, g, b);

    setState(() {
      _primaryColor = color;
      _complimentaryColor1 = Color.fromARGB(
        a,
        (255 - r).clamp(0, 255),
        (255 - g).clamp(0, 255),
        (255 - b).clamp(0, 255),
      );
      _complimentaryColor2 = _primaryColor.withValues(alpha: 0.7);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF2C2C2C),
      body: Column(
        children: [
          // Top Image Area
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final viewportWidth = constraints.maxWidth;
                final viewportHeight = constraints.maxHeight;

                if (_imageLoadError) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.broken_image_outlined,
                          color: Colors.white70,
                          size: 40,
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'Could not load image',
                          style: TextStyle(color: Colors.white70),
                        ),
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: () {
                            setState(() => _imageLoadError = false);
                            _resolveImageSize();
                          },
                          child: const Text(
                            'Retry',
                            style: TextStyle(color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                  );
                }

                if (_imageAspectRatio == null) {
                  return const Center(
                    child: CircularProgressIndicator(color: Colors.white),
                  );
                }

                final viewportRatio = viewportWidth / viewportHeight;
                final isLandscape = _imageAspectRatio! > viewportRatio;

                double maxDragX = 0.0;
                double maxDragY = 0.0;
                double scaledWidth = viewportWidth;
                double scaledHeight = viewportHeight;

                if (isLandscape) {
                  scaledWidth = viewportHeight * _imageAspectRatio!;
                  scaledHeight = viewportHeight;
                  maxDragX = (scaledWidth - viewportWidth) / 2.0;
                } else {
                  scaledWidth = viewportWidth;
                  scaledHeight = viewportWidth / _imageAspectRatio!;
                  maxDragY = (scaledHeight - viewportHeight) / 2.0;
                }

                _dragX = _dragX.clamp(-maxDragX, maxDragX);
                _dragY = _dragY.clamp(-maxDragY, maxDragY);

                return Stack(
                  children: [
                    RepaintBoundary(
                      key: _imageKey,
                      child: GestureDetector(
                        onPanStart: (details) {
                          final distance =
                              (details.localPosition - _touchPos).distance;
                          _isDraggingTarget = distance < 45.0;
                          if (_isDraggingTarget) {
                            setState(() {
                              _touchPos = details.localPosition;
                            });
                            if (_pixelData != null) {
                              _pickColorAt(details.localPosition);
                            } else {
                              _captureBoundary();
                            }
                          }
                        },
                        onPanUpdate: (details) {
                          if (_isDraggingTarget) {
                            setState(() {
                              _touchPos = details.localPosition;
                            });
                            if (_pixelData != null) {
                              _pickColorAt(details.localPosition);
                            }
                          } else {
                            setState(() {
                              if (isLandscape) {
                                _dragX = (_dragX + details.delta.dx).clamp(
                                  -maxDragX,
                                  maxDragX,
                                );
                              } else {
                                _dragY = (_dragY + details.delta.dy).clamp(
                                  -maxDragY,
                                  maxDragY,
                                );
                              }
                            });
                            _cachedImage = null;
                            _pixelData = null;
                          }
                        },
                        onPanEnd: (details) {
                          if (!_isDraggingTarget) {
                            _captureBoundary();
                          }
                          _isDraggingTarget = false;
                        },
                        onTapDown: (details) {
                          setState(() {
                            _touchPos = details.localPosition;
                          });
                          if (_pixelData != null) {
                            _pickColorAt(details.localPosition);
                          } else {
                            _captureBoundary();
                          }
                        },
                        child: Container(
                          width: viewportWidth,
                          height: viewportHeight,
                          color: Colors.black,
                          child: ClipRect(
                            child: OverflowBox(
                              minWidth: scaledWidth,
                              maxWidth: scaledWidth,
                              minHeight: scaledHeight,
                              maxHeight: scaledHeight,
                              child: Transform.translate(
                                offset: Offset(_dragX, _dragY),
                                child: _isNetworkSource
                                    ? PersistedNetworkImage(
                                        imageUrl: _currentImage.path,
                                        width: scaledWidth,
                                        height: scaledHeight,
                                        fit: BoxFit.fill,
                                        backgroundColor: Colors.black,
                                      )
                                    : Image.file(
                                        _currentImage,
                                        width: scaledWidth,
                                        height: scaledHeight,
                                        fit: BoxFit.fill,
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                    // Color Picker Target Icon
                    Positioned(
                      left: _touchPos.dx - 20,
                      top: _touchPos.dy - 20,
                      child: IgnorePointer(
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.3),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2),
                          ),
                          child: const Icon(
                            Icons.gps_fixed,
                            color: Colors.white,
                            size: 24,
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),

          // Bottom Panel
          Container(
            padding: const EdgeInsets.all(24),
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Primary Color
                    Expanded(
                      flex: 4,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            "Primary",
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Container(
                            height: 40,
                            decoration: BoxDecoration(
                              color: _primaryColor,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            "Grand Forrester",
                            style: TextStyle(fontSize: 10, color: Colors.grey),
                          ),
                          const Text(
                            "8A660",
                            style: TextStyle(fontSize: 10, color: Colors.grey),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 24),
                    // Complimentary Colors
                    Expanded(
                      flex: 6,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            "Complimentary",
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  children: [
                                    Container(
                                      height: 40,
                                      decoration: BoxDecoration(
                                        color: _complimentaryColor1,
                                        borderRadius: const BorderRadius.only(
                                          topLeft: Radius.circular(4),
                                          bottomLeft: Radius.circular(4),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    const Text(
                                      "Calming Touch",
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: Colors.grey,
                                      ),
                                    ),
                                    const Text(
                                      "8A660",
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: Colors.grey,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Expanded(
                                child: Column(
                                  children: [
                                    Container(
                                      height: 40,
                                      decoration: BoxDecoration(
                                        color: _complimentaryColor2,
                                        borderRadius: const BorderRadius.only(
                                          topRight: Radius.circular(4),
                                          bottomRight: Radius.circular(4),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    const Text(
                                      "Full Boom",
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: Colors.grey,
                                      ),
                                    ),
                                    const Text(
                                      "8A660",
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: Colors.grey,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                // Buttons
                Row(
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.grey.shade300),
                      ),
                      child: IconButton(
                        onPressed: () => context.pop(),
                        icon: const Icon(Icons.arrow_back),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.grey.shade300),
                      ),
                      child: IconButton(
                        onPressed: () async {
                          final result = await context.push(
                            AppRoutes.camera,
                            extra: {
                              'fromColorPicker': true,
                              'originalImage': widget.originalImage ?? widget.imageFile,
                            },
                          );
                          if (result is File && mounted) {
                            _setImage(result);
                          }
                        },
                        icon: const Icon(Icons.camera_alt_outlined),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.grey.shade300),
                      ),
                      child: IconButton(
                        onPressed: () => _pickImage(ImageSource.gallery),
                        icon: const Icon(Icons.photo_library_outlined),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(context, _primaryColor);
                        },
                        icon: const Icon(Icons.gps_fixed),
                        label: const Text("Load Color"),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(30),
                          ),
                          side: BorderSide(color: Colors.grey.shade300),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.pop(context, _primaryColor);
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.black,
                      foregroundColor: Colors.white,
                      shadowColor: Colors.transparent,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30),
                      ),
                      side: BorderSide.none,
                    ),
                    child: const Text("Done"),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
