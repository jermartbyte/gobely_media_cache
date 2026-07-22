import 'dart:typed_data';

class GobelyImageCachePayload {
  const GobelyImageCachePayload({
    required this.bytes,
    required this.canonicalUrl,
    required this.contentType,
    required this.fromDisk,
    required this.persisted,
  });

  final Uint8List bytes;
  final String canonicalUrl;
  final String contentType;
  final bool fromDisk;
  final bool persisted;
}

class GobelyImageCacheStats {
  const GobelyImageCacheStats({
    required this.totalBytes,
    required this.softLimitBytes,
    required this.hardLimitBytes,
    required this.entryCount,
    required this.activeDownloads,
    required this.queuedDownloads,
  });

  final int totalBytes;
  final int softLimitBytes;
  final int hardLimitBytes;
  final int entryCount;
  final int activeDownloads;
  final int queuedDownloads;
}

abstract interface class GobelyImageCacheStore {
  Future<void> initialize();

  String canonicalUrl(String sourceUrl);

  Future<GobelyImageCachePayload> load(String sourceUrl);

  Future<GobelyImageCachePayload?> cached(String sourceUrl);

  Future<void> prefetch(Iterable<String> sourceUrls);

  Future<void> setPinned(Iterable<String> sourceUrls, {required bool pinned});

  Future<void> prune();

  Future<GobelyImageCacheStats> stats();
}

abstract interface class GobelyImageCacheBackend {
  Future<void> initialize();

  Future<GobelyImageCachePayload> load(String canonicalUrl);

  Future<GobelyImageCachePayload?> cached(String canonicalUrl);

  Future<void> setPinned(
    Iterable<String> canonicalUrls, {
    required bool pinned,
  });

  Future<void> prune();

  Future<GobelyImageCacheStats> stats();
}
