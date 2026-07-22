import 'dart:async';

import 'package:flutter/foundation.dart';

import 'gobely_image_cache.dart';

@immutable
class GobelyImageWindowItem {
  const GobelyImageWindowItem({
    required this.postId,
    this.photoUrl,
    this.carouselUrls = const <String>[],
  });

  final String postId;
  final String? photoUrl;
  final List<String> carouselUrls;

  List<String> get currentUrls {
    final photo = photoUrl?.trim();
    if (photo != null && photo.isNotEmpty) return <String>[photo];
    return carouselUrls
        .map((url) => url.trim())
        .where((url) => url.isNotEmpty)
        .toList(growable: false);
  }

  List<String> urlsForAheadOffset(int offset) {
    final values = currentUrls;
    if (values.isEmpty || offset <= 3 || values.length == 1) return values;
    return <String>[values.first];
  }
}

@immutable
class GobelyImageWindowPolicy {
  const GobelyImageWindowPolicy({
    this.previousPosts = 10,
    this.nextPosts = 10,
    this.fullCarouselAheadPosts = 3,
    this.settleDelay = const Duration(milliseconds: 300),
  }) : assert(previousPosts >= 0),
       assert(nextPosts >= 0),
       assert(fullCarouselAheadPosts >= 0);

  final int previousPosts;
  final int nextPosts;
  final int fullCarouselAheadPosts;
  final Duration settleDelay;
}

class GobelyImageWindowCoordinator {
  GobelyImageWindowCoordinator({
    GobelyImageCacheStore? cache,
    this.policy = const GobelyImageWindowPolicy(),
    this.onError,
  }) : _cache = cache ?? GobelyImageCache.shared;

  final GobelyImageCacheStore _cache;
  final GobelyImageWindowPolicy policy;
  final void Function(Object error, StackTrace stackTrace)? onError;

  Timer? _settleTimer;
  Completer<void>? _pendingCompletion;
  Set<String> _pinnedUrls = <String>{};
  int _generation = 0;
  bool _disposed = false;

  Future<void> initialize() => _cache.initialize();

  Future<void> updateWindow({
    required List<GobelyImageWindowItem> items,
    required int currentIndex,
    bool isRapidScrolling = false,
  }) {
    if (_disposed) {
      return Future<void>.error(StateError('The image window is disposed.'));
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
      completion.complete();
      return completion.future;
    }

    _settleTimer = Timer(policy.settleDelay, () {
      unawaited(_applyWindow(items, currentIndex, generation, completion));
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
    final pinned = _pinnedUrls;
    _pinnedUrls = <String>{};
    await _attempt(() => _cache.setPinned(pinned, pinned: false));
  }

  Future<void> _applyWindow(
    List<GobelyImageWindowItem> items,
    int currentIndex,
    int generation,
    Completer<void> completion,
  ) async {
    try {
      if (!_isCurrent(generation)) return;
      final currentUrls = items.isEmpty
          ? const <String>[]
          : items[currentIndex].currentUrls;
      final currentSet = currentUrls.toSet();
      final noLongerPinned = _pinnedUrls.difference(currentSet);
      if (noLongerPinned.isNotEmpty) {
        await _attempt(
          () => _cache.setPinned(noLongerPinned, pinned: false),
        );
      }
      if (!_isCurrent(generation)) return;
      if (currentSet.isNotEmpty) {
        await _attempt(() => _cache.setPinned(currentSet, pinned: true));
      }
      _pinnedUrls = currentSet;

      final desired = <String>{...currentUrls};
      final end = items.isEmpty
          ? 0
          : (currentIndex + policy.nextPosts + 1).clamp(0, items.length);
      for (var index = currentIndex + 1; index < end; index++) {
        final offset = index - currentIndex;
        final item = items[index];
        final values = item.currentUrls;
        if (values.isEmpty) continue;
        if (offset <= policy.fullCarouselAheadPosts || values.length == 1) {
          desired.addAll(values);
        } else {
          desired.add(values.first);
        }
      }
      if (desired.isNotEmpty && _isCurrent(generation)) {
        await _attempt(() => _cache.prefetch(desired));
      }
    } catch (error, stackTrace) {
      onError?.call(error, stackTrace);
    } finally {
      if (!completion.isCompleted) completion.complete();
      if (_generation == generation &&
          identical(_pendingCompletion, completion)) {
        _pendingCompletion = null;
      }
    }
  }

  Future<void> _attempt(Future<void> Function() operation) async {
    try {
      await operation();
    } catch (error, stackTrace) {
      onError?.call(error, stackTrace);
    }
  }

  bool _isCurrent(int generation) => !_disposed && _generation == generation;
}
