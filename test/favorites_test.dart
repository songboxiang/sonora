import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:sonora/core/settings.dart";
import "package:sonora/navidrome/subsonic.dart";

void main() {
  test("收藏列表 JSON 往返保留歌曲与音源", () async {
    final dir = Directory.systemTemp.createTempSync("sonora-fav-test");
    final path = "${dir.path}/settings.json";
    sonoraSettingsPathOverride = path;
    try {
      final settings = AppSettings();
      settings.favorites = <dynamic>[
        <String, dynamic>{
          "source": "navidrome",
          "serverId": "default",
          "song": <String, dynamic>{
            "id": "song-1",
            "title": "天空",
            "artist": "王菲",
            "album": "天空",
            "duration": 282,
            "coverUrl": "http://host/cover?id=song-1",
            "coverId": "",
            "track": 5,
            "disc": 1,
            "year": 1994,
            "genre": "Pop",
          },
        },
      ];
      final store = SettingsStore(path: path);
      await store.save(settings);
      final loaded = store.load();
      expect(loaded.favorites.length, 1);
      final entry = loaded.favorites.first as Map<String, dynamic>;
      expect(entry["source"], "navidrome");
      expect(entry["serverId"], "default");
      final song = entry["song"] as Map<String, dynamic>;
      expect(song["id"], "song-1");
      expect(song["title"], "天空");
      expect(song["track"], 5);
      expect(song["year"], 1994);
    } finally {
      sonoraSettingsPathOverride = null;
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  });

  test("parseArtistImageUrl 读取 getArtistInfo2 头像地址", () {
    expect(
      parseArtistImageUrl(<String, dynamic>{
        "subsonic-response": <String, dynamic>{
          "status": "ok",
          "artistInfo2": <String, dynamic>{
            "largeImageUrl": "http://host/artist.jpg",
          },
        },
      }),
      "http://host/artist.jpg",
    );
    expect(
      parseArtistImageUrl(<String, dynamic>{
        "subsonic-response": <String, dynamic>{
          "status": "ok",
          "artistInfo2": <String, dynamic>{
            "largeImageUrl": "",
            "smallImageUrl": "http://host/small.jpg",
          },
        },
      }),
      "http://host/small.jpg",
    );
  });
}
