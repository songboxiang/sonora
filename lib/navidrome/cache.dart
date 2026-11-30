import "dart:io";

/// Rough per-track allowance used by the prefetch planner (FLAC ~30 MB).
const int estimatedTrackBytes = 40 * 1024 * 1024;

/// Pure capacity check: leave 15% headroom so prefetch never fills the cache.
bool cacheHasRoom({
  required int totalBytes,
  required int maxBytes,
  required int neededBytes,
}) {
  return totalBytes + neededBytes <= maxBytes * 0.85;
}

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
        .where((f) => !f.path.endsWith(".part"))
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

  static const List<String> knownExtensions = <String>[
    ".flac",
    ".mp3",
    ".m4a",
    ".audio",
  ];

  /// Path of an already complete cached copy, regardless of audio format.
  String? existingPath(String key) {
    // Prefer a transcoded m4a: AVPlayer cannot determine FLAC duration on
    // macOS (it reports `nan`) and then never emits the completion event.
    const preferred = <String>[".m4a", ".flac", ".mp3", ".audio"];
    for (final ext in preferred) {
      final file = File(pathForKey(key, ext));
      if (file.existsSync() && file.statSync().size > 0) return file.path;
    }
    return null;
  }

  /// Transcode a cached FLAC into ALAC/m4a, which AVPlayer can parse.
  ///
  /// macOS' AVPlayer reports `nan` duration for FLAC and keeps playing past
  /// the nominal end without ever completing, so seeking and auto-advance
  /// both break. ALAC is lossless, so audio quality is unchanged. Returns the
  /// playable path (unchanged for non-FLAC or when the converter is missing).
  Future<String> playablePath(String path) async {
    if (!path.toLowerCase().endsWith(".flac")) return path;
    final m4a = "${path.substring(0, path.length - 5)}.m4a";
    final out = File(m4a);
    if (out.existsSync() && out.statSync().size > 0) return m4a;
    try {
      final result = await Process.run("afconvert", [
        "-f", "m4af", "-d", "alac", path, m4a,
      ]);
      if (result.exitCode == 0 && out.existsSync() && out.statSync().size > 0) {
        return m4a;
      }
    } catch (_) {}
    return path;
  }

  /// Download a track into the cache without touching the current player.
  ///
  /// Writes go through a `.part` file and are renamed only when complete, so
  /// a failed or interrupted prefetch is never mistaken for a playable copy.
  /// Returns the final path, or null when the download failed.
  Future<String?> prefetch({
    required String url,
    required String key,
    String? keepPath,
  }) async {
    await ensure();
    await expire(keepPath: keepPath);
    await trim(keepPath: keepPath);
    final client = HttpClient();
    File? partial;
    try {
      final req = await client.getUrl(Uri.parse(url));
      final res = await req.close();
      if (res.statusCode != 200) {
        throw HttpException("stream returned ${res.statusCode}");
      }
      final mime = res.headers.contentType?.mimeType ?? "";
      final ext = mime.contains("flac")
          ? ".flac"
          : mime.contains("mpeg")
              ? ".mp3"
              : mime.contains("mp4")
                  ? ".m4a"
                  : ".audio";
      final finalPath = pathForKey(key, ext);
      if (File(finalPath).existsSync()) return finalPath;
      partial = File("$finalPath.part");
      final sink = partial.openWrite();
      await res.pipe(sink);
      await sink.close();
      await partial.rename(finalPath);
      partial = null;
      // Transcode FLAC to ALAC/m4a so a later hit plays with a real duration
      // and completion event. The source FLAC is removed to save cache space.
      final playable = await playablePath(finalPath);
      if (playable != finalPath) {
        try {
          await File(finalPath).delete();
        } catch (_) {}
      }
      await trim(keepPath: keepPath ?? playable);
      return playable;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
      if (partial != null) {
        try {
          if (partial.existsSync()) await partial.delete();
        } catch (_) {}
      }
    }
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
