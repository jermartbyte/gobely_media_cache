import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'gobely_media_cache_platform_interface.dart';

class MethodChannelGobelyMediaCache extends GobelyMediaCachePlatform {
  @visibleForTesting
  final methodChannel = const MethodChannel('com.gobely.media_cache');

  @override
  Future<void> configure({
    required int videoSoftLimitBytes,
    required int videoHardLimitBytes,
    required int maxConcurrentVideoDownloads,
  }) {
    return methodChannel.invokeMethod<void>('configure', <String, Object>{
      'videoSoftLimitBytes': videoSoftLimitBytes,
      'videoHardLimitBytes': videoHardLimitBytes,
      'maxConcurrentVideoDownloads': maxConcurrentVideoDownloads,
    });
  }

  @override
  Future<Map<Object?, Object?>> prefetchVideo({
    required String assetId,
    required String url,
    required double minimumDurationSeconds,
    required int preferredHeight,
  }) async {
    final result = await methodChannel
        .invokeMapMethod<Object?, Object?>('prefetchVideo', <String, Object>{
          'assetId': assetId,
          'url': url,
          'minimumDurationSeconds': minimumDurationSeconds,
          'preferredHeight': preferredHeight,
        });
    return result ?? <Object?, Object?>{};
  }

  @override
  Future<Map<Object?, Object?>?> status(String assetId) {
    return methodChannel.invokeMapMethod<Object?, Object?>(
      'status',
      <String, Object>{'assetId': assetId},
    );
  }

  @override
  Future<List<Map<Object?, Object?>>> entries() async {
    final values = await methodChannel.invokeListMethod<Object?>('entries');
    return (values ?? const <Object?>[])
        .whereType<Map<Object?, Object?>>()
        .toList(growable: false);
  }

  @override
  Future<Map<Object?, Object?>> stats() async {
    final result = await methodChannel.invokeMapMethod<Object?, Object?>(
      'stats',
    );
    return result ?? <Object?, Object?>{};
  }

  @override
  Future<String> networkClass() async {
    return await methodChannel.invokeMethod<String>('networkClass') ??
        'offline';
  }

  @override
  Future<String> playbackUrl({
    required String assetId,
    required String url,
  }) async {
    return await methodChannel.invokeMethod<String>('playbackUrl', {
          'assetId': assetId,
          'url': url,
        }) ??
        url;
  }

  @override
  Future<void> setPinned(String assetId, {required bool pinned}) {
    return methodChannel.invokeMethod<void>('setPinned', <String, Object>{
      'assetId': assetId,
      'pinned': pinned,
    });
  }

  @override
  Future<void> touch(String assetId) {
    return methodChannel.invokeMethod<void>('touch', <String, Object>{
      'assetId': assetId,
    });
  }

  @override
  Future<void> remove(String assetId) {
    return methodChannel.invokeMethod<void>('remove', <String, Object>{
      'assetId': assetId,
    });
  }

  @override
  Future<void> prune() {
    return methodChannel.invokeMethod<void>('prune');
  }
}
