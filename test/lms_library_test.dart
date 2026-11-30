import "dart:convert";

import "package:flutter_test/flutter_test.dart";
import "package:sonora/core/models.dart";
import "package:sonora/lms/library.dart";
import "package:sonora/lms/protocol.dart";

Map<String, dynamic> j(String s) => jsonDecode(s) as Map<String, dynamic>;

void main() {
  test("parseLmsAlbums reads albums_loop and cover id", () {
    final root = j(
      "{\"result\":{\"count\":2,\"albums_loop\":["
      "{\"id\":410,\"album\":\"春之祭\",\"artist\":\"久石让\",\"coverid\":91},"
      "{\"id\":411,\"favorites_title\":\"无封面\"}]}}",
    );
    final albums = parseLmsAlbums(root, base: "http://lms:9000");
    expect(albums.length, 2);
    expect(albums.first.id, "410");
    expect(albums.first.name, "春之祭");
    expect(albums.first.coverUrl, "http://lms:9000/music/91/cover");
    expect(albums.last.name, "无封面");
    expect(albums.last.coverUrl, "");
  });

  test("parseLmsTracks converts float duration to seconds", () {
    final root = j(
      "{\"result\":{\"titles_loop\":["
      "{\"id\":4425,\"title\":\"一场游戏一场梦\",\"artist\":\"王杰\","
      "\"album\":\"歌坛杰作\",\"duration\":258.173}]}}",
    );
    final songs = parseLmsTracks(root);
    expect(songs.single.id, "4425");
    expect(songs.single.duration, 258);
    expect(songs.single.album, "歌坛杰作");
  });

  test("parseLmsAlbums derives artist and year from favorites/title", () {
    final root = j(
      "{\"result\":{\"albums_loop\":[{\"id\":410,"
      "\"album\":\"[2020]斯特拉文斯基 春之祭\","
      "\"favorites_title\":\"[2020]斯特拉文斯基 春之祭\","
      "\"favorites_url\":\"db:album.title=x&contributor.name=%E4%B9%85%E7%9F%B3%E8%AE%A9\"}]}}",
    );
    final a = parseLmsAlbums(root).single;
    expect(a.artist, "久石让");
    expect(a.year, 2020);
    expect(a.metaText, contains("2020"));
  });

  test("parseLmsTracks and parseLmsArtists/Genres read hierarchy", () {
    final tracks = parseLmsTracks(
      j(
        "{\"result\":{\"titles_loop\":[{\"id\":1,\"title\":\"t\","
        "\"album\":\"[2019]A\",\"genre\":\"POP\"}]}}",
      ),
    );
    expect(tracks.single.genre, "POP");
    expect(tracks.single.year, 2019);

    final artists = parseLmsArtists(
      j("{\"result\":{\"artists_loop\":[{\"id\":569,\"artist\":\"本間昭光\"}]}}"),
    );
    expect(artists.single.name, "本間昭光");
    expect(artists.single.id, "569");

    final genres = parseLmsGenres(
      j("{\"result\":{\"genres_loop\":[{\"id\":77,\"genre\":\"无音乐曲风\"}]}}"),
    );
    expect(genres.single.name, "无音乐曲风");
  });

  test("local grouping builds artist/genre/year indexes", () {
    final root = j(
      "{\"result\":{\"albums_loop\":["
      "{\"id\":1,\"album\":\"[2020]A\",\"artist\":\"甲\",\"genre\":\"POP\"},"
      "{\"id\":2,\"album\":\"[2020]B\",\"artist\":\"乙\",\"genre\":\"POP\"},"
      "{\"id\":3,\"album\":\"[2021]C\",\"artist\":\"甲\",\"genre\":\"Jazz\"}]}}",
    );
    final albums = parseLmsAlbums(root);
    final byArtist = groupAlbumsByArtist(albums);
    expect(byArtist.length, 2);
    expect(byArtist.map((a) => a.name), containsAll(<String>["甲", "乙"]));
    expect(byArtist.firstWhere((a) => a.name == "甲").albumCount, 2);
    expect(albumsForArtist(albums, "甲").length, 2);

    final byGenre = groupAlbumsByGenre(albums);
    expect(byGenre.length, 2);
    expect(albumsForGenre(albums, "POP").length, 2);

    final byYear = groupAlbumsByYear(albums);
    expect(byYear[2020]?.length, 2);
    expect(albumsForYear(albums, 2021).single.name, "[2021]C");
  });

  test("parseLmsCoverId reads coverid from songinfo_loop", () {
    final root = j(
      "{\"result\":{\"songinfo_loop\":[{\"id\":4425},"
      "{\"title\":\"一场游戏一场梦\"},{\"coverid\":\"1c6ae12c\"}]}}",
    );
    expect(parseLmsCoverId(root), "1c6ae12c");
    expect(parseLmsCoverId(j("{\"result\":{}}")), "");
  });

  test("AlbumInfo copyWith preserves coverId and new metadata", () {
    final a = parseLmsAlbums(
      j("{\"result\":{\"albums_loop\":[{\"id\":1,\"album\":\"A\"}]}}"),
    ).single.copyWith(coverId: "abc", year: 2020, genre: "Pop");
    expect(a.coverId, "abc");
    expect(a.year, 2020);
    expect(a.genre, "Pop");
    expect(a.metaText, contains("2020"));
  });

  test("play command uses playlistcontrol track_id, not playlist play", () {
    expect(
      lmsPlayCommand("4425"),
      equals(<String>["playlistcontrol", "cmd:load", "track_id:4425"]),
    );
    expect(
      lmsPlayCommand("track_id:4425"),
      equals(<String>["playlistcontrol", "cmd:load", "track_id:4425"]),
    );
  });

  test("seek command uses LMS time, not unsupported seek", () {
    expect(lmsSeekCommand(120), equals(<String>["time", "120"]));
    expect(lmsSeekCommand(0), equals(<String>["time", "0"]));
  });

  test("queue and mode commands use supported LMS CLI", () {
    expect(
      lmsQueueCommand("4425"),
      equals(<String>["playlistcontrol", "cmd:add", "track_id:4425"]),
    );
    expect(
      lmsLoadTracksCommand(<String>["4425", "4426", "4427"], playIndex: 1),
      equals(<String>[
        "playlistcontrol",
        "cmd:load",
        "track_id:4425,4426,4427",
        "play_index:1",
      ]),
    );
    expect(
      lmsLoadTracksCommand(<String>["track_id:4425"]),
      equals(<String>["playlistcontrol", "cmd:load", "track_id:4425"]),
    );
    expect(
      lmsModeCommands(2, 1),
      equals(<List<String>>[
        <String>["playlist", "repeat", "2"],
        <String>["playlist", "shuffle", "1"],
      ]),
    );
  });

  test("combined album enrichment keeps first-genre-wins and miss behaviour", () {
    final albums = <AlbumInfo>[
      const AlbumInfo(id: "1", name: "甲"),
      const AlbumInfo(id: "2", name: "乙", genre: "原有"),
      const AlbumInfo(id: "3", name: "丙"),
    ];
    final tracks = parseLmsTracks(
      j(
        "{\"result\":{\"titles_loop\":["
        "{\"id\":11,\"title\":\"a1\",\"album\":\"甲\",\"genre\":\"爵士\"},"
        "{\"id\":12,\"title\":\"a2\",\"album\":\"甲\",\"genre\":\"古典\"},"
        "{\"id\":21,\"title\":\"b1\",\"album\":\"乙\",\"genre\":\"摇滚\"}]}}",
      ),
    );
    final enriched = applyLmsAlbumGenres(albums, tracks);
    expect(enriched.length, 3);
    // 与原实现一致：第一首带流派的曲目胜出并覆盖专辑原值；无命中保留原值。
    expect(enriched[0].genre, "爵士");
    expect(enriched[1].genre, "摇滚");
    expect(enriched[2].genre, "");
    // 输入对象未被修改（纯函数）。
    expect(albums[0].genre, "");
    expect(albums[1].genre, "原有");
  });

  test("representative tracks are one distinct id per album", () {
    final tracks = parseLmsTracks(
      j(
        "{\"result\":{\"titles_loop\":["
        "{\"id\":11,\"title\":\"a1\",\"album\":\"甲\"},"
        "{\"id\":12,\"title\":\"a2\",\"album\":\"甲\"},"
        "{\"id\":21,\"title\":\"b1\",\"album\":\"乙\"},"
        "{\"id\":22,\"title\":\"b2\",\"album\":\"乙\"},"
        "{\"id\":31,\"title\":\"c1\",\"album\":\"丙\"}]}}",
      ),
    );
    final picked = lmsRepresentativeTracks(tracks);
    expect(picked.length, 3);
    expect(picked, equals(<String, String>{"甲": "11", "乙": "21", "丙": "31"}));
  });
  test("parseLmsTracks reads LMS track numbers and technical fields", () {
    final root = j(
      "{\"result\":{\"titles_loop\":[{\"id\":1,\"title\":\"b\","
      "\"album\":\"[2019]A\",\"tracknum\":\"7\",\"year\":\"2020\","
      "\"filesize\":\"123\",\"url\":\"file:///music/CD2/07 b.flac\"}]}}",
    );
    final s = parseLmsTracks(root).single;
    expect(s.track, 7);
    expect(s.disc, 2);
    expect(s.year, 2020);
    expect(s.size, 123);
    expect(s.path, contains("CD2"));
    expect(s.trackText, "2-7");
  });

  test("sortLmsAlbumTracks orders by track number and keeps unknowns last", () {
    final songs = <SongInfo>[
      const SongInfo(id: "3", title: "t3", track: 3),
      const SongInfo(id: "1", title: "t1", track: 1),
      const SongInfo(id: "x", title: "no number"),
      const SongInfo(id: "2", title: "t2", track: 2),
    ];
    expect(
      sortLmsAlbumTracks(songs).map((s) => s.id).toList(),
      equals(<String>["1", "2", "3", "x"]),
    );
  });

  test("sortLmsAlbumTracks groups discs before track numbers", () {
    final songs = <SongInfo>[
      const SongInfo(id: "b1", title: "b1", disc: 2, track: 1),
      const SongInfo(id: "a3", title: "a3", disc: 1, track: 3),
      const SongInfo(id: "a1", title: "a1", disc: 1, track: 1),
    ];
    expect(
      sortLmsAlbumTracks(songs).map((s) => s.id).toList(),
      equals(<String>["a1", "a3", "b1"]),
    );
  });

test("parseLmsPlaylists reads saved playlist ids and names", () {
    final root = j(
      "{\"result\":{\"count\":2,\"playlists_loop\":["
      "{\"id\":11,\"playlist\":\"甲\"},"
      "{\"id\":12,\"name\":\"乙\"}]}}",
    );
    final lists = parseLmsPlaylists(root);
    expect(lists.map((p) => p.id).toList(), equals(<String>["11", "12"]));
    expect(lists.map((p) => p.name).toList(), equals(<String>["甲", "乙"]));
    expect(lists.first.source, "lms");
  });

  test("parseLmsPlaylistTracks extracts real track ids from playlist urls", () {
    final root = j(
      "{\"result\":{\"count\":2,\"playlisttracks_loop\":["
      "{\"id\":501,\"playlist index\":\"0\",\"title\":\"a\","
      "\"url\":\"track_id:4425\"},"
      "{\"id\":502,\"playlist index\":\"1\",\"title\":\"b\","
      "\"url\":\"track_id:4426\"}]}}",
    );
    final entries = parseLmsPlaylistTracks(root);
    expect(entries.length, 2);
    expect(entries.first.song.id, "4425");
    expect(entries.first.entryId, "501");
    expect(entries.first.index, 0);
    expect(entries.last.song.id, "4426");
    expect(entries.last.index, 1);
  });

  test("playlist tracks command requests the url tag", () {
    final cmd = lmsPlaylistTracksCommand("5038");
    expect(cmd, contains("playlist_id:5038"));
    expect(cmd.whereType<String>().where((part) => part.startsWith("tags:")).single,
        contains("u"));
  });

  test("playlist entry id is never used as a track id", () {
    final root = j(
      "{\"result\":{\"playlisttracks_loop\":["
      "{\"id\":5039,\"title\":\"Rolling in the Deep\"}]}}",
    );
    final entries = parseLmsPlaylistTracks(root);
    expect(entries.single.song.id, isEmpty);
    expect(entries.single.entryId, "5039");
  });

  test("playlist entries are enriched from the full track library", () {
    final root = j(
      "{\"result\":{\"playlisttracks_loop\":["
      "{\"id\":5039,\"playlist index\":\"0\",\"title\":\"a\","
      "\"url\":\"track_id:4871\"}]}}",
    );
    final entries = parseLmsPlaylistTracks(root);
    final tracks = <SongInfo>[
      const SongInfo(
        id: "4871",
        title: "Rolling in the Deep",
        artist: "Adele",
        album: "21",
        duration: 228,
      ),
    ];
    final merged = mergeLmsPlaylistTrackDetails(entries, tracks);
    expect(merged.single.song.artist, "Adele");
    expect(merged.single.song.album, "21");
    expect(merged.single.entryId, "5039");
    expect(merged.single.index, 0);
  });

  test("parseLmsPlayMode maps verified repeat values to UI modes", () {
    PlayMode? mode(String repeat, String shuffle) => parseLmsPlayMode(
          j(
            '{"result":{"playlist repeat":"$repeat","playlist shuffle":"$shuffle"}}',
          ),
        );
    expect(mode("0", "0"), PlayMode.sequential);
    expect(mode("1", "0"), PlayMode.loopOne);
    expect(mode("2", "0"), PlayMode.loopAll);
    expect(mode("0", "1"), PlayMode.shuffle);
    expect(mode("x", "0"), isNull);
    expect(lmsRepeatForPlayMode(PlayMode.loopOne), 1);
    expect(lmsRepeatForPlayMode(PlayMode.loopAll), 2);
    expect(lmsRepeatForPlayMode(PlayMode.sequential), 0);
    expect(lmsShuffleForPlayMode(PlayMode.shuffle), 1);
  });

}
