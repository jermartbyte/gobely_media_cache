## 0.3.0

- Add persistent Android HLS caching with Media3 `SimpleCache`.
- Add a loopback HLS proxy shared by prefetch and the existing `video_player`.
- Match the iOS 15-second, best-variant-up-to-720p, two-download and 450/500 MB
  LRU policy.
- Persist Android cache metadata, pinning and network classification.
- Validate Android playback, cache reuse, concurrency, LRU and sustained quota
  pressure on an Android 16 API 36 emulator.

## 0.2.0

- Add deterministic physical iOS quota pressure coverage using loopback HLS.
- Verify 450/500 MiB cleanup while a pinned `video_player` remains active.
- Add a separate persistent 135/150 MB image cache for iOS and Android.
- Add deterministic 1080px WebP feed URLs, two-download concurrency, and the
  approved current/next-3/next-10 photo and carousel prefetch policy.
- Add a Flutter `ImageProvider` backed by the persistent image cache.
- Keep `path_provider` compatible with FlutterFlow's 2.1.4 constraint.

## 0.1.0

- Add persistent iOS HLS segment caching through KTVHTTPCache.
- Add a post-based media window coordinator and network-aware prefetch policy.
- Add LRU limits, pinning, concurrency control, and persistent metadata.
- Add a local playback URL bridge for existing `video_player` widgets.
