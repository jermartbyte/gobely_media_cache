# gobely_media_cache

Native persistent media cache for Gobely's Flutter/FlutterFlow feed.

## Current scope

- iOS HLS segment cache through a local `KTVHTTPCache` proxy shared with
  `AVPlayer`.
- Gobely-owned `EXTINF` planning that stores complete segments for at least 15
  seconds, or the full asset when it is shorter.
- Best available variant up to 720p, including its multiplexed audio.
- At most two active downloads.
- Persistent metadata, pinning, touch/LRU operations, and 450/500 MB limits.
- Native `AVPlayerLayer` platform view that reuses the same proxy cache.
- A `playbackUrl` bridge so existing `video_player` widgets can keep their
  controls and lifecycle while reading through the same persistent cache.
- Diagnostic app plus physical-device tests for persistence, playback,
  concurrency, pinning and LRU cleanup.

The package currently registers native code only on iOS. Android must be
implemented with Media3 behind the same Dart contract before Android caching is
enabled; ordinary remote playback remains outside this plugin meanwhile.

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
  --target=integration_test/window_coordinator_integration_test.dart \
  -d <ios-device-id> --profile
flutter drive \
  --driver=test_driver/integration_test.dart \
  --target=integration_test/video_player_bridge_integration_test.dart \
  -d <ios-device-id> --profile
```

Physical integration tests receive authorized Bunny fixtures through private
`GOBELY_TEST_VIDEO_*_URL` dart-defines. Fixture URLs are never committed.
