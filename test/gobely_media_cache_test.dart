import 'package:flutter_test/flutter_test.dart';
import 'package:gobely_media_cache/gobely_media_cache.dart';
import 'package:gobely_media_cache/gobely_media_cache_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class FakeGobelyMediaCachePlatform extends GobelyMediaCachePlatform
    with MockPlatformInterfaceMixin {
  @override
  Future<void> configure({
    required int videoSoftLimitBytes,
    required int videoHardLimitBytes,
    required int maxConcurrentVideoDownloads,
  }) async {}

  @override
  Future<Map<Object?, Object?>> prefetchVideo({
    required String assetId,
    required String url,
    required double minimumDurationSeconds,
    required int preferredHeight,
  }) async {
    return <Object?, Object?>{
      'assetId': assetId,
      'url': url,
      'state': 'partial',
      'targetSeconds': minimumDurationSeconds,
      'loadedSeconds': minimumDurationSeconds,
      'downloadedBytes': 1024,
      'isPinned': false,
    };
  }

  @override
  Future<List<Map<Object?, Object?>>> entries() async => const [];

  @override
  Future<String> networkClass() async => 'wifi';

  @override
  Future<String> playbackUrl({
    required String assetId,
    required String url,
  }) async => 'http://127.0.0.1:1234/$assetId.m3u8';

  @override
  Future<void> prune() async {}

  @override
  Future<void> remove(String assetId) async {}

  @override
  Future<void> setPinned(String assetId, {required bool pinned}) async {}

  @override
  Future<Map<Object?, Object?>?> status(String assetId) async => null;

  @override
  Future<Map<Object?, Object?>> stats() async => const <Object?, Object?>{
    'totalBytes': 0,
    'softLimitBytes': 1,
    'hardLimitBytes': 2,
    'activeDownloads': 0,
    'queuedDownloads': 0,
    'entryCount': 0,
  };

  @override
  Future<void> touch(String assetId) async {}
}

void main() {
  test('prefetchVideo maps the native cache entry', () async {
    GobelyMediaCachePlatform.instance = FakeGobelyMediaCachePlatform();

    const cache = GobelyMediaCache();
    final entry = await cache.prefetchVideo(
      assetId: 'video-1',
      url: 'https://example.com/playlist.m3u8',
    );

    expect(entry.assetId, 'video-1');
    expect(entry.state, GobelyVideoCacheState.partial);
    expect(entry.loadedSeconds, 15);
    expect(entry.progress, 1);
  });
}
