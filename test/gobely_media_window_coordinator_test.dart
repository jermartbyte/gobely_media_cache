import 'package:flutter_test/flutter_test.dart';
import 'package:gobely_media_cache/gobely_media_cache.dart';
import 'package:gobely_media_cache/gobely_media_cache_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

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
  late GobelyMediaWindowCoordinator coordinator;

  setUp(() {
    platform = WindowFakePlatform();
    GobelyMediaCachePlatform.instance = platform;
    coordinator = GobelyMediaWindowCoordinator(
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
}
