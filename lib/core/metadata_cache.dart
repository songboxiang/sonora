import "dart:convert";
import "dart:io";

/// Disk cache for library metadata only. Cover art is never stored here —
/// Flutter's image cache already handles decoded images.
const int metadataCacheVersion = 1;
const int metadataCacheMaxBytes = 8 * 1024 * 1024; // 8 MiB of JSON metadata
const Duration metadataCacheMaxAge = Duration(days: 7);
const Duration metadataCacheFreshFor = Duration(minutes: 15);

/// Test hook; production uses ~/Library/Caches/Sonora/metadata/v1.json.
String? sonoraCachePathOverride;

class _MetadataEntry {
  _MetadataEntry(this.data, this.savedAt, this.usedAt);
  final Object? data;
  final int savedAt;
  int usedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    "t": savedAt,
    "u": usedAt,
    "d": data,
  };
}

/// Small, synchronous JSON cache. All reads/writes happen off the playback
/// path (library load / settings) so sync IO keeps the logic race-free.
class MetadataCache {
  MetadataCache({String? path}) : _explicitPath = path;

  final String? _explicitPath;
  Map<String, _MetadataEntry>? _entries;

  String get path =>
      _explicitPath ??
      sonoraCachePathOverride ??
      "${Platform.environment["HOME"] ?? ""}/Library/Caches/Sonora/metadata/v1.json";

  Map<String, _MetadataEntry> _load() {
    final existing = _entries;
    if (existing != null) return existing;
    final out = <String, _MetadataEntry>{};
    final file = File(path);
    if (file.existsSync()) {
      try {
        final root = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
        if (root["v"] == metadataCacheVersion && root["e"] is Map) {
          (root["e"] as Map).forEach((key, value) {
            if (value is! Map<String, dynamic>) return;
            final saved = int.tryParse((value["t"] ?? 0).toString()) ?? 0;
            final used = int.tryParse((value["u"] ?? saved).toString()) ?? saved;
            out[key.toString()] = _MetadataEntry(value["d"], saved, used);
          });
        }
      } catch (_) {
        // Corrupt or foreign cache: start empty; next write replaces it.
      }
    }
    _entries = out;
    return out;
  }

  bool isFresh(String key, {Duration freshFor = metadataCacheFreshFor}) {
    final entry = _load()[key];
    if (entry == null) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    return now - entry.savedAt <= freshFor.inMilliseconds;
  }

  T? read<T>(String key, {Duration maxAge = metadataCacheMaxAge}) {
    final entries = _load();
    final entry = entries[key];
    if (entry == null) return null;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - entry.savedAt >= maxAge.inMilliseconds ||
        now - entry.usedAt >= maxAge.inMilliseconds) {
      entries.remove(key);
      return null;
    }
    entry.usedAt = now;
    final data = entry.data;
    return data is T ? data : null;
  }

  void write(String key, Object data) {
    final entries = _load();
    final now = DateTime.now().millisecondsSinceEpoch;
    entries[key] = _MetadataEntry(data, now, now);
    _flush(_encode(entries));
  }

  /// Drops expired entries, then evicts least-recently-used ones until the
  /// serialized cache fits the size cap. Called once at startup.
  void prune() {
    final entries = _load();
    final before = entries.length;
    final encoded = _encode(entries);
    _flush(encoded);
    if (before != entries.length) {
      // _encode already mutated entries; refresh in-memory view if needed.
      _entries = entries;
    }
  }

  void clear() {
    _entries = <String, _MetadataEntry>{};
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
    var bytes = 0;
    var oldest = now;
    for (final entry in entries.values) {
      if (entry.savedAt < oldest) oldest = entry.savedAt;
    }
    try {
      bytes = utf8.encode(jsonEncode(<String, dynamic>{
        "v": metadataCacheVersion,
        "e": entries.map((k, e) => MapEntry<String, dynamic>(k, e.toJson())),
      })).length;
    } catch (_) {}
    return <String, dynamic>{
      "entries": entries.length,
      "bytes": bytes,
      "oldestDays": entries.isEmpty
          ? 0
          : ((now - oldest) / 86400000).floor(),
    };
  }

  String _encode(Map<String, _MetadataEntry> entries) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final maxMs = metadataCacheMaxAge.inMilliseconds;
    entries.removeWhere(
      (key, e) => now - e.savedAt > maxMs || now - e.usedAt > maxMs,
    );
    String encode() => jsonEncode(<String, dynamic>{
      "v": metadataCacheVersion,
      "e": entries.map((k, e) => MapEntry<String, dynamic>(k, e.toJson())),
    });
    var raw = encode();
    while (utf8.encode(raw).length > metadataCacheMaxBytes && entries.isNotEmpty) {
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
      // Cache is best effort; a failed write must never break the library.
    }
  }
}

final MetadataCache metadataCache = MetadataCache();
