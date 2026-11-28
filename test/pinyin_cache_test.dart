import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:sonora/core/metadata_cache.dart";
import "package:sonora/core/models.dart";
import "package:sonora/core/pinyin.dart";

void main() {
  group("字母索引", () {
    test("中文按汉语拼音首字母归类", () {
      expect(initialLetter("天空"), "T");
      expect(initialLetter("王菲"), "W");
      expect(initialLetter("知否知否"), "Z");
      expect(initialLetter("阿云嘎"), "A");
    });
    test("英文与符号沿用 A-Z / #", () {
      expect(initialLetter("Abbey Road"), "A");
      expect(initialLetter("z"), "Z");
      expect(initialLetter("123 精选"), "#");
      expect(initialLetter(""), "#");
    });
  });

  group("元数据缓存", () {
    late Directory dir;
    late MetadataCache cache;

    setUp(() {
      dir = Directory.systemTemp.createTempSync("sonora-cache-test");
      sonoraCachePathOverride = "${dir.path}/metadata.json";
      cache = MetadataCache();
    });

    tearDown(() {
      sonoraCachePathOverride = null;
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test("写入后可读回，新鲜度可判定", () {
      cache.write("nav:a:albums", <Map<String, dynamic>>[
        <String, dynamic>{"id": "1", "name": "专辑"},
      ]);
      expect(cache.isFresh("nav:a:albums"), isTrue);
      final data = cache.read<List<dynamic>>("nav:a:albums");
      expect(data, isNotNull);
      expect(data!.first["name"], "专辑");
      expect(cache.stats()["entries"], 1);
    });

    test("过期条目被丢弃，清理后文件消失", () {
      cache.write("key", <String>["v"]);
      expect(
        cache.read<List<dynamic>>("key", maxAge: Duration.zero),
        isNull,
      );
      cache.clear();
      expect(File(sonoraCachePathOverride!).existsSync(), isFalse);
      expect(cache.stats()["entries"], 0);
    });

    test("损坏的缓存文件被安全忽略", () {
      File(sonoraCachePathOverride!).writeAsStringSync("not json");
      expect(cache.read<List<dynamic>>("key"), isNull);
      cache.write("key", "ok");
      expect(cache.read<String>("key"), "ok");
    });
  });

  group("曲库模型序列化", () {
    test("专辑 / 歌曲 / 艺人 / 流派 JSON 往返", () {
      final album = AlbumInfo(
        id: "al-1",
        name: "天空",
        artist: "王菲",
        artistId: "ar-1",
        coverUrl: "http://host/cover?id=1",
        year: 1994,
        genre: "Pop",
        songCount: 10,
      );
      final song = SongInfo(
        id: "s-1",
        title: "天空",
        artist: "王菲",
        album: "天空",
        duration: 282,
        track: 5,
        disc: 1,
        year: 1994,
      );
      expect(AlbumInfo.fromJson(album.toJson()).name, "天空");
      expect(AlbumInfo.fromJson(album.toJson()).songCount, 10);
      expect(SongInfo.fromJson(song.toJson()).track, 5);
      expect(
        ArtistInfo.fromJson(
          const ArtistInfo(id: "a", name: "王菲", albumCount: 2).toJson(),
        ).albumCount,
        2,
      );
      expect(
        GenreInfo.fromJson(
          const GenreInfo(name: "Pop", songCount: 3).toJson(),
        ).songCount,
        3,
      );
    });
  });
}
