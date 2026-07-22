import 'dart:collection';

import 'src/gobely_image_cache_backend_stub.dart'
    if (dart.library.io) 'src/gobely_image_cache_backend_io.dart';
import 'src/gobely_cached_image_provider.dart';
import 'src/gobely_image_cache_types.dart';

export 'src/gobely_cached_image_provider.dart';
export 'src/gobely_image_cache_types.dart';
export 'gobely_image_window.dart';

class GobelyImageCache implements GobelyImageCacheStore {
  GobelyImageCache({
    this.feedImageWidth = 1080,
    this.feedImageQuality = 85,
    int softLimitBytes = 135 * 1024 * 1024,
    int hardLimitBytes = 150 * 1024 * 1024,
    int maxConcurrentDownloads = 2,
    int maximumResponseBytes = 20 * 1024 * 1024,
    bool requireWebpForPersistence = true,
    String? rootDirectoryPath,
  }) : assert(feedImageWidth > 0),
       assert(feedImageQuality >= 0 && feedImageQuality <= 100),
       assert(softLimitBytes > 0),
       assert(hardLimitBytes >= softLimitBytes),
       _backend = createGobelyImageCacheBackend(
         softLimitBytes: softLimitBytes,
         hardLimitBytes: hardLimitBytes,
         maxConcurrentDownloads: maxConcurrentDownloads,
         maximumResponseBytes: maximumResponseBytes,
         requireWebpForPersistence: requireWebpForPersistence,
         rootDirectoryPath: rootDirectoryPath,
       );

  static final GobelyImageCache shared = GobelyImageCache();

  static GobelyCachedImageProvider provider(
    String sourceUrl, {
    double scale = 1.0,
  }) {
    return GobelyCachedImageProvider(sourceUrl, cache: shared, scale: scale);
  }

  static const String _gobelyAssetsHost = 'gobely-assets.b-cdn.net';
  static const Set<String> _transformationParameters = <String>{
    'format',
    'quality',
    'upscaling',
    'width',
  };

  final int feedImageWidth;
  final int feedImageQuality;
  final GobelyImageCacheBackend _backend;
  bool? _webpDerivativesAvailable;

  @override
  Future<void> initialize() => _backend.initialize();

  @override
  String canonicalUrl(String sourceUrl) {
    final trimmed = sourceUrl.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.toLowerCase() != _gobelyAssetsHost) {
      return trimmed;
    }

    final parameters = SplayTreeMap<String, String>();
    for (final entry in uri.queryParameters.entries) {
      if (!_transformationParameters.contains(entry.key.toLowerCase())) {
        parameters[entry.key] = entry.value;
      }
    }
    parameters
      ..['format'] = 'webp'
      ..['quality'] = '$feedImageQuality'
      ..['upscaling'] = 'off'
      ..['width'] = '$feedImageWidth';
    return uri.replace(queryParameters: parameters, fragment: '').toString();
  }

  @override
  Future<GobelyImageCachePayload> load(String sourceUrl) async {
    final payload = await _backend.load(canonicalUrl(sourceUrl));
    _webpDerivativesAvailable =
        payload.contentType.toLowerCase() == 'image/webp';
    return payload;
  }

  @override
  Future<GobelyImageCachePayload?> cached(String sourceUrl) {
    return _backend.cached(canonicalUrl(sourceUrl));
  }

  @override
  Future<void> prefetch(Iterable<String> sourceUrls) async {
    final urls = sourceUrls
        .map((url) => url.trim())
        .where((url) => url.isNotEmpty)
        .toSet();
    if (urls.isEmpty || _webpDerivativesAvailable == false) return;

    if (_webpDerivativesAvailable == null) {
      final probeUrl = urls.first;
      await load(probeUrl);
      urls.remove(probeUrl);
    }
    if (_webpDerivativesAvailable != true || urls.isEmpty) return;

    await Future.wait<void>(
      urls.map((url) async {
        await load(url);
      }),
    );
  }

  @override
  Future<void> setPinned(Iterable<String> sourceUrls, {required bool pinned}) {
    return _backend.setPinned(
      sourceUrls.map(canonicalUrl).where((url) => url.isNotEmpty).toSet(),
      pinned: pinned,
    );
  }

  @override
  Future<void> prune() => _backend.prune();

  @override
  Future<GobelyImageCacheStats> stats() => _backend.stats();
}
