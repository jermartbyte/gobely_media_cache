import 'gobely_image_cache_types.dart';

GobelyImageCacheBackend createGobelyImageCacheBackend({
  required int softLimitBytes,
  required int hardLimitBytes,
  required int maxConcurrentDownloads,
  required int maximumResponseBytes,
  required bool requireWebpForPersistence,
  String? rootDirectoryPath,
}) {
  return _UnsupportedGobelyImageCacheBackend(
    softLimitBytes: softLimitBytes,
    hardLimitBytes: hardLimitBytes,
  );
}

class _UnsupportedGobelyImageCacheBackend implements GobelyImageCacheBackend {
  const _UnsupportedGobelyImageCacheBackend({
    required this.softLimitBytes,
    required this.hardLimitBytes,
  });

  final int softLimitBytes;
  final int hardLimitBytes;

  @override
  Future<GobelyImageCachePayload?> cached(String canonicalUrl) async => null;

  @override
  Future<void> initialize() async {}

  @override
  Future<GobelyImageCachePayload> load(String canonicalUrl) {
    return Future<GobelyImageCachePayload>.error(
      UnsupportedError(
        'Persistent image caching is unavailable on this platform.',
      ),
    );
  }

  @override
  Future<void> prune() async {}

  @override
  Future<void> setPinned(
    Iterable<String> canonicalUrls, {
    required bool pinned,
  }) async {}

  @override
  Future<GobelyImageCacheStats> stats() async {
    return GobelyImageCacheStats(
      totalBytes: 0,
      softLimitBytes: softLimitBytes,
      hardLimitBytes: hardLimitBytes,
      entryCount: 0,
      activeDownloads: 0,
      queuedDownloads: 0,
    );
  }
}
