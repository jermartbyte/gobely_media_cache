import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'gobely_image_cache_types.dart';

@immutable
class GobelyCachedImageProvider
    extends ImageProvider<GobelyCachedImageProvider> {
  GobelyCachedImageProvider(
    String sourceUrl, {
    required GobelyImageCacheStore cache,
    this.scale = 1.0,
  }) : url = cache.canonicalUrl(sourceUrl),
       _cache = cache;

  final String url;
  final double scale;
  final GobelyImageCacheStore _cache;

  @override
  Future<GobelyCachedImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) {
    return SynchronousFuture<GobelyCachedImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    GobelyCachedImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _load(key, decode),
      scale: key.scale,
      debugLabel: key.url,
    );
  }

  Future<ui.Codec> _load(
    GobelyCachedImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    final payload = await key._cache.load(key.url);
    final buffer = await ui.ImmutableBuffer.fromUint8List(payload.bytes);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) {
    return other is GobelyCachedImageProvider &&
        other.url == url &&
        other.scale == scale &&
        identical(other._cache, _cache);
  }

  @override
  int get hashCode => Object.hash(url, scale, identityHashCode(_cache));

  @override
  String toString() => '$runtimeType($url, scale: $scale)';
}
