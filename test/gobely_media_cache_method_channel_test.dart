import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gobely_media_cache/gobely_media_cache_method_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.gobely.media_cache');
  final platform = MethodChannelGobelyMediaCache();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'stats') {
            return <String, Object>{
              'totalBytes': 10,
              'softLimitBytes': 20,
              'hardLimitBytes': 30,
              'activeDownloads': 1,
              'queuedDownloads': 2,
              'entryCount': 3,
            };
          }
          if (call.method == 'networkClass') return 'lowData';
          if (call.method == 'playbackUrl') {
            return 'http://127.0.0.1:1234/proxy.m3u8';
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('stats uses the Gobely method channel', () async {
    final stats = await platform.stats();
    expect(stats['totalBytes'], 10);
    expect(stats['entryCount'], 3);
  });

  test('networkClass uses the Gobely method channel', () async {
    expect(await platform.networkClass(), 'lowData');
  });

  test('playbackUrl uses the Gobely method channel', () async {
    expect(
      await platform.playbackUrl(
        assetId: 'video-1',
        url: 'https://example.com/playlist.m3u8',
      ),
      'http://127.0.0.1:1234/proxy.m3u8',
    );
  });
}
