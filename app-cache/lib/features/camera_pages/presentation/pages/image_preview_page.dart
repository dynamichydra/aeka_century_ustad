import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:century_ai/core/constants/image_strings.dart';
import 'package:century_ai/cubit/products/products_cubit.dart';
import 'package:century_ai/cubit/products/products_state.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:shimmer/shimmer.dart';
import 'package:century_ai/core/auth/current_user.dart';
import 'package:century_ai/db/models/selected_image_data.dart';
import 'package:century_ai/db/repositories/selected_images_repository.dart';
import 'package:century_ai/features/camera_pages/data/services/preview_service.dart';
import 'package:century_ai/router/app_routes.dart';

class ImagePreviewPage extends StatefulWidget {
  final File imageFile;
  final String image_category;
  final String? sub_category;
  final String? image_id;
  final String? originalImageUrl;
  final String? imageUrl;

  /// "INTERIOR" or "EXTERIOR" — from the API response applicationType field
  final String? applicationType;

  const ImagePreviewPage({
    super.key,
    required this.imageFile,
    required this.image_category,
    this.sub_category,
    this.image_id,
    this.originalImageUrl,
    this.imageUrl,
    this.applicationType,
  });

  @override
  State<ImagePreviewPage> createState() => _ImagePreviewPageState();
}

class _ImagePreviewPageState extends State<ImagePreviewPage> {
  File? _currentFile;
  String? _currentAsset;
  SelectedImageData? _currentSelection;
  List<SelectedImageData> _exploreImages = [];
  final List<SelectedImageData> _history = [];
  bool _isImageLoading = false;
  bool _isLoading = false;

  /// Tracks the applicationType of whichever image is currently displayed.
  /// Initialised from the route extra; updated when user picks from "More Products".
  String? _currentApplicationType;
  final PreviewService _previewService = PreviewService();
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _currentFile = widget.imageFile;
    _currentApplicationType = widget.applicationType;
    _currentSelection = SelectedImageData(
      id: widget.image_id ?? _buildImageIdFromPath(widget.imageFile.path),
      imageData: const <int>[],
      imagePath: widget.imageUrl ?? widget.imageFile.path,
      category: widget.image_category,
      subcategory: widget.sub_category,
      selectedAt: DateTime.now(),
      applicationType: widget.applicationType,
      originalImageUrl: widget.originalImageUrl,
    );
    _initializePreview();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _initializePreview() async {
    try {
      await FileImage(widget.imageFile).evict();
    } catch (_) {}
    await _hydrateCurrentSelectionFromDb();
    await _loadExploreImages();
    _refreshSimilarProducts();
  }

  void _onScroll() {
    // Do not load more products on scroll to strictly limit to 12 images
  }

  void _pushToHistory() {
    if (_currentSelection != null) {
      _history.add(_currentSelection!);
    }
  }

  Future<void> _popHistory() async {
    if (_history.isEmpty) return;
    final previous = _history.removeLast();

    setState(() {
      _isLoading = true;
    });

    try {
      final resolved = await _resolvePreviewImage(previous);
      if (mounted) {
        setState(() {
          _currentSelection = previous;
          _currentApplicationType = previous.applicationType;
          _currentFile = resolved.file;
          _currentAsset = resolved.assetPath;
          _isImageLoading = false;
          _isLoading = false;
        });
        _refreshSimilarProducts();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not load previous image: $e')));
      }
    }
  }

  void _refreshSimilarProducts() {
    if (!mounted) return;
    final id = _currentSelection?.id ?? widget.image_id;
    if (id == null || id.trim().isEmpty) return;
    context.read<ProductsCubit>().fetchSimilarProducts(
      id,
      limit: 12,
    );
  }

  Future<void> _hydrateCurrentSelectionFromDb() async {
    final imageId = widget.image_id;
    if (imageId == null) return;
    final owner = CurrentUser.ownerId;

    try {
      final selectedImage = await SelectedImagesRepository.getImage(
        imageId,
        ownerId: owner,
      );
      if (selectedImage == null || !mounted || CurrentUser.ownerId != owner) return;

      String updatedPath = selectedImage.imagePath;
      if (!updatedPath.startsWith('http') &&
          widget.imageUrl != null &&
          widget.imageUrl!.startsWith('http')) {
        updatedPath = widget.imageUrl!;
      }

      String? updatedOriginalUrl = selectedImage.originalImageUrl;
      if ((updatedOriginalUrl == null || updatedOriginalUrl.isEmpty) &&
          widget.originalImageUrl != null &&
          widget.originalImageUrl!.startsWith('http')) {
        updatedOriginalUrl = widget.originalImageUrl!;
      }

      if (updatedPath != selectedImage.imagePath ||
          updatedOriginalUrl != selectedImage.originalImageUrl) {
        try {
          await SelectedImagesRepository.updateImageUrls(
            selectedImage.id,
            ownerId: owner,
            imagePath: updatedPath,
            originalImageUrl: updatedOriginalUrl,
          );
        } catch (_) {
          debugPrint('Could not update saved image URLs');
        }
      }

      if (!mounted || CurrentUser.ownerId != owner) return;
      setState(() {
        _currentSelection = SelectedImageData(
          id: selectedImage.id,
          imageData: selectedImage.imageData,
          imagePath: updatedPath,
          category: selectedImage.category,
          subcategory: selectedImage.subcategory,
          selectedAt: selectedImage.selectedAt,
          applicationType: selectedImage.applicationType,
          originalImageUrl: updatedOriginalUrl,
        );
        _currentApplicationType = selectedImage.applicationType;
      });
    } catch (e) {
      debugPrint('Could not load the saved image');
    }
  }

  Future<void> _loadExploreImages() async {
    final owner = CurrentUser.ownerId;
    final allImages = await SelectedImagesRepository.getAllImages();

    if (mounted && CurrentUser.ownerId == owner) {
      setState(() {
        _exploreImages = allImages;
      });
    }
  }

  Future<void> _selectExploreImage(SelectedImageData image) async {
    if (_currentSelection != null && _currentSelection!.id != image.id) {
      _pushToHistory();
    }

    setState(() {
      _isLoading = true;
    });

    try {
      final resolved = await _resolvePreviewImage(image);
      await _previewService.logPreviewDetails(
        imageCategory: image.category ?? widget.image_category,
        subCategory: image.subcategory ?? widget.sub_category ?? 'N/A',
        interiorFurniture: image.category ?? widget.image_category,
        isTrending: false,
        isLiked: false,
      );

      if (mounted) {
        setState(() {
          _currentSelection = image;
          _currentApplicationType = image.applicationType;
          _currentFile = resolved.file;
          _currentAsset = resolved.assetPath;
          _isImageLoading = false;
          _isLoading = false;
        });
        _refreshSimilarProducts();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not load image: $e')));
      }
    }
  }

  Future<void> _selectNetworkProduct(ProductImageModel product) async {
    final owner = CurrentUser.ownerId;
    setState(() {
      _isLoading = true;
    });

    try {
      // 1. Check if it already exists in SQLite
      final imageId = product.itemId ?? product.furnitureId ?? product.id;
      final existing = await SelectedImagesRepository.getImage(imageId, ownerId: owner);
      if (!mounted || CurrentUser.ownerId != owner) return;
      if (existing != null) {
        // Update applicationType from the live product data (DB may not have it)
        if (mounted) {
          setState(() {
            _currentApplicationType =
                product.applicationType ?? existing.applicationType;
          });
        }
        await _selectExploreImage(existing);
        return;
      }

      // 2. Use Cache Manager to get/download the file
      final file = await DefaultCacheManager().getSingleFile(product.image);
      final Uint8List imageBytes = await compute(
        (File f) => f.readAsBytesSync(),
        file,
      );

      // 3. Save to SQLite
      final imageData = SelectedImageData(
        id: imageId,
        imageData: imageBytes,
        imagePath: product.image.startsWith('http') ? product.image : file.path,
        category: product.category ?? widget.image_category,
        subcategory: product.subcategory ?? widget.sub_category,
        selectedAt: DateTime.now(),
        applicationType: product.applicationType,
      );

      await SelectedImagesRepository.saveImage(imageData, ownerId: owner);
      if (!mounted || CurrentUser.ownerId != owner) return;

      // 4. Update UI
      if (mounted) {
        if (_currentSelection != null) {
          _pushToHistory();
        }
        setState(() {
          _currentApplicationType = product.applicationType;
          _currentSelection = imageData;
          _currentFile = file;
          _currentAsset = null;
          _isImageLoading = false;
          _isLoading = false;
        });
        _refreshSimilarProducts();

        // Trigger logging
        await _previewService.logPreviewDetails(
          imageCategory: imageData.category ?? widget.image_category,
          subCategory: imageData.subcategory ?? widget.sub_category ?? 'N/A',
          interiorFurniture: imageData.category ?? widget.image_category,
          isTrending: product.isTrending,
          isLiked: false,
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error downloading image: $e')));
      }
    }
  }

  Future<_ResolvedPreviewImage> _resolvePreviewImage(
    SelectedImageData selectedImage,
  ) async {
    final savedPath = selectedImage.imagePath.trim();

    if (savedPath.isNotEmpty) {
      final savedFile = File(savedPath);
      if (await savedFile.exists()) {
        return _ResolvedPreviewImage(file: savedFile);
      }

      if (savedPath.startsWith('assets/')) {
        return _ResolvedPreviewImage(assetPath: savedPath);
      }
    }

    final tempDir = await getTemporaryDirectory();
    final fileName =
        'sqlite_${selectedImage.id}_${DateTime.now().millisecondsSinceEpoch}.jpg';
    final file = File('${tempDir.path}/$fileName');
    await file.writeAsBytes(selectedImage.imageData);
    return _ResolvedPreviewImage(file: file);
  }

  Future<void> _handleEdit() async {
    await _handleEditRoute(AppRoutes.imageEdit);
  }

  Future<void> _handleScrollEdit() async {
    await _handleEditRoute(AppRoutes.imageEditScroll);
  }

  Future<void> _handleEditRoute(String route) async {
    File? fileToEdit = _currentFile;

    if (_currentAsset != null) {
      try {
        final byteData = await DefaultAssetBundle.of(
          context,
        ).load(_currentAsset!);
        final tempDir = await getTemporaryDirectory();
        final fileName = _currentAsset!.replaceAll('/', '_');
        final file = File('${tempDir.path}/$fileName');
        await file.writeAsBytes(
          byteData.buffer.asUint8List(
            byteData.offsetInBytes,
            byteData.lengthInBytes,
          ),
        );
        fileToEdit = file;
      } catch (e) {
        debugPrint('Error saving asset for editing: $e');
        return;
      }
    }

    if (fileToEdit != null && mounted) {
      context.push(
        route,
        extra: {
          'imageFile': fileToEdit,
          'image_id': _currentSelection?.id ?? widget.image_id,
          'imageUrl': _currentSelection?.imagePath,
          'originalImageUrl': _currentSelection?.originalImageUrl,
          'applicationType':
              _currentApplicationType ??
              _currentSelection?.applicationType ??
              widget.applicationType,
        },
      );
    }
  }

  String _buildImageIdFromPath(String path) {
    return 'image_${Uri.encodeComponent(path.replaceAll('\\', '/'))}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8F8F8),
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Stack(
                  children: [
                    AspectRatio(aspectRatio: 1, child: _buildPreviewImage()),
                    if (!_isLoading && !_isImageLoading) ...[
                      // Positioned(
                      //   bottom: 40,
                      //   left: 0,
                      //   right: 0,
                      //   child: Column(
                      //     mainAxisSize: MainAxisSize.min,
                      //     children: [
                      //       const Icon(
                      //         Icons.touch_app_outlined,
                      //         color: Colors.white,
                      //         size: 40,
                      //       ),
                      //       const SizedBox(height: 8),
                      //       Container(
                      //         padding: const EdgeInsets.symmetric(
                      //           horizontal: 12,
                      //           vertical: 4,
                      //         ),
                      //         decoration: BoxDecoration(
                      //           color: Colors.black.withOpacity(0.3),
                      //           borderRadius: BorderRadius.circular(4),
                      //         ),
                      //         child: const Text(
                      //           'Tap on the object to apply laminates',
                      //           style: TextStyle(
                      //             color: Colors.white,
                      //             fontSize: 14,
                      //             fontWeight: FontWeight.w400,
                      //           ),
                      //         ),
                      //       ),
                      //     ],
                      //   ),
                      // ),
                    ],
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'More Products to Explore',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: Colors.black87,
                        ),
                      ),
                      GestureDetector(
                        onTap: _history.isNotEmpty ? _popHistory : null,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: _history.isNotEmpty
                                  ? const Color(0xFFE2E8F0)
                                  : const Color(0xFFE2E8F0).withOpacity(0.5),
                              width: 1,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.arrow_back_rounded,
                                size: 14,
                                color: _history.isNotEmpty
                                    ? const Color(0xFF475569)
                                    : const Color(0xFF94A3B8),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'Back',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: _history.isNotEmpty
                                      ? const Color(0xFF475569)
                                      : const Color(0xFF94A3B8),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    controller: _scrollController,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        BlocBuilder<ProductsCubit, ProductsState>(
                          builder: (context, state) {
                            if (state.isLoading && state.products.isEmpty) {
                              return GridView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                padding: const EdgeInsets.symmetric(horizontal: 16),
                                gridDelegate:
                                    const SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: 3,
                                      crossAxisSpacing: 12,
                                      mainAxisSpacing: 12,
                                      childAspectRatio: 1.0,
                                    ),
                                itemCount: 6,
                                itemBuilder: (context, index) => Shimmer.fromColors(
                                  baseColor: Colors.grey[300]!,
                                  highlightColor: Colors.grey[100]!,
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                  ),
                                ),
                              );
                            }

                            final products = state.products.take(12).toList();

                            if (products.isEmpty && !state.isLoading) {
                              return const Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 12,
                                ),
                                child: Text(
                                  'No related images to explore.',
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: Colors.black54,
                                  ),
                                ),
                              );
                            }

                            return Column(
                              children: [
                                GridView.builder(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  padding: const EdgeInsets.symmetric(horizontal: 16),
                                  gridDelegate:
                                      const SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: 3,
                                        crossAxisSpacing: 12,
                                        mainAxisSpacing: 12,
                                        childAspectRatio: 1.0,
                                      ),
                                  itemCount: products.length,
                                  itemBuilder: (context, index) {
                                    final product = products[index];
                                    return GestureDetector(
                                      onTap: () => _selectNetworkProduct(product),
                                      child: Stack(
                                        children: [
                                          ClipRRect(
                                            borderRadius: BorderRadius.circular(4),
                                            child: CachedNetworkImage(
                                              imageUrl: product.image,
                                              fit: BoxFit.cover,
                                              height: double.infinity,
                                              width: double.infinity,
                                              memCacheWidth: 300,
                                              placeholder: (context, url) =>
                                                  Shimmer.fromColors(
                                                    baseColor: Colors.grey[300]!,
                                                    highlightColor: Colors.grey[100]!,
                                                    child: Container(
                                                      color: Colors.white,
                                                      ),
                                                    ),
                                              errorWidget: (context, url, error) =>
                                                  Container(
                                                    color: Colors.grey[300],
                                                    child: const Icon(
                                                      Icons.error_outline,
                                                    ),
                                                  ),
                                            ),
                                          ),
                                          if (product.isTrending)
                                            const Positioned(
                                              top: 8,
                                              left: 8,
                                              child: Icon(
                                                Icons.local_fire_department,
                                                color: Colors.red,
                                                size: 16,
                                              ),
                                            ),
                                          if (product.isFavorite)
                                            const Positioned(
                                              top: 8,
                                              right: 8,
                                              child: Icon(
                                                Icons.favorite,
                                                color: Colors.red,
                                                size: 16,
                                              ),
                                            ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                                if (state.isLoadingMore)
                                  const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 16),
                                    child: Center(child: CircularProgressIndicator()),
                                  ),
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 100),
                      ],
                    ),
                  ),
                ),
              ],
            ),            Positioned(
              bottom: 30,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  decoration: BoxDecoration(
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.1),
                        blurRadius: 10,
                        offset: const Offset(0, 5),
                      ),
                    ],
                  ),
                  child: SizedBox(
                    width: 120,
                    height: 44,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                        padding: EdgeInsets.zero,
                        elevation: 0,
                        side: BorderSide.none,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(30),
                        ),
                      ),
                      onPressed: _handleScrollEdit,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        spacing: 8,
                        children: [
                          Image.asset(
                            'assets/icons/app_icons/edit.png',
                            height: 14,
                          ),
                          const Text(
                            'Edit',
                            style: TextStyle(
                              color: Colors.black,
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPreviewImage() {
    if (_isImageLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    return DraggableImageViewer(
      imageFile: _currentFile,
      assetPath: _currentAsset,
    );
  }

  Widget _buildExploreThumbnail(SelectedImageData image) {
    final savedPath = image.imagePath.trim();

    if (savedPath.startsWith('assets/')) {
      return Image.asset(
        savedPath,
        fit: BoxFit.cover,
        height: double.infinity,
        width: double.infinity,
      );
    }

    if (savedPath.isNotEmpty) {
      final file = File(savedPath);
      if (file.existsSync()) {
        return Image.file(
          file,
          fit: BoxFit.cover,
          height: double.infinity,
          width: double.infinity,
          cacheWidth: 300, // Optimize thumbnail memory
        );
      }
    }

    if (image.imageData.isNotEmpty) {
      return Image.memory(
        Uint8List.fromList(image.imageData),
        fit: BoxFit.cover,
        height: double.infinity,
        width: double.infinity,
      );
    }

    return Container(
      color: Colors.grey.shade300,
      alignment: Alignment.center,
      child: const Icon(Icons.image_not_supported_outlined),
    );
  }

  Widget _buildBoundingBox({
    required double top,
    required double left,
    required double width,
    required double height,
  }) {
    return Positioned(
      top: top,
      left: left,
      child: CustomPaint(
        size: Size(width, height),
        painter: _DashedRectPainter(),
      ),
    );
  }
}

class _ResolvedPreviewImage {
  final File? file;
  final String? assetPath;

  const _ResolvedPreviewImage({this.file, this.assetPath});
}

class _DashedRectPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withOpacity(0.8)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;

    const dashWidth = 8.0;
    const dashSpace = 5.0;

    final path = Path();

    for (double i = 0; i < size.width; i += dashWidth + dashSpace) {
      path.moveTo(i, 0);
      path.lineTo(i + dashWidth > size.width ? size.width : i + dashWidth, 0);
    }

    for (double i = 0; i < size.width; i += dashWidth + dashSpace) {
      path.moveTo(i, size.height);
      path.lineTo(
        i + dashWidth > size.width ? size.width : i + dashWidth,
        size.height,
      );
    }

    for (double i = 0; i < size.height; i += dashWidth + dashSpace) {
      path.moveTo(0, i);
      path.lineTo(0, i + dashWidth > size.height ? size.height : i + dashWidth);
    }

    for (double i = 0; i < size.height; i += dashWidth + dashSpace) {
      path.moveTo(size.width, i);
      path.lineTo(
        size.width,
        i + dashWidth > size.height ? size.height : i + dashWidth,
      );
    }

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(CustomPainter oldDelegate) => false;
}

class DraggableImageViewer extends StatefulWidget {
  final File? imageFile;
  final String? assetPath;

  const DraggableImageViewer({
    super.key,
    this.imageFile,
    this.assetPath,
  });

  @override
  State<DraggableImageViewer> createState() => _DraggableImageViewerState();
}

class _DraggableImageViewerState extends State<DraggableImageViewer> {
  ImageProvider? _imageProvider;
  double? _imageAspectRatio;
  double _dragX = 0.0;
  double _dragY = 0.0;

  @override
  void initState() {
    super.initState();
    _loadImageProvider();
  }

  @override
  void didUpdateWidget(covariant DraggableImageViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.imageFile != oldWidget.imageFile || widget.assetPath != oldWidget.assetPath) {
      _loadImageProvider();
    }
  }

  void _loadImageProvider() {
    if (widget.imageFile != null) {
      _imageProvider = FileImage(widget.imageFile!);
    } else if (widget.assetPath != null && widget.assetPath!.isNotEmpty) {
      _imageProvider = AssetImage(widget.assetPath!);
    } else {
      _imageProvider = null;
      setState(() {
        _imageAspectRatio = null;
        _dragX = 0.0;
        _dragY = 0.0;
      });
      return;
    }

    _resolveImageSize();
  }

  void _resolveImageSize() {
    if (_imageProvider == null) return;
    
    final ImageStream stream = _imageProvider!.resolve(const ImageConfiguration());
    ImageStreamListener? listener;
    listener = ImageStreamListener(
      (ImageInfo info, bool synchronousCall) {
        if (mounted) {
          setState(() {
            _imageAspectRatio = info.image.width / info.image.height;
            _dragX = 0.0;
            _dragY = 0.0;
          });
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          stream.removeListener(listener!);
        });
      },
      onError: (exception, stackTrace) {
        debugPrint("Error loading image size: $exception");
        if (mounted) {
          setState(() {
            _imageAspectRatio = null;
          });
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          stream.removeListener(listener!);
        });
      },
    );
    stream.addListener(listener);
  }

  @override
  Widget build(BuildContext context) {
    if (_imageProvider == null) {
      return Container(
        color: Colors.grey.shade200,
        alignment: Alignment.center,
        child: const Text(
          'Image not available',
          style: TextStyle(
            color: Colors.black54,
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
        ),
      );
    }

    if (_imageAspectRatio == null) {
      return const Center(child: CircularProgressIndicator());
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.maxWidth;
        final isLandscape = _imageAspectRatio! > 1.0;

        double maxDragX = 0.0;
        double maxDragY = 0.0;
        double scaledWidth = size;
        double scaledHeight = size;

        if (isLandscape) {
          scaledWidth = size * _imageAspectRatio!;
          scaledHeight = size;
          maxDragX = (scaledWidth - size) / 2.0;
        } else {
          scaledWidth = size;
          scaledHeight = size / _imageAspectRatio!;
          maxDragY = (scaledHeight - size) / 2.0;
        }

        _dragX = _dragX.clamp(-maxDragX, maxDragX);
        _dragY = _dragY.clamp(-maxDragY, maxDragY);

        return GestureDetector(
          onPanUpdate: (details) {
            setState(() {
              if (isLandscape) {
                _dragX = (_dragX + details.delta.dx).clamp(-maxDragX, maxDragX);
              } else {
                _dragY = (_dragY + details.delta.dy).clamp(-maxDragY, maxDragY);
              }
            });
          },
          child: ClipRect(
            child: OverflowBox(
              minWidth: scaledWidth,
              maxWidth: scaledWidth,
              minHeight: scaledHeight,
              maxHeight: scaledHeight,
              child: Transform.translate(
                offset: Offset(_dragX, _dragY),
                child: Image(
                  image: _imageProvider!,
                  width: scaledWidth,
                  height: scaledHeight,
                  fit: BoxFit.fill,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

