import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'gobely_image_cache_types.dart';

GobelyImageCacheBackend createGobelyImageCacheBackend({
  required int softLimitBytes,
  required int hardLimitBytes,
  required int maxConcurrentDownloads,
  required int maximumResponseBytes,
  required bool requireWebpForPersistence,
  String? rootDirectoryPath,
}) {
  return _IoGobelyImageCacheBackend(
    softLimitBytes: softLimitBytes,
    hardLimitBytes: hardLimitBytes,
    maxConcurrentDownloads: maxConcurrentDownloads,
    maximumResponseBytes: maximumResponseBytes,
    requireWebpForPersistence: requireWebpForPersistence,
    rootDirectoryPath: rootDirectoryPath,
  );
}

class _IoGobelyImageCacheBackend implements GobelyImageCacheBackend {
  _IoGobelyImageCacheBackend({
    required this.softLimitBytes,
    required this.hardLimitBytes,
    required int maxConcurrentDownloads,
    required this.maximumResponseBytes,
    required this.requireWebpForPersistence,
    required this.rootDirectoryPath,
  }) : _downloadGate = _AsyncGate(maxConcurrentDownloads);

  static const _indexVersion = 1;
  static const _indexFileName = 'index.json';

  final int softLimitBytes;
  final int hardLimitBytes;
  final int maximumResponseBytes;
  final bool requireWebpForPersistence;
  final String? rootDirectoryPath;
  final _AsyncGate _downloadGate;

  final Map<String, _ImageEntry> _entries = <String, _ImageEntry>{};
  final Map<String, Future<GobelyImageCachePayload>> _inflight =
      <String, Future<GobelyImageCachePayload>>{};
  final Set<String> _pinnedUrls = <String>{};

  Future<void>? _initialization;
  Future<void> _lock = Future<void>.value();
  late Directory _rootDirectory;
  late File _indexFile;

  @override
  Future<void> initialize() => _initialization ??= _initialize();

  Future<void> _initialize() async {
    final baseDirectory = rootDirectoryPath == null
        ? await getApplicationCacheDirectory()
        : Directory(rootDirectoryPath!);
    _rootDirectory = Directory('${baseDirectory.path}/gobely_image_cache');
    await _rootDirectory.create(recursive: true);
    _indexFile = File('${_rootDirectory.path}/$_indexFileName');

    if (await _indexFile.exists()) {
      try {
        final decoded = jsonDecode(await _indexFile.readAsString());
        if (decoded is Map<String, dynamic> &&
            decoded['version'] == _indexVersion &&
            decoded['entries'] is List<dynamic>) {
          for (final raw in decoded['entries'] as List<dynamic>) {
            if (raw is! Map<String, dynamic>) continue;
            final entry = _ImageEntry.fromJson(raw);
            if (entry.canonicalUrl.isNotEmpty && entry.fileName.isNotEmpty) {
              _entries[entry.canonicalUrl] = entry;
            }
          }
        }
      } catch (_) {
        _entries.clear();
      }
    }

    var changed = false;
    for (final entry in _entries.values.toList(growable: false)) {
      final file = _fileFor(entry.fileName);
      if (!await file.exists()) {
        _entries.remove(entry.canonicalUrl);
        changed = true;
        continue;
      }
      final actualBytes = await file.length();
      if (actualBytes != entry.byteLength) {
        _entries[entry.canonicalUrl] = entry.copyWith(byteLength: actualBytes);
        changed = true;
      }
    }

    await for (final entity in _rootDirectory.list()) {
      if (entity is File && entity.path.endsWith('.tmp')) {
        await entity.delete().catchError((_) => entity);
      }
    }
    if (changed) await _saveIndex();
    await _synchronized(() async {
      await _evictUntilFits(0);
      await _saveIndex();
    });
  }

  @override
  Future<GobelyImageCachePayload?> cached(String canonicalUrl) async {
    await initialize();
    final entry = await _synchronized(() async {
      final current = _entries[canonicalUrl];
      if (current == null) return null;
      final file = _fileFor(current.fileName);
      if (!await file.exists()) {
        _entries.remove(canonicalUrl);
        await _saveIndex();
        return null;
      }
      final touched = current.copyWith(
        lastAccessedMilliseconds: DateTime.now().millisecondsSinceEpoch,
      );
      _entries[canonicalUrl] = touched;
      await _saveIndex();
      return touched;
    });
    if (entry == null) return null;

    return GobelyImageCachePayload(
      bytes: await _fileFor(entry.fileName).readAsBytes(),
      canonicalUrl: canonicalUrl,
      contentType: 'image/webp',
      fromDisk: true,
      persisted: true,
    );
  }

  @override
  Future<GobelyImageCachePayload> load(String canonicalUrl) async {
    final diskValue = await cached(canonicalUrl);
    if (diskValue != null) return diskValue;

    final existing = _inflight[canonicalUrl];
    if (existing != null) return existing;

    final operation = _downloadGate.run(() => _download(canonicalUrl));
    _inflight[canonicalUrl] = operation;
    return operation.whenComplete(() => _inflight.remove(canonicalUrl));
  }

  Future<GobelyImageCachePayload> _download(String canonicalUrl) async {
    final client = HttpClient();
    try {
      client.userAgent = 'GobelyImageCache/1.0';
      final request = await client.getUrl(Uri.parse(canonicalUrl));
      request.headers.set(
        HttpHeaders.acceptHeader,
        'image/webp,image/avif,image/*,*/*;q=0.8',
      );
      final response = await request.close();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.drain<void>();
        throw HttpException(
          'Image request failed with HTTP ${response.statusCode}.',
          uri: Uri.parse(canonicalUrl),
        );
      }

      final builder = BytesBuilder(copy: false);
      var receivedBytes = 0;
      await for (final chunk in response) {
        receivedBytes += chunk.length;
        if (receivedBytes > maximumResponseBytes) {
          throw HttpException('Image response exceeded the safety limit.');
        }
        builder.add(chunk);
      }

      final bytes = builder.takeBytes();
      final contentType =
          response.headers.contentType?.mimeType.toLowerCase() ??
          'application/octet-stream';
      final canPersist =
          bytes.isNotEmpty &&
          (!requireWebpForPersistence || contentType == 'image/webp');
      var persisted = false;
      if (canPersist) {
        persisted = await _persist(canonicalUrl, bytes);
      }

      return GobelyImageCachePayload(
        bytes: bytes,
        canonicalUrl: canonicalUrl,
        contentType: contentType,
        fromDisk: false,
        persisted: persisted,
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<bool> _persist(String canonicalUrl, Uint8List bytes) {
    return _synchronized(() async {
      if (bytes.length > hardLimitBytes) return false;
      await _evictUntilFits(bytes.length);
      if (_totalBytes() + bytes.length > hardLimitBytes) return false;

      final fileName = '${sha256.convert(utf8.encode(canonicalUrl))}.webp';
      final destination = _fileFor(fileName);
      final temporary = File('${destination.path}.tmp');
      await temporary.writeAsBytes(bytes, flush: true);
      await temporary.rename(destination.path);

      final previous = _entries[canonicalUrl];
      if (previous != null && previous.fileName != fileName) {
        await _fileFor(
          previous.fileName,
        ).delete().catchError((_) => _fileFor(previous.fileName));
      }
      _entries[canonicalUrl] = _ImageEntry(
        canonicalUrl: canonicalUrl,
        fileName: fileName,
        byteLength: bytes.length,
        lastAccessedMilliseconds: DateTime.now().millisecondsSinceEpoch,
      );
      await _saveIndex();
      return true;
    });
  }

  Future<void> _evictUntilFits(int incomingBytes) async {
    var total = _totalBytes();
    if (total + incomingBytes <= softLimitBytes) return;

    final candidates =
        _entries.values
            .where((entry) => !_pinnedUrls.contains(entry.canonicalUrl))
            .toList(growable: false)
          ..sort(
            (left, right) => left.lastAccessedMilliseconds.compareTo(
              right.lastAccessedMilliseconds,
            ),
          );
    for (final entry in candidates) {
      if (total + incomingBytes <= softLimitBytes) break;
      await _fileFor(
        entry.fileName,
      ).delete().catchError((_) => _fileFor(entry.fileName));
      _entries.remove(entry.canonicalUrl);
      total -= entry.byteLength;
    }
  }

  @override
  Future<void> prune() async {
    await initialize();
    await _synchronized(() async {
      await _evictUntilFits(0);
      await _saveIndex();
    });
  }

  @override
  Future<void> setPinned(
    Iterable<String> canonicalUrls, {
    required bool pinned,
  }) async {
    final values = canonicalUrls.where((url) => url.isNotEmpty).toSet();
    if (values.isEmpty) return;
    await initialize();
    if (pinned) {
      _pinnedUrls.addAll(values);
    } else {
      _pinnedUrls.removeAll(values);
    }
  }

  @override
  Future<GobelyImageCacheStats> stats() async {
    await initialize();
    return GobelyImageCacheStats(
      totalBytes: _totalBytes(),
      softLimitBytes: softLimitBytes,
      hardLimitBytes: hardLimitBytes,
      entryCount: _entries.length,
      activeDownloads: _downloadGate.active,
      queuedDownloads: _downloadGate.queued,
    );
  }

  int _totalBytes() {
    return _entries.values.fold<int>(
      0,
      (total, entry) => total + entry.byteLength,
    );
  }

  File _fileFor(String fileName) => File('${_rootDirectory.path}/$fileName');

  Future<void> _saveIndex() async {
    final temporary = File('${_indexFile.path}.tmp');
    final payload = <String, Object>{
      'version': _indexVersion,
      'entries': _entries.values.map((entry) => entry.toJson()).toList(),
    };
    await temporary.writeAsString(jsonEncode(payload), flush: true);
    await temporary.rename(_indexFile.path);
  }

  Future<T> _synchronized<T>(Future<T> Function() operation) {
    final previous = _lock;
    final released = Completer<void>();
    _lock = released.future;
    return () async {
      await previous;
      try {
        return await operation();
      } finally {
        released.complete();
      }
    }();
  }
}

class _ImageEntry {
  const _ImageEntry({
    required this.canonicalUrl,
    required this.fileName,
    required this.byteLength,
    required this.lastAccessedMilliseconds,
  });

  factory _ImageEntry.fromJson(Map<String, dynamic> json) {
    return _ImageEntry(
      canonicalUrl: json['canonicalUrl'] as String? ?? '',
      fileName: json['fileName'] as String? ?? '',
      byteLength: (json['byteLength'] as num?)?.toInt() ?? 0,
      lastAccessedMilliseconds:
          (json['lastAccessedMilliseconds'] as num?)?.toInt() ?? 0,
    );
  }

  final String canonicalUrl;
  final String fileName;
  final int byteLength;
  final int lastAccessedMilliseconds;

  _ImageEntry copyWith({int? byteLength, int? lastAccessedMilliseconds}) {
    return _ImageEntry(
      canonicalUrl: canonicalUrl,
      fileName: fileName,
      byteLength: byteLength ?? this.byteLength,
      lastAccessedMilliseconds:
          lastAccessedMilliseconds ?? this.lastAccessedMilliseconds,
    );
  }

  Map<String, Object> toJson() => <String, Object>{
    'canonicalUrl': canonicalUrl,
    'fileName': fileName,
    'byteLength': byteLength,
    'lastAccessedMilliseconds': lastAccessedMilliseconds,
  };
}

class _AsyncGate {
  _AsyncGate(this.maximum) : assert(maximum > 0);

  final int maximum;
  final List<Completer<void>> _waiters = <Completer<void>>[];
  int active = 0;

  int get queued => _waiters.length;

  Future<T> run<T>(Future<T> Function() operation) async {
    if (active >= maximum) {
      final waiter = Completer<void>();
      _waiters.add(waiter);
      await waiter.future;
    }
    active++;
    try {
      return await operation();
    } finally {
      active--;
      if (_waiters.isNotEmpty) _waiters.removeAt(0).complete();
    }
  }
}
