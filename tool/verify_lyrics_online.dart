// Manual headless check for the built-in lyric providers (network required).
// Not part of flutter test: external endpoints must not make CI flaky.
import "dart:io";

import "package:sonora/core/lyrics.dart";
import "package:sonora/core/services.dart";
import "package:sonora/lyrics/online.dart";

Future<void> main() async {
  final hits = await searchOnlineLyrics(
    title: "海阔天空",
    artist: "BEYOND",
    durationMs: 204889,
  );
  stdout.writeln("搜索结果 ${hits.length} 条");
  final seen = <String>{};
  for (final hit in hits.where((h) => seen.add(h.kind))) {
    try {
      final raw = await fetchOnlineLyricText(hit);
      final lines = parseLrc(raw);
      stdout.writeln("${hit.provider} | ${hit.title} | ${hit.artist} | LRC ${raw.length} 字符 / ${lines.length} 行");
    } catch (e) {
      stdout.writeln("${hit.provider} | ${hit.title} | 失败 ${e.toString().split("\n").first}");
    }
  }
  closeHttpClient();
}
