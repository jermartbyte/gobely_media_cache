import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gobely_image_cache/gobely_image_cache.dart';

void main() {
  test('builds a deterministic Bunny feed derivative URL', () {
    final cache = GobelyImageCache();

    final canonical = Uri.parse(
      cache.canonicalUrl(
        'https://gobely-assets.b-cdn.net/posts/photo.jpg'
        '?token=asset-v2&width=320&quality=40#preview',
      ),
    );

    expect(canonical.fragment, isEmpty);
    expect(canonical.queryParameters, <String, String>{
      'format': 'webp',
      'quality': '85',
      'token': 'asset-v2',
      'upscaling': 'off',
      'width': '1080',
    });
  });

  test('reuses a persisted WebP after recreating the cache', () async {
    final temporaryDirectory = await Directory.systemTemp.createTemp(
      'gobely-image-cache-test-',
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      await server.close(force: true);
      await temporaryDirectory.delete(recursive: true);
    });
    server.listen((request) async {
      request.response.headers.contentType = ContentType('image', 'webp');
      request.response.add(<int>[82, 73, 70, 70, 1, 2, 3, 4]);
      await request.response.close();
    });
    final sourceUrl =
        'http://${server.address.address}:${server.port}/feed-image.webp';

    final firstCache = GobelyImageCache(
      rootDirectoryPath: temporaryDirectory.path,
    );
    final downloaded = await firstCache.load(sourceUrl);
    expect(downloaded.persisted, isTrue);
    expect(downloaded.fromDisk, isFalse);

    final secondCache = GobelyImageCache(
      rootDirectoryPath: temporaryDirectory.path,
    );
    final restored = await secondCache.cached(sourceUrl);
    expect(restored, isNotNull);
    expect(restored!.fromDisk, isTrue);
    expect(restored.persisted, isTrue);
    expect(restored.bytes, downloaded.bytes);
    expect((await secondCache.stats()).entryCount, 1);
  });

  test(
    'does not prefetch originals and enables itself after WebP appears',
    () async {
      final temporaryDirectory = await Directory.systemTemp.createTemp(
        'gobely-image-cache-probe-test-',
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var servesWebp = false;
      var requestCount = 0;
      addTearDown(() async {
        await server.close(force: true);
        await temporaryDirectory.delete(recursive: true);
      });
      server.listen((request) async {
        requestCount++;
        request.response.headers.contentType = servesWebp
            ? ContentType('image', 'webp')
            : ContentType('image', 'jpeg');
        request.response.add(<int>[82, 73, 70, 70, requestCount]);
        await request.response.close();
      });
      String url(String name) =>
          'http://${server.address.address}:${server.port}/$name';
      final cache = GobelyImageCache(
        rootDirectoryPath: temporaryDirectory.path,
      );

      await cache.prefetch(<String>[url('probe.jpg'), url('next.jpg')]);
      expect(requestCount, 1);
      expect((await cache.stats()).entryCount, 0);

      await cache.prefetch(<String>[url('another.jpg')]);
      expect(requestCount, 1);

      servesWebp = true;
      final visible = await cache.load(url('visible.webp'));
      expect(visible.contentType, 'image/webp');
      expect(visible.persisted, isTrue);

      await cache.prefetch(<String>[url('ahead-1.webp'), url('ahead-2.webp')]);
      expect(requestCount, 4);
      expect((await cache.stats()).entryCount, 3);
    },
  );
}
