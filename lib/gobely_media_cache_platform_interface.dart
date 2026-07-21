import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'gobely_media_cache_method_channel.dart';

abstract class GobelyMediaCachePlatform extends PlatformInterface {
  GobelyMediaCachePlatform() : super(token: _token);

  static final Object _token = Object();
  static GobelyMediaCachePlatform _instance = MethodChannelGobelyMediaCache();

  static GobelyMediaCachePlatform get instance => _instance;

  static set instance(GobelyMediaCachePlatform instance) {
    PlatformInterface.verifyToken(instance, _token);
    _instance = instance;
  }

  Future<void> configure({
    required int videoSoftLimitBytes,
    required int videoHardLimitBytes,
    required int maxConcurrentVideoDownloads,
  }) {
    throw UnimplementedError('configure() has not been implemented.');
  }

  Future<Map<Object?, Object?>> prefetchVideo({
    required String assetId,
    required String url,
    required double minimumDurationSeconds,
    required int preferredHeight,
  }) {
    throw UnimplementedError('prefetchVideo() has not been implemented.');
  }

  Future<Map<Object?, Object?>?> status(String assetId) {
    throw UnimplementedError('status() has not been implemented.');
  }

  Future<List<Map<Object?, Object?>>> entries() {
    throw UnimplementedError('entries() has not been implemented.');
  }

  Future<Map<Object?, Object?>> stats() {
    throw UnimplementedError('stats() has not been implemented.');
  }

  Future<String> networkClass() {
    throw UnimplementedError('networkClass() has not been implemented.');
  }

  Future<String> playbackUrl({required String assetId, required String url}) {
    throw UnimplementedError('playbackUrl() has not been implemented.');
  }

  Future<void> setPinned(String assetId, {required bool pinned}) {
    throw UnimplementedError('setPinned() has not been implemented.');
  }

  Future<void> touch(String assetId) {
    throw UnimplementedError('touch() has not been implemented.');
  }

  Future<void> remove(String assetId) {
    throw UnimplementedError('remove() has not been implemented.');
  }

  Future<void> prune() {
    throw UnimplementedError('prune() has not been implemented.');
  }
}
