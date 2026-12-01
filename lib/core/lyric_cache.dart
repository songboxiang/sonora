import "dart:convert";
import "dart:io";

/// Persistent cache for lyrics the user explicitly downloaded.
///
/// Automatic server / online lookups never write here. The cache is a small
/// JSON document so it can be inspected and sized deterministically, and it
/// is kept separate from the library metadata cache so one-click cleanup only
/// touches data the user chose to keep.
const int lyricCacheVersion = 1;
const int lyricCacheDefaultMaxBytes = 2 * 1024 * 1024; // 2 MiB of LRC text

/// Test hook; production uses ~/Library/Caches/Sonora/lyrics/v1.json.
String? sonoraLyricCachePathOverride;

class _LyricEntry {
  _LyricEntry(this.raw, this.source, this.savedAt, this.usedAt);

  final String raw;
  final String source;
  final int savedAt;
  int usedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    "r": raw,
    "s": source,
    "t": savedAt,
    "u": usedAt,
  };

  static _LyricEntry? fromJson(dynamic value) {
    if (value is! Map<String, dynamic>) return null;
    final raw = (value["r"] ?? "").toString();
    if (raw.trim().isEmpty) return null;
    final saved = int.tryParse((value["t"] ?? 0).toString()) ?? 0;
    final used = int.tryParse((value["u"] ?? saved).toString()) ?? saved;
    return _LyricEntry(raw, (value["s"] ?? "").toString(), saved, used);
  }
}

/// Stable identity for a downloaded lyric, independent of server id: the same
/// song should reuse its lyric after a server switch.
String lyricCacheKey(String title, String artist, String album) {
  String normalise(String value) =>
      value.trim().toLowerCase().replaceAll(RegExp(r"\s+"), " ");
  return <String>[normalise(title), normalise(artist), normalise(album)].join("|");
}

/// Small, synchronous JSON cache. All access happens off the playback path,
/// so sync IO keeps reads and writes race-free.
class LyricCache {
  LyricCache({String? path, this.maxBytes = lyricCacheDefaultMaxBytes})
      : _explicitPath = path;

  final String? _explicitPath;
  Map<String, _LyricEntry>? _entries;
  int maxBytes;

  String get path =>
      _explicitPath ??
      sonoraLyricCachePathOverride ??
      "${Platform.environment["HOME"] ?? ""}/Library/Caches/Sonora/lyrics/v1.json";

  Map<String, _LyricEntry> _load() {
    final existing = _entries;
    if (existing != null) return existing;
    final out = <String, _LyricEntry>{};
    final file = File(path);
    if (file.existsSync()) {
      try {
        final root = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
        if (root["v"] == lyricCacheVersion && root["e"] is Map) {
          (root["e"] as Map).forEach((key, value) {
            final entry = _LyricEntry.fromJson(value);
            if (entry != null) out[key.toString()] = entry;
          });
        }
      } catch (_) {
        // Corrupt cache: start empty; the next write replaces the file.
      }
    }
    _entries = out;
    return out;
  }

  /// Returns the saved lyric (if any) and marks it as recently used.
  Map<String, String>? read(String key) {
    final entries = _load();
    final entry = entries[key];
    if (entry == null) return null;
    final now = DateTime.now().millisecondsSinceEpoch;
    entry.usedAt = now;
    _flush(_encode(entries));
    return <String, String>{"raw": entry.raw, "source": entry.source};
  }

  /// Persists a lyric the user chose. Re-downloading the same song replaces
  /// its previous copy. Entries are evicted least-recently-used until the
  /// serialized document fits [maxBytes].
  void write(String key, String raw, String source) {
    final entries = _load();
    final now = DateTime.now().millisecondsSinceEpoch;
    entries[key] = _LyricEntry(raw, source, now, now);
    _flush(_encode(entries));
  }

  void prune() {
    final entries = _load();
    _flush(_encode(entries));
  }

  void clear() {
    _entries = <String, _LyricEntry>{};
    final file = File(path);
    if (file.existsSync()) {
      try {
        file.deleteSync();
      } catch (_) {}
    }
  }

  Map<String, dynamic> stats() {
    final entries = _load();
    final now = DateTime.now().millisecondsSinceEpoch;
    var oldest = now;
    for (final entry in entries.values) {
      if (entry.savedAt < oldest) oldest = entry.savedAt;
    }
    return <String, dynamic>{
      "entries": entries.length,
      "bytes": utf8.encode(_encode(Map<String, _LyricEntry>.from(entries))).length,
      "oldestDays": entries.isEmpty
          ? 0
          : ((now - oldest) / 86400000).floor(),
    };
  }

  String _encode(Map<String, _LyricEntry> entries) {
    String encode() => jsonEncode(<String, dynamic>{
      "v": lyricCacheVersion,
      "e": entries.map((k, e) => MapEntry<String, dynamic>(k, e.toJson())),
    });
    var raw = encode();
    while (utf8.encode(raw).length > maxBytes && entries.isNotEmpty) {
      final oldest = entries.entries.reduce(
        (a, b) => a.value.usedAt <= b.value.usedAt ? a : b,
      );
      entries.remove(oldest.key);
      raw = encode();
    }
    return raw;
  }

  void _flush(String raw) {
    final file = File(path);
    try {
      file.parent.createSync(recursive: true);
      final tmp = File("$path.tmp");
      tmp.writeAsStringSync(raw);
      tmp.renameSync(path);
    } catch (_) {
      // Best effort: a failed cache write must never break playback.
    }
  }
}

final LyricCache lyricCache = LyricCache();
