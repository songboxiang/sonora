import "dart:convert";
import "dart:io";

import "package:flutter_test/flutter_test.dart";

import "package:sonora/core/lyric_cache.dart";
import "package:sonora/core/settings.dart";

void main() {
  late Directory dir;
  late String path;
  late LyricCache cache;

  setUp(() {
    dir = Directory.systemTemp.createTempSync("sonora_lyric_cache_test");
    path = "${dir.path}/lyrics.json";
    cache = LyricCache(path: path);
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test("key normalises case and whitespace across servers", () {
    expect(
      lyricCacheKey("  Shape of You ", "Ed  Sheeran", ""),
      lyricCacheKey("shape of you", "ED SHEERAN", ""),
    );
    expect(
      lyricCacheKey("Shape of You", "Ed Sheeran", "Divide"),
      isNot(lyricCacheKey("Shape of You", "Ed Sheeran", "")),
    );
  });

  test("write persists lyric and read survives a fresh cache instance", () {
    cache.write("a|b|", "[00:01.00]hello", "QQ 音乐");
    final reopened = LyricCache(path: path);
    final saved = reopened.read("a|b|");
    expect(saved, isNotNull);
    expect(saved!["raw"], "[00:01.00]hello");
    expect(saved["source"], "QQ 音乐");
  });

  test("read updates recency so the oldest untouched hit is evicted", () {
    cache
      ..write("old", "[00:00.00]${"x" * 40}", "one")
      ..write("new", "[00:00.00]${"y" * 40}", "two");
    // Leave just enough room for two entries, then touch the older one.
    cache.maxBytes = (cache.stats()["bytes"] as int) + 10;
    cache.read("old");
    cache.write("third", "[00:00.00]${"z" * 40}", "three");
    final encoded = jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
    final entries = encoded["e"] as Map;
    expect(entries.containsKey("old"), isTrue);
    expect(entries.containsKey("third"), isTrue);
    expect(entries.containsKey("new"), isFalse);
  });

  test("clear removes the file and stats reset", () {
    cache.write("a", "[00:00.00]text", "test");
    expect(cache.stats()["entries"], 1);
    cache.clear();
    expect(File(path).existsSync(), isFalse);
    expect(cache.stats()["entries"], 0);
    expect(cache.read("a"), isNull);
  });

  test("corrupt cache degrades to empty", () {
    File(path).writeAsStringSync("{broken");
    expect(cache.read("a"), isNull);
    expect(cache.stats()["entries"], 0);
  });

  test("lyric cache cap persists in settings", () {
    final s = AppSettings()..lyricCacheMaxMb = 5;
    final decoded = AppSettings.fromJson(
      jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>,
    );
    expect(decoded.lyricCacheMaxMb, 5);
    expect(AppSettings().lyricCacheMaxMb, 2);
  });
}
