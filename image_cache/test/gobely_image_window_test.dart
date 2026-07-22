import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gobely_image_cache/gobely_image_cache.dart';

void main() {
  test('prefetches the approved current and next-ten image window', () async {
    final cache = _FakeCache();
    final coordinator = GobelyImageWindowCoordinator(
      cache: cache,
      policy: const GobelyImageWindowPolicy(settleDelay: Duration.zero),
    );
    final items = <GobelyImageWindowItem>[
      const GobelyImageWindowItem(postId: 'current', photoUrl: 'current'),
      for (var index = 1; index <= 10; index++)
        GobelyImageWindowItem(
          postId: '$index',
          carouselUrls: <String>['$index-a', '$index-b'],
        ),
    ];

    await coordinator.initialize();
    await coordinator.updateWindow(items: items, currentIndex: 0);

    expect(cache.prefetched, contains('current'));
    expect(cache.prefetched, containsAll(<String>['1-a', '1-b', '3-b']));
    expect(cache.prefetched, containsAll(<String>['4-a', '10-a']));
    expect(cache.prefetched, isNot(contains('4-b')));
    expect(cache.prefetched, isNot(contains('10-b')));
    expect(cache.pinned, <String>{'current'});
  });
}

class _FakeCache implements GobelyImageCacheStore {
  final Set<String> prefetched = <String>{};
  final Set<String> pinned = <String>{};

  @override
  Future<void> initialize() async {}

  @override
  String canonicalUrl(String sourceUrl) => sourceUrl;

  @override
  Future<GobelyImageCachePayload> load(String sourceUrl) async {
    return GobelyImageCachePayload(
      bytes: Uint8List(0),
      canonicalUrl: sourceUrl,
      contentType: 'image/webp',
      fromDisk: false,
      persisted: false,
    );
  }

  @override
  Future<GobelyImageCachePayload?> cached(String sourceUrl) async => null;

  @override
  Future<void> prefetch(Iterable<String> sourceUrls) async {
    prefetched.addAll(sourceUrls);
  }

  @override
  Future<void> setPinned(
    Iterable<String> sourceUrls, {
    required bool pinned,
  }) async {
    if (pinned) {
      this.pinned.addAll(sourceUrls);
    } else {
      this.pinned.removeAll(sourceUrls);
    }
  }

  @override
  Future<void> prune() async {}

  @override
  Future<GobelyImageCacheStats> stats() async {
    return const GobelyImageCacheStats(
      totalBytes: 0,
      softLimitBytes: 0,
      hardLimitBytes: 0,
      entryCount: 0,
      activeDownloads: 0,
      queuedDownloads: 0,
    );
  }
}
