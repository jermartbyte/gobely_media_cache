import 'package:flutter_test/flutter_test.dart';
import 'package:gobely_media_cache/gobely_media_cache.dart';
import 'package:gobely_media_cache/gobely_media_cache_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class WindowFakeImageCache implements GobelyImageCacheStore {
  final List<String> prefetched = <String>[];
  final List<(Set<String>, bool)> pinChanges = <(Set<String>, bool)>[];

  @override
  Future<GobelyImageCachePayload?> cached(String sourceUrl) async => null;

  @override
  String canonicalUrl(String sourceUrl) => sourceUrl;

  @override
  Future<void> initialize() async {}

  @override
  Future<GobelyImageCachePayload> load(String sourceUrl) {
    throw UnimplementedError();
  }

  @override
  Future<void> prefetch(Iterable<String> sourceUrls) async {
    prefetched.addAll(sourceUrls);
  }

  @override
  Future<void> prune() async {}

  @override
  Future<void> setPinned(
    Iterable<String> sourceUrls, {
    required bool pinned,
  }) async {
    pinChanges.add((sourceUrls.toSet(), pinned));
  }

  @override
  Future<GobelyImageCacheStats> stats() async {
    return const GobelyImageCacheStats(
      totalBytes: 0,
      softLimitBytes: 1,
      hardLimitBytes: 2,
      entryCount: 0,
      activeDownloads: 0,
      queuedDownloads: 0,
    );
  }
}

class WindowFakePlatform extends GobelyMediaCachePlatform
    with MockPlatformInterfaceMixin {
  final Map<String, Map<Object?, Object?>> cacheEntries = {};
  final List<String> prefetched = [];
  final List<String> removed = [];
  final List<(String, bool)> pinChanges = [];

  String currentNetworkClass = 'wifi';

  @override
  Future<void> configure({
    required int videoSoftLimitBytes,
    required int videoHardLimitBytes,
    required int maxConcurrentVideoDownloads,
  }) async {}

  @override
  Future<List<Map<Object?, Object?>>> entries() async {
    return cacheEntries.values.toList(growable: false);
  }

  @override
  Future<String> networkClass() async => currentNetworkClass;

  @override
  Future<Map<Object?, Object?>> prefetchVideo({
    required String assetId,
    required String url,
    required double minimumDurationSeconds,
    required int preferredHeight,
  }) async {
    prefetched.add(assetId);
    final entry = <Object?, Object?>{
      'assetId': assetId,
      'url': url,
      'state': 'queued',
      'targetSeconds': minimumDurationSeconds,
      'loadedSeconds': 0.0,
      'downloadedBytes': 0,
      'selectedHeight': preferredHeight,
      'isPinned': false,
    };
    cacheEntries[assetId] = entry;
    return entry;
  }

  @override
  Future<void> remove(String assetId) async {
    removed.add(assetId);
    cacheEntries.remove(assetId);
  }

  @override
  Future<void> setPinned(String assetId, {required bool pinned}) async {
    pinChanges.add((assetId, pinned));
    final entry = cacheEntries[assetId];
    if (entry != null) entry['isPinned'] = pinned;
  }

  @override
  Future<Map<Object?, Object?>?> status(String assetId) async {
    return cacheEntries[assetId];
  }

  @override
  Future<Map<Object?, Object?>> stats() async => <Object?, Object?>{
    'totalBytes': 0,
    'softLimitBytes': 1,
    'hardLimitBytes': 2,
    'activeDownloads': 0,
    'queuedDownloads': 0,
    'entryCount': cacheEntries.length,
  };

  @override
  Future<void> touch(String assetId) async {}

  @override
  Future<void> prune() async {}
}

List<GobelyMediaWindowItem> makeItems(int count) {
  return List<GobelyMediaWindowItem>.generate(
    count,
    (index) => GobelyMediaWindowItem(
      postId: '$index',
      videoUrl: 'https://example.com/$index/playlist.m3u8',
    ),
  );
}

void markReady(WindowFakePlatform platform) {
  for (final entry in platform.cacheEntries.values) {
    entry['state'] = 'partial';
    entry['loadedSeconds'] = 15.0;
    entry['downloadedBytes'] = 1024;
  }
}

void main() {
  late WindowFakePlatform platform;
  late WindowFakeImageCache imageCache;
  late GobelyMediaWindowCoordinator coordinator;

  setUp(() {
    platform = WindowFakePlatform();
    imageCache = WindowFakeImageCache();
    GobelyMediaCachePlatform.instance = platform;
    coordinator = GobelyMediaWindowCoordinator(
      imageCache: imageCache,
      policy: const GobelyMediaWindowPolicy(settleDelay: Duration.zero),
    );
  });

  tearDown(() => coordinator.dispose());

  test('wifi schedules current plus videos in the next ten posts', () async {
    await coordinator.updateWindow(items: makeItems(30), currentIndex: 5);

    expect(platform.prefetched, [
      'post:5',
      'post:6',
      'post:7',
      'post:8',
      'post:9',
      'post:10',
      'post:11',
      'post:12',
      'post:13',
      'post:14',
      'post:15',
    ]);
    expect(platform.pinChanges, contains(('post:5', true)));
  });

  test('moving one post only adds the new tenth candidate', () async {
    final items = makeItems(30);
    await coordinator.updateWindow(items: items, currentIndex: 5);
    markReady(platform);
    platform.prefetched.clear();

    await coordinator.updateWindow(items: items, currentIndex: 6);

    expect(platform.prefetched, ['post:16']);
    expect(platform.pinChanges, contains(('post:5', false)));
    expect(platform.pinChanges, contains(('post:6', true)));
    expect(platform.removed, isEmpty);
  });

  test('cellular schedules only the next three posts', () async {
    await coordinator.updateWindow(
      items: makeItems(30),
      currentIndex: 5,
      networkClass: GobelyCacheNetworkClass.cellular,
    );

    expect(platform.prefetched, ['post:5', 'post:6', 'post:7', 'post:8']);
  });

  test(
    'low data mode keeps current playback but disables speculation',
    () async {
      await coordinator.updateWindow(
        items: makeItems(30),
        currentIndex: 5,
        networkClass: GobelyCacheNetworkClass.lowData,
      );

      expect(platform.prefetched, ['post:5']);
    },
  );

  test('rapid scroll cancels active speculative work', () async {
    final items = makeItems(30);
    await coordinator.updateWindow(items: items, currentIndex: 5);
    platform.removed.clear();

    await coordinator.updateWindow(
      items: items,
      currentIndex: 12,
      isRapidScrolling: true,
    );

    expect(
      platform.removed,
      containsAll(<String>[
        'post:5',
        'post:6',
        'post:7',
        'post:8',
        'post:9',
        'post:10',
        'post:11',
      ]),
    );
    expect(platform.removed, isNot(contains('post:12')));
  });

  test(
    'image window keeps complete nearby carousels and distant covers',
    () async {
      final items = List<GobelyMediaWindowItem>.generate(
        11,
        (index) => GobelyMediaWindowItem(
          postId: '$index',
          carouselUrls: <String>['c${index}a', 'c${index}b'],
        ),
      );

      await coordinator.updateWindow(items: items, currentIndex: 0);

      expect(imageCache.prefetched.toSet(), <String>{
        'c0a',
        'c0b',
        'c1a',
        'c1b',
        'c2a',
        'c2b',
        'c3a',
        'c3b',
        'c4a',
        'c5a',
        'c6a',
        'c7a',
        'c8a',
        'c9a',
        'c10a',
      });
      expect(imageCache.prefetched, isNot(contains('c4b')));
      expect(imageCache.prefetched, isNot(contains('c10b')));
      expect(
        imageCache.pinChanges.any(
          (change) =>
              change.$2 &&
              change.$1.length == 2 &&
              change.$1.containsAll(<String>{'c0a', 'c0b'}),
        ),
        isTrue,
      );
    },
  );
}
