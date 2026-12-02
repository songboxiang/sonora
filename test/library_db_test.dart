import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:sonora/core/library_db.dart";
import "package:sonora/core/models.dart";

void main() {
  late Directory dir;
  late LibraryDb db;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync("sonora_library_db_test_");
    db = LibraryDb(path: "${dir.path}/library.sqlite");
  });

  tearDown(() async {
    await db.close();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Map<String, dynamic> album(String id, String name) =>
      AlbumInfo(id: id, name: name, artist: "artist-$id").toJson();

  Map<String, dynamic> song(String id, String albumId, String title) =>
      <String, dynamic>{
        ...SongInfo(id: id, title: title, album: title).toJson(),
        "albumId": albumId,
      };

  test("production mirror path lives in app-owned Application Support", () {
    expect(libraryDb.path, contains("Application Support/Sonora"));
    expect(libraryDb.path, isNot(contains("/Caches/")));
  });

  test("replaceServer stores entities, sync token and counts", () async {
    await db.replaceServer(
      "nav-1",
      albums: <Map<String, dynamic>>[album("a1", "One"), album("a2", "Two")],
      songs: <Map<String, dynamic>>[song("s1", "a1", "Track")],
      scanToken: "1764700000",
      lastSyncMs: 12345,
    );

    final albums = await db.readAlbums("nav-1");
    final songs = await db.readSongs("nav-1");
    final state = await db.syncState("nav-1");

    expect(albums.map((a) => a["id"]), <String>["a1", "a2"]);
    expect(albums.first["name"], "One");
    expect(songs.single["id"], "s1");
    expect(songs.single["albumId"], "a1");
    expect(state!.scanToken, "1764700000");
    expect(state.lastSyncMs, 12345);
    expect(state.albumCount, 2);
    expect(state.songCount, 1);
    expect(state.hasSynced, isTrue);
  });

  test("servers are isolated and can be cleared independently", () async {
    await db.replaceServer(
      "nav-1",
      albums: <Map<String, dynamic>>[album("a1", "One")],
      scanToken: "t1",
    );
    await db.replaceServer(
      "nav-2",
      albums: <Map<String, dynamic>>[album("b1", "Other")],
      scanToken: "t2",
    );

    expect((await db.readAlbums("nav-1")).length, 1);
    expect((await db.readAlbums("nav-2")).length, 1);

    final removed = await db.clearMetadata(serverId: "nav-1");
    expect(removed, 1);
    expect(await db.syncState("nav-1"), isNull);
    expect((await db.readAlbums("nav-1")).isEmpty, isTrue);
    expect((await db.readAlbums("nav-2")).single["id"], "b1");

    final stats = await db.stats();
    expect(stats.albums, 1);
    expect(stats.servers, 1);
    expect(stats.bytes, greaterThan(0));
  });

  test("upsertAlbums applies incremental changes and prunes stale ids", () async {
    await db.replaceServer(
      "nav-1",
      albums: <Map<String, dynamic>>[album("a1", "One"), album("a2", "Two")],
      scanToken: "old",
    );

    await db.upsertAlbums(
      "nav-1",
      <Map<String, dynamic>>[album("a1", "One renamed"), album("a3", "Three")],
      keepIds: <String>{"a1", "a3"},
      scanToken: "new",
      lastSyncMs: 999,
    );

    final ids = (await db.readAlbums("nav-1"))
        .map((a) => a["id"] as String)
        .toList();
    expect(ids, <String>["a1", "a3"]);
    final first = (await db.readAlbums("nav-1")).firstWhere((a) => a["id"] == "a1");
    expect(first["name"], "One renamed");
    final state = await db.syncState("nav-1");
    expect(state!.scanToken, "new");
    expect(state.lastSyncMs, 999);
    expect(state.albumCount, 2);
  });

  test("corrupt database is quarantined instead of breaking startup", () async {
    final file = File("${dir.path}/library.sqlite");
    await file.writeAsString("not a sqlite database");
    final recovered = LibraryDb(path: file.path);

    await recovered.replaceServer(
      "nav-1",
      albums: <Map<String, dynamic>>[album("a1", "One")],
      scanToken: "after-recovery",
    );

    expect((await recovered.readAlbums("nav-1")).single["id"], "a1");
    expect((await recovered.syncState("nav-1"))!.scanToken, "after-recovery");
    expect(
      dir.listSync().any((f) => f.path.contains(".corrupt.")),
      isTrue,
    );
    await recovered.close();
  });
}
