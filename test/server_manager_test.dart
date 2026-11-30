import "dart:io";

import "package:flutter_test/flutter_test.dart";

import "package:sonora/core/settings.dart";
import "package:sonora/navidrome/cache.dart";

void main() {
  group("server settings", () {
    test("multiple LMS servers survive a save/load round trip", () {
      final settings = AppSettings();
      settings.lmsServers.add(
        const LmsServer(
          id: "lms-study",
          name: "书房 LMS",
          host: "10.0.0.5",
          port: "9001",
        ),
      );
      settings.activeLmsId = "lms-study";
      settings.lmsName = "书房 LMS";
      settings.lmsHost = "10.0.0.5";
      settings.lmsPort = "9001";
      settings.prefetchEnabled = false;
      settings.prefetchCount = 4;

      final restored = AppSettings.fromJson(settings.toJson());
      expect(restored.lmsServers.length, 2);
      expect(restored.activeLmsId, "lms-study");
      expect(restored.activeLms?.name, "书房 LMS");
      // Legacy mirror fields must follow the active LMS entry.
      expect(restored.lmsHost, "10.0.0.5");
      expect(restored.lmsPort, "9001");
      expect(restored.prefetchEnabled, isFalse);
      expect(restored.prefetchCount, 4);
    });

    test("old settings migrate into one LMS entry with prefetch defaults", () {
      final restored = AppSettings.fromJson(<String, dynamic>{
        "lmsName": "旧的音乐服务器",
        "lmsHost": "192.168.1.9",
        "lmsPort": "9000",
      });
      expect(restored.lmsServers.length, 1);
      expect(restored.lmsServers.single.host, "192.168.1.9");
      expect(restored.activeLms?.name, "旧的音乐服务器");
      expect(restored.prefetchEnabled, isTrue);
      expect(restored.prefetchCount, 2);
    });

    test("server type labels name both protocols clearly", () {
      expect(serverTypeTitles[SonoraServerType.lms], contains("LMS"));
      expect(serverTypeTitles[SonoraServerType.subsonic], contains("Subsonic"));
    });
  });

  group("prefetch planning", () {
    test("capacity check keeps 15 percent headroom", () {
      expect(
        cacheHasRoom(totalBytes: 100, maxBytes: 1000, neededBytes: 400),
        isTrue,
      );
      expect(
        cacheHasRoom(totalBytes: 100, maxBytes: 1000, neededBytes: 900),
        isFalse,
      );
    });

    test("estimated track size is a realistic FLAC allowance", () {
      expect(estimatedTrackBytes, greaterThan(20 * 1024 * 1024));
      expect(estimatedTrackBytes, lessThan(80 * 1024 * 1024));
    });
  });

  group("prefetch storage", () {
    late Directory dir;
    late NavidromeCache cache;

    setUp(() {
      dir = Directory.systemTemp.createTempSync("sonora_prefetch_test_");
      cache = NavidromeCache(directory: dir);
    });

    tearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test("downloaded prefetch is discoverable and never leaves partials",
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.headers.contentType = ContentType("audio", "flac");
        request.response.add(List<int>.filled(128, 7));
        await request.response.close();
      });
      try {
        final path = await cache.prefetch(
          url: "http://127.0.0.1:${server.port}/rest/stream?id=one",
          key: "song-one",
        );
        expect(path, isNotNull);
        expect(File(path!).existsSync(), isTrue);
        expect(cache.existingPath("song-one"), path);
        expect(
          dir
              .listSync()
              .where((f) => f.path.endsWith(".part"))
              .toList()
              .isEmpty,
          isTrue,
        );
      } finally {
        await server.close();
      }
    });

    test("existingPath ignores zero-byte leftovers", () async {
      await File(cache.pathForKey("broken", ".flac")).writeAsBytes(<int>[]);
      expect(cache.existingPath("broken"), isNull);
    });
  });
}
