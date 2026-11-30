import "dart:io";

import "package:flutter_test/flutter_test.dart";

import "package:sonora/core/settings.dart";
import "package:sonora/navidrome/cache.dart";

void main() {
  late Directory dir;
  late NavidromeCache cache;

  setUp(() {
    dir = Directory.systemTemp.createTempSync("sonora_cache_test_");
    cache = NavidromeCache(directory: dir);
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Future<File> write(String key, int bytes, {DateTime? accessed}) async {
    final f = File(cache.pathForKey(key, ".flac"));
    await f.writeAsBytes(List<int>.filled(bytes, 0));
    if (accessed != null) await f.setLastModified(accessed);
    return f;
  }

  test("stats counts cached files and their total size", () async {
    await write("a", 100);
    await write("b", 240);
    final stats = await cache.stats();
    expect(stats.fileCount, 2);
    expect(stats.totalBytes, 340);
  });

  test("expire removes stale files but keeps the playing one", () async {
    final old = DateTime.now().subtract(const Duration(days: 9));
    final playing = await write("playing", 100, accessed: old);
    final stale = await write("old", 100, accessed: old);
    final fresh = await write("new", 100);
    final removed = await cache.expire(keepPath: playing.path);
    expect(removed, 1);
    expect(playing.existsSync(), isTrue, reason: "playing file must survive");
    expect(stale.existsSync(), isFalse);
    expect(fresh.existsSync(), isTrue);
  });

  test("trim evicts oldest files until under the limit", () async {
    cache.maxBytes = 250;
    final ancient = DateTime.now().subtract(const Duration(hours: 5));
    final recent = DateTime.now().subtract(const Duration(hours: 1));
    final a = await write("a", 200, accessed: ancient);
    await write("b", 200, accessed: recent);
    await write("c", 200);
    await cache.trim(keepPath: a.path);
    final stats = await cache.stats();
    expect(stats.totalBytes, lessThanOrEqualTo(250));
    expect(a.existsSync(), isTrue, reason: "playing file must survive trim");
  });

  test("clear removes everything except the playing file", () async {
    final keep = await write("keep", 100);
    await write("drop", 100);
    final removed = await cache.clear(keepPath: keep.path);
    expect(removed, 1);
    expect(keep.existsSync(), isTrue);
    expect((await cache.stats()).fileCount, 1);
  });

  test("settings persist cache capacity and expiry", () {
    final settings = AppSettings(cacheMaxMb: 1024, cacheTtlDays: 3);
    final restored = AppSettings.fromJson(settings.toJson());
    expect(restored.cacheMaxMb, 1024);
    expect(restored.cacheTtlDays, 3);
    final defaults = AppSettings.fromJson(<String, dynamic>{});
    expect(defaults.cacheMaxMb, 512);
    expect(defaults.cacheTtlDays, 7);
  });
}
