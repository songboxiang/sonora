import "dart:io";

/// Test-only override so widget tests never touch the developer's real cache.
String? sonoraAudioCachePathOverride;

/// Statistics returned by [NavidromeCache.stats].
class CacheStats {
  const CacheStats({required this.fileCount, required this.totalBytes});

  final int fileCount;
  final int totalBytes;

  double get totalMb => totalBytes / (1024 * 1024);
}

/// Persistent audio cache for Navidrome streaming.
///
/// A full local copy is what makes AVPlayer's `seek` accurate. The cache is
/// bounded by [maxBytes] and files unused for longer than [ttl] are removed.
/// Every mutation skips the key currently being played.
class NavidromeCache {
  NavidromeCache({
    Directory? directory,
    this.maxBytes = defaultMaxBytes,
    this.ttl = defaultTtl,
  }) : directory =
            directory ??
            Directory(
              sonoraAudioCachePathOverride ??
                  "${Platform.environment["HOME"] ?? ""}"
                  "/Library/Application Support/Sonora/AudioCache",
            );

  /// 512 MB ≈ 17 FLAC tracks at ~30 MB each: a full listening session.
  static const int defaultMaxBytes = 512 * 1024 * 1024;
  static const Duration defaultTtl = Duration(days: 7);

  final Directory directory;
  int maxBytes;
  Duration ttl;

  Future<void> ensure() async {
    if (!directory.existsSync()) await directory.create(recursive: true);
  }

  String pathForKey(String key, String extension) {
    final safe = key.replaceAll(RegExp(r"[^A-Za-z0-9_-]"), "_");
    return "${directory.path}${Platform.pathSeparator}audio_$safe$extension";
  }

  Future<List<File>> _files() async {
    await ensure();
    return directory
        .listSync()
        .whereType<File>()
        .where((f) => f.path.split(Platform.pathSeparator).last.startsWith("audio_"))
        .toList();
  }

  Future<CacheStats> stats() async {
    var bytes = 0;
    final files = await _files();
    for (final f in files) {
      try {
        bytes += f.statSync().size;
      } catch (_) {}
    }
    return CacheStats(fileCount: files.length, totalBytes: bytes);
  }

  /// Remove files whose last access is older than [ttl].
  Future<int> expire({String? keepKey, String? keepPath}) async {
    final cutoff = DateTime.now().subtract(ttl);
    var removed = 0;
    for (final f in await _files()) {
      if (keepPath != null && f.path == keepPath) continue;
      if (keepKey != null && f.path.contains(keepKey)) continue;
      try {
        final st = f.statSync();
        if (st.modified.isBefore(cutoff)) {
          await f.delete();
          removed++;
        }
      } catch (_) {}
    }
    return removed;
  }

  /// Delete oldest files until the cache fits [maxBytes] with headroom.
  Future<int> trim({String? keepKey, String? keepPath}) async {
    final files = await _files();
    final target = (maxBytes * 0.9).round();
    var total = files.fold<int>(
      0,
      (sum, f) => sum + (f.existsSync() ? f.statSync().size : 0),
    );
    if (total <= maxBytes) return 0;
    final sorted = <File>[...files]..sort((a, b) {
      final sa = a.statSync();
      final sb = b.statSync();
      return sa.modified.compareTo(sb.modified);
    });
    var removed = 0;
    for (final f in sorted) {
      if (total <= target) break;
      if (keepPath != null && f.path == keepPath) continue;
      if (keepKey != null && f.path.contains(keepKey)) continue;
      try {
        final size = f.statSync().size;
        await f.delete();
        total -= size;
        removed++;
      } catch (_) {}
    }
    return removed;
  }

  /// Remove everything except the currently playing file.
  Future<int> clear({String? keepKey, String? keepPath}) async {
    var removed = 0;
    for (final f in await _files()) {
      if (keepPath != null && f.path == keepPath) continue;
      if (keepKey != null && f.path.contains(keepKey)) continue;
      try {
        await f.delete();
        removed++;
      } catch (_) {}
    }
    return removed;
  }
}
