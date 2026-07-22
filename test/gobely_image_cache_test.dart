import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gobely_media_cache/gobely_image_cache.dart';

void main() {
  test('canonical Bunny URL is deterministic and limited to feed size', () {
    final cache = GobelyImageCache();

    expect(
      cache.canonicalUrl(
        'https://gobely-assets.b-cdn.net/posts/example.jpg?width=400&quality=10',
      ),
      'https://gobely-assets.b-cdn.net/posts/example.jpg?format=webp&quality=85&upscaling=off&width=1080',
    );
    expect(
      cache.canonicalUrl('https://example.com/photo.jpg'),
      'https://example.com/photo.jpg',
    );
  });

  test('image provider keys share the canonical cached asset', () async {
    final cache = GobelyImageCache();
    final first = GobelyCachedImageProvider(
      'https://gobely-assets.b-cdn.net/posts/example.jpg?width=400',
      cache: cache,
    );
    final second = GobelyCachedImageProvider(
      'https://gobely-assets.b-cdn.net/posts/example.jpg?quality=20',
      cache: cache,
    );

    expect(first, second);
    expect(
      (await first.obtainKey(const ImageConfiguration())).url,
      'https://gobely-assets.b-cdn.net/posts/example.jpg?format=webp&quality=85&upscaling=off&width=1080',
    );
  });

  group('persistent image cache', () {
    late Directory temporaryDirectory;
    late HttpServer server;
    var requestCount = 0;
    var activeRequests = 0;
    var maximumActiveRequests = 0;

    setUp(() async {
      temporaryDirectory = await Directory.systemTemp.createTemp(
        'gobely-image-cache-test-',
      );
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      requestCount = 0;
      activeRequests = 0;
      maximumActiveRequests = 0;
      unawaited(
        server.forEach((request) async {
          requestCount++;
          activeRequests++;
          maximumActiveRequests = maximumActiveRequests < activeRequests
              ? activeRequests
              : maximumActiveRequests;
          if (request.uri.path.startsWith('/slow/')) {
            await Future<void>.delayed(const Duration(milliseconds: 40));
          }
          final size =
              int.tryParse(request.uri.queryParameters['bytes'] ?? '') ?? 64;
          request.response.headers.contentType = ContentType('image', 'webp');
          request.response.add(Uint8List(size));
          await request.response.close();
          activeRequests--;
        }),
      );
    });

    tearDown(() async {
      await server.close(force: true);
      await temporaryDirectory.delete(recursive: true);
    });

    String url(String path, {int bytes = 64}) {
      return 'http://${server.address.host}:${server.port}/$path?bytes=$bytes';
    }

    test('second load reuses the persisted file', () async {
      final cache = GobelyImageCache(
        rootDirectoryPath: temporaryDirectory.path,
        softLimitBytes: 1024,
        hardLimitBytes: 2048,
      );
      final sourceUrl = url('one.webp');

      final first = await cache.load(sourceUrl);
      final second = await cache.load(sourceUrl);

      expect(first.fromDisk, isFalse);
      expect(first.persisted, isTrue);
      expect(second.fromDisk, isTrue);
      expect(requestCount, 1);
    });

    test(
      'LRU evicts to the soft limit before reaching the hard limit',
      () async {
        final cache = GobelyImageCache(
          rootDirectoryPath: temporaryDirectory.path,
          softLimitBytes: 100,
          hardLimitBytes: 120,
        );
        final firstUrl = url('first.webp', bytes: 60);
        final secondUrl = url('second.webp', bytes: 60);

        await cache.load(firstUrl);
        await Future<void>.delayed(const Duration(milliseconds: 2));
        await cache.load(secondUrl);
        final stats = await cache.stats();

        expect(stats.totalBytes, 60);
        expect(stats.entryCount, 1);
        expect(await cache.cached(firstUrl), isNull);
        expect(await cache.cached(secondUrl), isNotNull);
      },
    );

    test('prefetch never exceeds two simultaneous downloads', () async {
      final cache = GobelyImageCache(
        rootDirectoryPath: temporaryDirectory.path,
        softLimitBytes: 4096,
        hardLimitBytes: 8192,
        maxConcurrentDownloads: 2,
      );

      await cache.prefetch(
        List<String>.generate(6, (index) => url('slow/$index.webp')),
      );

      expect(maximumActiveRequests, 2);
      expect(requestCount, 6);
    });

    test('non-WebP responses are usable but never persisted', () async {
      await server.close(force: true);
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      unawaited(
        server.forEach((request) async {
          requestCount++;
          request.response.headers.contentType = ContentType('image', 'jpeg');
          request.response.add(Uint8List(64));
          await request.response.close();
        }),
      );
      final cache = GobelyImageCache(
        rootDirectoryPath: temporaryDirectory.path,
        softLimitBytes: 1024,
        hardLimitBytes: 2048,
      );
      final sourceUrl = url('original.jpg');

      final payload = await cache.load(sourceUrl);

      expect(payload.persisted, isFalse);
      expect(await cache.cached(sourceUrl), isNull);
    });
  });
}
