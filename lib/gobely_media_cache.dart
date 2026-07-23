import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'gobely_image_cache.dart';
import 'gobely_media_cache_platform_interface.dart';

export 'gobely_image_cache.dart';

enum GobelyVideoCacheState {
  missing,
  queued,
  downloading,
  partial,
  complete,
  failed;

  static GobelyVideoCacheState fromWire(String? value) {
    return GobelyVideoCacheState.values.firstWhere(
      (state) => state.name == value,
      orElse: () => GobelyVideoCacheState.missing,
    );
  }
}

enum GobelyCacheNetworkClass {
  wifi,
  cellular,
  lowData,
  offline,
  other;

  static GobelyCacheNetworkClass fromWire(String? value) {
    return GobelyCacheNetworkClass.values.firstWhere(
      (networkClass) => networkClass.name == value,
      orElse: () => GobelyCacheNetworkClass.offline,
    );
  }
}

@immutable
class GobelyVideoCacheEntry {
  const GobelyVideoCacheEntry({
    required this.assetId,
    required this.url,
    required this.state,
    required this.targetSeconds,
    required this.loadedSeconds,
    required this.downloadedBytes,
    required this.isPinned,
    this.expectedSeconds,
    this.localPath,
    this.selectedHeight,
    this.selectedBitrate,
    this.error,
  });

  factory GobelyVideoCacheEntry.fromMap(Map<Object?, Object?> map) {
    T? value<T>(String key) {
      final raw = map[key];
      return raw is T ? raw : null;
    }

    return GobelyVideoCacheEntry(
      assetId: value<String>('assetId') ?? '',
      url: value<String>('url') ?? '',
      state: GobelyVideoCacheState.fromWire(value<String>('state')),
      targetSeconds: (value<num>('targetSeconds') ?? 0).toDouble(),
      loadedSeconds: (value<num>('loadedSeconds') ?? 0).toDouble(),
      expectedSeconds: value<num>('expectedSeconds')?.toDouble(),
      downloadedBytes: (value<num>('downloadedBytes') ?? 0).toInt(),
      localPath: value<String>('localPath'),
      selectedHeight: value<num>('selectedHeight')?.toInt(),
      selectedBitrate: value<num>('selectedBitrate')?.toDouble(),
      isPinned: value<bool>('isPinned') ?? false,
      error: value<String>('error'),
    );
  }

  final String assetId;
  final String url;
  final GobelyVideoCacheState state;
  final double targetSeconds;
  final double loadedSeconds;
  final double? expectedSeconds;
  final int downloadedBytes;
  final String? localPath;
  final int? selectedHeight;
  final double? selectedBitrate;
  final bool isPinned;
  final String? error;

  double get progress {
    if (targetSeconds <= 0) return 0;
    return (loadedSeconds / targetSeconds).clamp(0, 1);
  }
}

@immutable
class GobelyCacheStats {
  const GobelyCacheStats({
    required this.totalBytes,
    required this.softLimitBytes,
    required this.hardLimitBytes,
    required this.activeDownloads,
    required this.queuedDownloads,
    required this.entryCount,
  });

  factory GobelyCacheStats.fromMap(Map<Object?, Object?> map) {
    int number(String key) => (map[key] as num?)?.toInt() ?? 0;

    return GobelyCacheStats(
      totalBytes: number('totalBytes'),
      softLimitBytes: number('softLimitBytes'),
      hardLimitBytes: number('hardLimitBytes'),
      activeDownloads: number('activeDownloads'),
      queuedDownloads: number('queuedDownloads'),
      entryCount: number('entryCount'),
    );
  }

  final int totalBytes;
  final int softLimitBytes;
  final int hardLimitBytes;
  final int activeDownloads;
  final int queuedDownloads;
  final int entryCount;
}

class GobelyMediaCache {
  const GobelyMediaCache();

  Future<void> configure({
    int videoSoftLimitBytes = 450 * 1024 * 1024,
    int videoHardLimitBytes = 500 * 1024 * 1024,
    int maxConcurrentVideoDownloads = 2,
  }) {
    return GobelyMediaCachePlatform.instance.configure(
      videoSoftLimitBytes: videoSoftLimitBytes,
      videoHardLimitBytes: videoHardLimitBytes,
      maxConcurrentVideoDownloads: maxConcurrentVideoDownloads,
    );
  }

  Future<GobelyVideoCacheEntry> prefetchVideo({
    required String assetId,
    required String url,
    double minimumDurationSeconds = 15,
    int preferredHeight = 720,
  }) async {
    final map = await GobelyMediaCachePlatform.instance.prefetchVideo(
      assetId: assetId,
      url: url,
      minimumDurationSeconds: minimumDurationSeconds,
      preferredHeight: preferredHeight,
    );
    return GobelyVideoCacheEntry.fromMap(map);
  }

  Future<GobelyVideoCacheEntry?> status(String assetId) async {
    final map = await GobelyMediaCachePlatform.instance.status(assetId);
    return map == null ? null : GobelyVideoCacheEntry.fromMap(map);
  }

  Future<List<GobelyVideoCacheEntry>> entries() async {
    final values = await GobelyMediaCachePlatform.instance.entries();
    return values.map(GobelyVideoCacheEntry.fromMap).toList(growable: false);
  }

  Future<GobelyCacheStats> stats() async {
    final map = await GobelyMediaCachePlatform.instance.stats();
    return GobelyCacheStats.fromMap(map);
  }

  Future<GobelyCacheNetworkClass> networkClass() async {
    final value = await GobelyMediaCachePlatform.instance.networkClass();
    return GobelyCacheNetworkClass.fromWire(value);
  }

  Future<String> playbackUrl({
    required String assetId,
    required String url,
  }) async {
    final nativeCachePlatform =
        defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android;
    if (kIsWeb || !nativeCachePlatform) return url;
    return GobelyMediaCachePlatform.instance.playbackUrl(
      assetId: assetId,
      url: url,
    );
  }

  Future<void> setPinned(String assetId, {required bool pinned}) {
    return GobelyMediaCachePlatform.instance.setPinned(assetId, pinned: pinned);
  }

  Future<void> touch(String assetId) {
    return GobelyMediaCachePlatform.instance.touch(assetId);
  }

  Future<void> remove(String assetId) {
    return GobelyMediaCachePlatform.instance.remove(assetId);
  }

  Future<void> prune() {
    return GobelyMediaCachePlatform.instance.prune();
  }
}

@immutable
class GobelyMediaWindowItem {
  const GobelyMediaWindowItem({
    required this.postId,
    this.videoUrl,
    this.photoUrl,
    this.carouselUrls = const <String>[],
    String? videoAssetId,
  }) : videoAssetId = videoAssetId ?? 'post:$postId';

  final String postId;
  final String? videoUrl;
  final String? photoUrl;
  final List<String> carouselUrls;
  final String videoAssetId;

  bool get hasVideo => videoUrl != null && videoUrl!.isNotEmpty;

  bool get hasPhoto => photoUrl != null && photoUrl!.isNotEmpty;

  bool get hasCarousel => carouselUrls.any((url) => url.trim().isNotEmpty);

  List<String> get currentImageUrls {
    if (hasPhoto) return <String>[photoUrl!.trim()];
    if (hasCarousel) {
      return carouselUrls
          .map((url) => url.trim())
          .where((url) => url.isNotEmpty)
          .toList(growable: false);
    }
    return const <String>[];
  }

  List<String> imageUrlsForAheadOffset(int offset) {
    if (offset <= 0) return currentImageUrls;
    if (hasPhoto) return <String>[photoUrl!.trim()];
    if (!hasCarousel) return const <String>[];
    final values = currentImageUrls;
    return offset <= 3 ? values : <String>[values.first];
  }
}

@immutable
class GobelyMediaWindowPolicy {
  const GobelyMediaWindowPolicy({
    this.previousPosts = 10,
    this.nextPostsOnWifi = 10,
    this.nextPostsOnCellular = 3,
    this.minimumVideoSeconds = 15,
    this.preferredVideoHeight = 720,
    this.settleDelay = const Duration(milliseconds: 300),
  }) : assert(previousPosts >= 0),
       assert(nextPostsOnWifi >= 0),
       assert(nextPostsOnCellular >= 0),
       assert(minimumVideoSeconds > 0),
       assert(preferredVideoHeight > 0);

  final int previousPosts;
  final int nextPostsOnWifi;
  final int nextPostsOnCellular;
  final double minimumVideoSeconds;
  final int preferredVideoHeight;
  final Duration settleDelay;

  int nextPostsFor(GobelyCacheNetworkClass networkClass) {
    return switch (networkClass) {
      GobelyCacheNetworkClass.wifi ||
      GobelyCacheNetworkClass.other => nextPostsOnWifi,
      GobelyCacheNetworkClass.cellular => nextPostsOnCellular,
      GobelyCacheNetworkClass.lowData || GobelyCacheNetworkClass.offline => 0,
    };
  }
}

class GobelyMediaWindowCoordinator {
  GobelyMediaWindowCoordinator({
    GobelyMediaCache cache = const GobelyMediaCache(),
    GobelyImageCacheStore? imageCache,
    this.policy = const GobelyMediaWindowPolicy(),
    this.enableVideoCache = true,
    this.onError,
  }) : _cache = cache,
       _imageCache = imageCache ?? GobelyImageCache.shared;

  final GobelyMediaCache _cache;
  final GobelyImageCacheStore _imageCache;
  final GobelyMediaWindowPolicy policy;
  final bool enableVideoCache;
  final void Function(Object error, StackTrace stackTrace)? onError;

  final Set<String> _managedAssetIds = <String>{};
  Timer? _settleTimer;
  Completer<void>? _pendingCompletion;
  String? _pinnedAssetId;
  Set<String> _pinnedImageUrls = <String>{};
  int _generation = 0;
  bool _disposed = false;

  Future<void> initialize() async {
    await _imageCache.initialize();
    if (enableVideoCache) await _cache.configure();
  }

  Future<void> updateWindow({
    required List<GobelyMediaWindowItem> items,
    required int currentIndex,
    bool isRapidScrolling = false,
    GobelyCacheNetworkClass? networkClass,
  }) {
    if (_disposed) {
      return Future<void>.error(StateError('The media window is disposed.'));
    }
    if (items.isNotEmpty &&
        (currentIndex < 0 || currentIndex >= items.length)) {
      return Future<void>.error(
        RangeError.index(currentIndex, items, 'currentIndex'),
      );
    }

    _generation++;
    final generation = _generation;
    _settleTimer?.cancel();
    _pendingCompletion?.complete();
    final completion = Completer<void>();
    _pendingCompletion = completion;

    if (isRapidScrolling) {
      _runUpdate(
        generation: generation,
        completion: completion,
        operation: () => _cancelActiveSpeculation(
          currentAssetId: _assetIdAt(items, currentIndex),
          generation: generation,
        ),
      );
      return completion.future;
    }

    _settleTimer = Timer(policy.settleDelay, () {
      _runUpdate(
        generation: generation,
        completion: completion,
        operation: () => _applyWindow(
          items: items,
          currentIndex: currentIndex,
          explicitNetworkClass: networkClass,
          generation: generation,
        ),
      );
    });
    return completion.future;
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    _settleTimer?.cancel();
    _pendingCompletion?.complete();
    _pendingCompletion = null;
    final pinned = _pinnedAssetId;
    _pinnedAssetId = null;
    if (pinned != null) {
      await _attempt(() => _cache.setPinned(pinned, pinned: false));
    }
    final pinnedImages = _pinnedImageUrls;
    _pinnedImageUrls = <String>{};
    await _attempt(() => _imageCache.setPinned(pinnedImages, pinned: false));
  }

  void _runUpdate({
    required int generation,
    required Completer<void> completion,
    required Future<void> Function() operation,
  }) {
    unawaited(() async {
      try {
        await operation();
      } catch (error, stackTrace) {
        onError?.call(error, stackTrace);
      } finally {
        if (!completion.isCompleted) completion.complete();
        if (_generation == generation &&
            identical(_pendingCompletion, completion)) {
          _pendingCompletion = null;
        }
      }
    }());
  }

  Future<void> _applyWindow({
    required List<GobelyMediaWindowItem> items,
    required int currentIndex,
    required GobelyCacheNetworkClass? explicitNetworkClass,
    required int generation,
  }) async {
    if (!_isCurrent(generation)) return;
    final networkClass =
        explicitNetworkClass ??
        (enableVideoCache
            ? await _resolveNetworkClass()
            : GobelyCacheNetworkClass.wifi);
    if (!_isCurrent(generation)) return;

    final entries = enableVideoCache
        ? await _cache.entries()
        : const <GobelyVideoCacheEntry>[];
    if (!_isCurrent(generation)) return;
    final entriesById = <String, GobelyVideoCacheEntry>{
      for (final entry in entries) entry.assetId: entry,
    };
    final visibleAssetIds = items
        .where((item) => item.hasVideo)
        .map((item) => item.videoAssetId)
        .toSet();
    _managedAssetIds.addAll(entriesById.keys.where(visibleAssetIds.contains));

    final currentItem = items.isEmpty ? null : items[currentIndex];
    final currentAssetId = currentItem?.hasVideo == true
        ? currentItem!.videoAssetId
        : null;
    if (enableVideoCache) {
      await _movePin(currentAssetId, generation: generation);
    }
    if (!_isCurrent(generation)) return;

    await _applyImageWindow(
      items: items,
      currentIndex: currentIndex,
      generation: generation,
    );
    if (!_isCurrent(generation)) return;

    final aheadCount = policy.nextPostsFor(networkClass);
    final retentionStart = items.isEmpty
        ? 0
        : (currentIndex - policy.previousPosts).clamp(0, items.length);
    final retentionEnd = items.isEmpty
        ? 0
        : (currentIndex + policy.nextPostsOnWifi + 1).clamp(0, items.length);
    final retainedAssetIds = items
        .sublist(retentionStart, retentionEnd)
        .where((item) => item.hasVideo)
        .map((item) => item.videoAssetId)
        .toSet();
    final desiredEnd = items.isEmpty
        ? 0
        : (currentIndex + aheadCount + 1).clamp(0, items.length);
    final desiredAhead = items.isEmpty
        ? const <GobelyMediaWindowItem>[]
        : items
              .sublist((currentIndex + 1).clamp(0, items.length), desiredEnd)
              .where((item) => item.hasVideo)
              .toList(growable: false);
    final desiredAssetIds = desiredAhead
        .map((item) => item.videoAssetId)
        .toSet();
    if (currentAssetId != null) desiredAssetIds.add(currentAssetId);

    for (final assetId
        in enableVideoCache
            ? _managedAssetIds.toList(growable: false)
            : const <String>[]) {
      if (!_isCurrent(generation)) return;
      final entry = entriesById[assetId];
      final outsideWindow = !retainedAssetIds.contains(assetId);
      final activeButNotDesired =
          entry != null &&
          (entry.state == GobelyVideoCacheState.queued ||
              entry.state == GobelyVideoCacheState.downloading) &&
          !desiredAssetIds.contains(assetId);
      if (outsideWindow || activeButNotDesired) {
        await _attempt(() => _cache.remove(assetId));
        _managedAssetIds.remove(assetId);
        entriesById.remove(assetId);
      }
    }

    if (enableVideoCache && currentItem?.hasVideo == true) {
      await _ensureVideo(currentItem!, entriesById, generation: generation);
      if (!_isCurrent(generation)) return;
      await _attempt(
        () => _cache.setPinned(currentItem.videoAssetId, pinned: true),
      );
      await _attempt(() => _cache.touch(currentItem.videoAssetId));
      _pinnedAssetId = currentItem.videoAssetId;
    }

    for (final item
        in enableVideoCache ? desiredAhead : const <GobelyMediaWindowItem>[]) {
      if (!_isCurrent(generation)) return;
      await _ensureVideo(item, entriesById, generation: generation);
    }
  }

  Future<void> _applyImageWindow({
    required List<GobelyMediaWindowItem> items,
    required int currentIndex,
    required int generation,
  }) async {
    final currentUrls = items.isEmpty
        ? const <String>[]
        : items[currentIndex].currentImageUrls;
    final previousPinned = _pinnedImageUrls;
    final currentSet = currentUrls.toSet();
    final noLongerPinned = previousPinned.difference(currentSet);
    if (noLongerPinned.isNotEmpty) {
      await _attempt(
        () => _imageCache.setPinned(noLongerPinned, pinned: false),
      );
    }
    if (!_isCurrent(generation)) return;
    if (currentSet.isNotEmpty) {
      await _attempt(() => _imageCache.setPinned(currentSet, pinned: true));
    }
    _pinnedImageUrls = currentSet;

    final desired = <String>{...currentUrls};
    final end = (currentIndex + policy.nextPostsOnWifi + 1).clamp(
      0,
      items.length,
    );
    for (var index = currentIndex + 1; index < end; index++) {
      final offset = index - currentIndex;
      desired.addAll(items[index].imageUrlsForAheadOffset(offset));
    }
    if (desired.isEmpty || !_isCurrent(generation)) return;
    await _attempt(() => _imageCache.prefetch(desired));
  }

  Future<void> _ensureVideo(
    GobelyMediaWindowItem item,
    Map<String, GobelyVideoCacheEntry> entriesById, {
    required int generation,
  }) async {
    if (!_isCurrent(generation) || !item.hasVideo) return;
    final existing = entriesById[item.videoAssetId];
    if (existing != null &&
        existing.state != GobelyVideoCacheState.failed &&
        existing.state != GobelyVideoCacheState.missing) {
      _managedAssetIds.add(item.videoAssetId);
      return;
    }
    final entry = await _cache.prefetchVideo(
      assetId: item.videoAssetId,
      url: item.videoUrl!,
      minimumDurationSeconds: policy.minimumVideoSeconds,
      preferredHeight: policy.preferredVideoHeight,
    );
    entriesById[item.videoAssetId] = entry;
    _managedAssetIds.add(item.videoAssetId);
  }

  Future<void> _movePin(String? assetId, {required int generation}) async {
    final previous = _pinnedAssetId;
    if (previous == assetId) return;
    if (previous != null) {
      await _attempt(() => _cache.setPinned(previous, pinned: false));
    }
    if (!_isCurrent(generation)) return;
    _pinnedAssetId = assetId;
  }

  Future<void> _cancelActiveSpeculation({
    required String? currentAssetId,
    required int generation,
  }) async {
    if (!enableVideoCache) return;
    final entries = await _cache.entries();
    for (final entry in entries) {
      if (!_isCurrent(generation)) return;
      final isActive =
          entry.state == GobelyVideoCacheState.queued ||
          entry.state == GobelyVideoCacheState.downloading;
      if (_managedAssetIds.contains(entry.assetId) &&
          entry.assetId != currentAssetId &&
          isActive) {
        await _attempt(() => _cache.remove(entry.assetId));
        _managedAssetIds.remove(entry.assetId);
      }
    }
  }

  Future<GobelyCacheNetworkClass> _resolveNetworkClass() async {
    try {
      return await _cache.networkClass();
    } catch (error, stackTrace) {
      onError?.call(error, stackTrace);
      return GobelyCacheNetworkClass.offline;
    }
  }

  Future<void> _attempt(Future<void> Function() operation) async {
    try {
      await operation();
    } catch (error, stackTrace) {
      onError?.call(error, stackTrace);
    }
  }

  String? _assetIdAt(List<GobelyMediaWindowItem> items, int currentIndex) {
    if (items.isEmpty || currentIndex < 0 || currentIndex >= items.length) {
      return null;
    }
    final item = items[currentIndex];
    return item.hasVideo ? item.videoAssetId : null;
  }

  bool _isCurrent(int generation) => !_disposed && _generation == generation;
}

class GobelyCachedVideoView extends StatefulWidget {
  const GobelyCachedVideoView({
    super.key,
    required this.assetId,
    required this.url,
    this.isPlaying = true,
    this.isMuted = false,
    this.isLooping = true,
  });

  final String assetId;
  final String url;
  final bool isPlaying;
  final bool isMuted;
  final bool isLooping;

  @override
  State<GobelyCachedVideoView> createState() => _GobelyCachedVideoViewState();
}

class _GobelyCachedVideoViewState extends State<GobelyCachedVideoView> {
  MethodChannel? _channel;

  @override
  void didUpdateWidget(GobelyCachedVideoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final channel = _channel;
    if (channel == null) return;

    if (oldWidget.isPlaying != widget.isPlaying) {
      channel.invokeMethod<void>('setPlaying', widget.isPlaying);
    }
    if (oldWidget.isMuted != widget.isMuted) {
      channel.invokeMethod<void>('setMuted', widget.isMuted);
    }
    if (oldWidget.isLooping != widget.isLooping) {
      channel.invokeMethod<void>('setLooping', widget.isLooping);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return const ColoredBox(
        color: Colors.black,
        child: Center(
          child: Text(
            'La prueba nativa esta disponible en iOS.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white70),
          ),
        ),
      );
    }

    return UiKitView(
      viewType: 'com.gobely.media_cache/player',
      creationParamsCodec: const StandardMessageCodec(),
      creationParams: <String, Object>{
        'assetId': widget.assetId,
        'url': widget.url,
        'isPlaying': widget.isPlaying,
        'isMuted': widget.isMuted,
        'isLooping': widget.isLooping,
      },
      onPlatformViewCreated: (viewId) {
        _channel = MethodChannel('com.gobely.media_cache/player/$viewId');
      },
    );
  }
}
