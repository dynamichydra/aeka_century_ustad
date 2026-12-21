import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

/// Displays a remote persisted image with disk caching and a visible loading
/// placeholder so image containers do not collapse while fetching.
class PersistedNetworkImage extends StatelessWidget {
  const PersistedNetworkImage({
    super.key,
    required this.imageUrl,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.memCacheWidth,
    this.placeholderHeight,
    this.loaderSize = 28,
    this.backgroundColor = const Color(0xFFF5F5F5),
    this.errorWidget,
  });

  final String imageUrl;
  final double? width;
  final double? height;
  final BoxFit fit;
  final int? memCacheWidth;
  final double? placeholderHeight;
  final double loaderSize;
  final Color backgroundColor;
  final Widget? errorWidget;

  @override
  Widget build(BuildContext context) {
    final resolvedPlaceholderHeight = height ?? placeholderHeight;
    final placeholder = Container(
      width: width ?? double.infinity,
      height: resolvedPlaceholderHeight,
      color: backgroundColor,
      alignment: Alignment.center,
      child: SizedBox(
        width: loaderSize,
        height: loaderSize,
        child: const CircularProgressIndicator(
          strokeWidth: 2.5,
          color: Color(0xFFD0232A),
        ),
      ),
    );

    final fallback =
        errorWidget ??
        Container(
          width: width ?? double.infinity,
          height: resolvedPlaceholderHeight,
          color: backgroundColor,
          alignment: Alignment.center,
          child: const Icon(
            Icons.broken_image_outlined,
            color: Colors.grey,
            size: 28,
          ),
        );

    return CachedNetworkImage(
      imageUrl: imageUrl,
      width: width,
      height: height,
      fit: fit,
      memCacheWidth: memCacheWidth,
      fadeInDuration: const Duration(milliseconds: 180),
      placeholder: (_, _) => placeholder,
      errorWidget: (_, _, _) => fallback,
    );
  }
}
