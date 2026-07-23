# gobely_media_cache

Native persistent media cache for Gobely's Flutter/FlutterFlow feed.

## Current scope

- iOS HLS segment cache through a local `KTVHTTPCache` proxy shared with
  `AVPlayer`.
- Android HLS segment cache through Media3 `SimpleCache` and a loopback proxy
  shared with the existing `video_player`.
- Gobely-owned `EXTINF` planning that stores complete segments for at least 15
  seconds, or the full asset when it is shorter.
- Best available variant up to 720p, including its multiplexed audio.
- At most two active downloads.
- Persistent metadata, pinning, touch/LRU operations, and 450/500 MB limits.
- Cross-platform persistent feed-image cache with deterministic Bunny 1080px
  WebP URLs, at most two downloads, and independent 135/150 MB LRU limits.
- Flutter `ImageProvider` integration through
  `GobelyImageCache.provider(url)` for photos and carousel images.
- Post-window image policy: current and next three carousels are complete;
  carousel posts four through ten prefetch only their cover; photos prefetch
  through the next ten posts.
- Native `AVPlayerLayer` platform view that reuses the same proxy cache.
- A `playbackUrl` bridge so existing `video_player` widgets can keep their
  controls and lifecycle while reading through the same persistent cache.
- Diagnostic app plus physical-device tests for persistence, playback,
  concurrency, pinning and LRU cleanup.

The package registers native HLS caching on iOS and Android under the same Dart
contract. The Dart image cache also works on both platforms.

## FlutterFlow dependency

```yaml
gobely_media_cache:
  git:
    url: https://github.com/jermartbyte/gobely_media_cache.git
    ref: main
```

Import the package from a Custom Widget or Code File with:

```dart
import 'package:gobely_media_cache/gobely_media_cache.dart';
```

## Validation

Use the Flutter SDK bundled by FlutterFlow:

```sh
flutter analyze
flutter test
cd example
flutter build ios --debug --no-codesign
flutter drive \
  --driver=test_driver/integration_test.dart \
  --target=integration_test/plugin_integration_test.dart \
  -d <ios-device-id> --profile
flutter drive \
  --driver=test_driver/integration_test.dart \
  --target=integration_test/concurrency_lru_integration_test.dart \
  -d <ios-device-id> --profile
flutter drive \
  --driver=test_driver/integration_test.dart \
  --target=integration_test/quota_pressure_integration_test.dart \
  -d <ios-device-id> --profile
flutter drive \
  --driver=test_driver/integration_test.dart \
  --target=integration_test/window_coordinator_integration_test.dart \
  -d <ios-device-id> --profile
flutter drive \
  --driver=test_driver/integration_test.dart \
  --target=integration_test/video_player_bridge_integration_test.dart \
  -d <ios-device-id> --profile
flutter test integration_test/android_media3_integration_test.dart \
  -d <android-device-id>
flutter test integration_test/video_player_bridge_integration_test.dart \
  -d <android-device-id> \
  --dart-define=GOBELY_TEST_VIDEO_D_URL=<authorized-fixture>
flutter test integration_test/concurrency_lru_integration_test.dart \
  -d <android-device-id> \
  --dart-define=GOBELY_TEST_VIDEO_A_URL=<authorized-fixture> \
  --dart-define=GOBELY_TEST_VIDEO_B_URL=<authorized-fixture> \
  --dart-define=GOBELY_TEST_VIDEO_C_URL=<authorized-fixture>
flutter test integration_test/quota_pressure_integration_test.dart \
  -d <android-device-id> \
  --dart-define=GOBELY_TEST_VIDEO_D_URL=<authorized-fixture>
```

Physical integration tests receive authorized Bunny fixtures through private
`GOBELY_TEST_VIDEO_*_URL` dart-defines. Fixture URLs are never committed.
The sustained quota test instead serves deterministic HLS segments from the
iPhone loopback interface, so crossing 500 MB does not consume Bunny traffic.
Production source URLs remain HTTPS-only; plain HTTP is accepted only for
`localhost`, `127.0.0.1`, and `::1` physical QA.
