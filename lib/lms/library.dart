import "../core/models.dart";
import "../core/services.dart";
import "protocol.dart";

/// LMS 曲库的纯解析与服务函数。GUI 和 CLI 共用，避免两套接口理解。

Map<String, dynamic>? _asMap(dynamic v) {
  if (v is Map<String, dynamic>) return v;
  if (v is Map) return Map<String, dynamic>.from(v);
  return null;
}

List<dynamic> _asList(dynamic v) => v is List ? v : const <dynamic>[];

String _str(dynamic v) => v == null ? "" : v.toString();

int _seconds(dynamic v) {
  if (v is num) return v.round();
  return double.tryParse(v.toString())?.round() ??
      int.tryParse(v.toString()) ??
      0;
}

int _int(dynamic v) {
  if (v is num) return v.round();
  return int.tryParse(v.toString()) ?? 0;
}

/// `albums 0 N album` → albums_loop。
List<AlbumInfo> parseLmsAlbums(Map<String, dynamic> root, {String base = ""}) {
  final loop = _asList(lmsResult(root)["albums_loop"]);
  return loop.map((e) {
    final m = _asMap(e) ?? <String, dynamic>{};
    final coverId = _str(m["coverid"] ?? m["artwork_track_id"]);
    return AlbumInfo(
      id: _str(m["id"]),
      name: _str(m["album"]).isEmpty
          ? _str(m["favorites_title"])
          : _str(m["album"]),
      artist: _str(m["artist"] ?? m["albumartist"]).isEmpty
          ? _artistFromFavorites(_str(m["favorites_url"]))
          : _str(m["artist"] ?? m["albumartist"]),
      coverUrl: coverId.isEmpty || base.isEmpty
          ? ""
          : "$base/music/$coverId/cover",
      year: _yearFromAlbumName(_str(m["album"])),
      genre: _str(m["genre"]),
    );
  }).toList();
}

/// LMS favorites_url stores the contributor as a URL-encoded query value.
String _artistFromFavorites(String url) {
  if (url.isEmpty) return "";
  final m = RegExp(r"contributor\.name=([^&]+)").firstMatch(url);
  if (m == null) return "";
  final raw = m.group(1) ?? "";
  try {
    return Uri.decodeComponent(raw);
  } catch (_) {
    return raw;
  }
}

/// LMS album titles often begin with [YYYY]; use that as the grouping year.
int _yearFromAlbumName(String name) {
  final m = RegExp(r"^\[(\d{4})\]").firstMatch(name.trimLeft());
  if (m == null) return 0;
  return int.tryParse(m.group(1) ?? "") ?? 0;
}

/// `tracks 0 N tags:lagdctyJfu` → titles_loop。LMS 默认只返回基础字段，
/// 必须显式请求 tags 才会带出 tracknum / coverid / filesize / url 等扩展字段。
/// 旧服务器忽略 tags 时保持兼容：编号缺失则排序时维持原顺序。
List<SongInfo> parseLmsTracks(Map<String, dynamic> root, {String base = ""}) {
  final loop = _asList(lmsResult(root)["titles_loop"]);
  return loop.map((e) {
    final m = _asMap(e) ?? <String, dynamic>{};
    final coverId = _str(m["coverid"] ?? m["artwork_track_id"]);
    final rawYear = _int(m["year"]);
    return SongInfo(
      id: _str(m["id"]),
      title: _str(m["title"]),
      artist: _str(m["artist"] ?? m["trackartist"]),
      album: _str(m["album"]),
      duration: _seconds(m["duration"]),
      coverUrl: coverId.isEmpty || base.isEmpty
          ? ""
          : "$base/music/$coverId/cover",
      genre: _str(m["genre"]),
      year: rawYear > 0 ? rawYear : _yearFromAlbumName(_str(m["album"])),
      track: _int(m["tracknum"] ?? m["track"]),
      disc: _int(m["disc"] ?? m["discnumber"] ?? _discFromUrl(_str(m["url"]))),
      path: _str(m["url"] ?? m["path"]),
      size: _int(m["filesize"] ?? m["size"]),
    );
  }).toList();
}

/// 部分 LMS 版本没有 disc tag，但曲目 URL 里保留 `CD1` / `Disc 2` 目录。
int _discFromUrl(String url) {
  final m = RegExp(r"(?:CD|Disc|disc)\s*(\d+)").firstMatch(url);
  return m == null ? 0 : (int.tryParse(m.group(1) ?? "") ?? 0);
}

/// 按碟号 + 曲目编号排序专辑曲目；编号相同的保持服务器原顺序。
/// 无编号的曲目统一排在末尾，避免旧服务器缺字段时打乱既有顺序。
List<SongInfo> sortLmsAlbumTracks(List<SongInfo> songs) {
  const missing = 1 << 30;
  final indexed = songs.asMap().entries.toList();
  indexed.sort((a, b) {
    final sa = a.value;
    final sb = b.value;
    final discA = sa.disc > 0 ? sa.disc : 0;
    final discB = sb.disc > 0 ? sb.disc : 0;
    final trackA = sa.track > 0 ? sa.track : missing;
    final trackB = sb.track > 0 ? sb.track : missing;
    final d = discA.compareTo(discB);
    if (d != 0) return d;
    final t = trackA.compareTo(trackB);
    if (t != 0) return t;
    return a.key.compareTo(b.key);
  });
  return indexed.map((e) => e.value).toList();
}

/// `artists 0 N` → artists_loop。
List<ArtistInfo> parseLmsArtists(Map<String, dynamic> root) {
  final loop = _asList(lmsResult(root)["artists_loop"]);
  return loop.map((e) {
    final m = _asMap(e) ?? <String, dynamic>{};
    return ArtistInfo(
      id: _str(m["id"]),
      name: _str(m["artist"]),
      albumCount: 0,
    );
  }).toList();
}

/// `genres 0 N` → genres_loop。
List<GenreInfo> parseLmsGenres(Map<String, dynamic> root) {
  final loop = _asList(lmsResult(root)["genres_loop"]);
  return loop.map((e) {
    final m = _asMap(e) ?? <String, dynamic>{};
    return GenreInfo(name: _str(m["genre"]));
  }).toList();
}

/// LMS ignores server-side artist/genre filters on the current build, so
/// grouping the already fetched catalogue locally is the stable path.
List<ArtistInfo> groupAlbumsByArtist(List<AlbumInfo> albums) {
  final groups = <String, int>{};
  for (final a in albums) {
    final key = a.artist.trim();
    if (key.isEmpty) continue;
    groups[key] = (groups[key] ?? 0) + 1;
  }
  final out = groups.entries
      .map((e) => ArtistInfo(id: e.key, name: e.key, albumCount: e.value))
      .toList();
  out.sort((a, b) => a.name.compareTo(b.name));
  return out;
}

List<GenreInfo> groupAlbumsByGenre(List<AlbumInfo> albums) {
  final groups = <String, int>{};
  for (final a in albums) {
    final key = a.genre.trim();
    if (key.isEmpty) continue;
    groups[key] = (groups[key] ?? 0) + 1;
  }
  final out = groups.entries
      .map((e) => GenreInfo(name: e.key, albumCount: e.value))
      .toList();
  out.sort((a, b) => a.name.compareTo(b.name));
  return out;
}

Map<int, List<AlbumInfo>> groupAlbumsByYear(List<AlbumInfo> albums) {
  final out = <int, List<AlbumInfo>>{};
  for (final a in albums) {
    if (a.year <= 0) continue;
    out.putIfAbsent(a.year, () => <AlbumInfo>[]).add(a);
  }
  return out;
}

List<AlbumInfo> albumsForArtist(List<AlbumInfo> albums, String artist) =>
    albums.where((a) => a.artist == artist).toList();

List<AlbumInfo> albumsForGenre(List<AlbumInfo> albums, String genre) =>
    albums.where((a) => a.genre == genre).toList();

List<AlbumInfo> albumsForYear(List<AlbumInfo> albums, int year) =>
    albums.where((a) => a.year == year).toList();

Future<List<AlbumInfo>> fetchLmsAlbums(
  LmsTarget target, {
  int count = 200,
  void Function(String)? onError,
}) async {
  final root = await lmsRpc(target, [
    "",
    ["albums", 0, count, "album"],
  ], onError: onError);
  if (root == null) return const <AlbumInfo>[];
  return parseLmsAlbums(root, base: target.baseUrl);
}

/// LMS 的 `albumtracks` 在部分服务器上会直接断连，`tracks` 带过滤参数也常被忽略；
/// 因此取全量后在本地按专辑名过滤，结果稳定且可复现。
/// `tags:lagdctyJfu` 让 LMS 返回曲目编号、封面、文件大小等扩展字段，
/// 专辑展开时按碟号 + tracknum 排序，与服务器曲目编号一致。
const String _lmsTrackTags = "lagdctyJfu";

Future<List<SongInfo>> fetchLmsTracks(
  LmsTarget target, {
  int count = 2000,
  String? album,
  void Function(String)? onError,
}) async {
  final root = await lmsRpc(target, [
    "",
    ["tracks", 0, count, "tags:$_lmsTrackTags"],
  ], onError: onError);
  if (root == null) return const <SongInfo>[];
  final all = parseLmsTracks(root, base: target.baseUrl);
  if (album == null || album.isEmpty) return all;
  return sortLmsAlbumTracks(
    all.where((s) => s.album == album).toList(),
  );
}

/// LMS exposes cover art id only through `songinfo ... tags:Gc`, never in
/// albums_loop or titles_loop. Fetch one representative track per album and
/// decorate both album and its songs with a cover id.
Future<List<AlbumInfo>> enrichLmsAlbumsWithCovers(
  LmsTarget target,
  List<AlbumInfo> albums, {
  int concurrency = 6,
  void Function(String)? onError,
}) async {
  if (albums.isEmpty) return albums;
  // `tracks 0 N <album>` ignores the search term on this LMS build, so every
  // album resolved to the same first track and therefore the same cover.
  // Fetch the catalogue once and pick a real representative per album.
  final tracks = await fetchLmsTracks(target, count: 3000, onError: onError);
  if (tracks.isEmpty) return albums;
  final representative = lmsRepresentativeTracks(tracks);
  final coverByAlbum = <String, String>{};
  final keys = representative.keys.toList();
  var cursor = 0;
  final workers = List.generate(concurrency, (_) async {
    while (cursor < keys.length) {
      final name = keys[cursor++];
      final cid = await lmsTrackCoverId(
        target,
        representative[name] ?? "",
        onError: onError,
      );
      if (cid.isNotEmpty) coverByAlbum[name] = cid;
    }
  });
  await Future.wait(workers);
  return albums.map((a) {
    final cid = coverByAlbum[a.name] ?? "";
    return cid.isEmpty ? a : a.copyWith(coverId: cid);
  }).toList();
}

/// Fetch the catalogue once and enrich albums with both genre and cover id.
///
/// The two older helpers each fetched `tracks 0 3000` on their own, so a single
/// library load transferred the full catalogue twice. This combined path keeps
/// identical results (first track with a genre wins; per-album cover lookup)
/// while halving the largest request on the library-load path.
Future<List<AlbumInfo>> enrichLmsAlbums(
  LmsTarget target,
  List<AlbumInfo> albums, {
  bool includeCovers = true,
  int count = 3000,
  int concurrency = 6,
  void Function(String)? onError,
}) async {
  if (albums.isEmpty) return albums;
  final tracks = await fetchLmsTracks(target, count: count, onError: onError);
  if (tracks.isEmpty) return albums;

  var result = applyLmsAlbumGenres(albums, tracks);
  if (!includeCovers) return result;

  final representative = lmsRepresentativeTracks(tracks);
  final coverByAlbum = <String, String>{};
  final keys = representative.keys.toList();
  var cursor = 0;
  final workers = List.generate(concurrency, (_) async {
    while (cursor < keys.length) {
      final name = keys[cursor++];
      final cid = await lmsTrackCoverId(
        target,
        representative[name] ?? "",
        onError: onError,
      );
      if (cid.isNotEmpty) coverByAlbum[name] = cid;
    }
  });
  await Future.wait(workers);
  result = result.map((a) {
    final cid = coverByAlbum[a.name] ?? "";
    return cid.isEmpty ? a : a.copyWith(coverId: cid);
  }).toList();
  return result;
}

/// Pure genre enrichment shared by [enrichLmsAlbums] and its legacy helper.
/// First track carrying a genre wins, matching the previous implementation.
List<AlbumInfo> applyLmsAlbumGenres(
  List<AlbumInfo> albums,
  List<SongInfo> tracks,
) {
  final genreByAlbum = <String, String>{};
  for (final t in tracks) {
    if (t.album.isEmpty || t.genre.isEmpty) continue;
    genreByAlbum.putIfAbsent(t.album, () => t.genre);
  }
  return albums.map((a) {
    final genre = genreByAlbum[a.name];
    return genre == null || genre.isEmpty ? a : a.copyWith(genre: genre);
  }).toList();
}

/// Parse the coverid from a songinfo response (tags:Gc).
String parseLmsCoverId(Map<String, dynamic> root) {
  final loop = _asList(lmsResult(root)["songinfo_loop"]);
  for (final e in loop) {
    final m = _asMap(e) ?? <String, dynamic>{};
    final cid = _str(m["coverid"] ?? m["artwork_track_id"]);
    if (cid.isNotEmpty) return cid;
  }
  return "";
}

/// Fetch coverid for a single track.
Future<String> lmsTrackCoverId(
  LmsTarget target,
  String trackId, {
  void Function(String)? onError,
}) async {
  if (trackId.isEmpty) return "";
  final root = await lmsRpc(target, [
    "",
    ["songinfo", 0, 100, "track_id:$trackId", "tags:Gc"],
  ], quiet: true, onError: onError);
  if (root == null) return "";
  return parseLmsCoverId(root);
}

/// LMS albums_loop has no genre, but titles_loop does. Enrich the album
/// list from a single full tracks fetch so the genre hierarchy is usable.
Future<List<AlbumInfo>> enrichLmsAlbumsWithGenres(
  LmsTarget target,
  List<AlbumInfo> albums, {
  int count = 3000,
  void Function(String)? onError,
}) async {
  if (albums.isEmpty) return albums;
  final tracks = await fetchLmsTracks(target, count: count, onError: onError);
  if (tracks.isEmpty) return albums;
  return applyLmsAlbumGenres(albums, tracks);
}

Future<List<ArtistInfo>> fetchLmsArtists(
  LmsTarget target, {
  int count = 500,
  void Function(String)? onError,
}) async {
  final root = await lmsRpc(target, [
    "",
    ["artists", 0, count],
  ], onError: onError);
  if (root == null) return const <ArtistInfo>[];
  return parseLmsArtists(root);
}

Future<List<GenreInfo>> fetchLmsGenres(
  LmsTarget target, {
  int count = 100,
  void Function(String)? onError,
}) async {
  final root = await lmsRpc(target, [
    "",
    ["genres", 0, count],
  ], onError: onError);
  if (root == null) return const <GenreInfo>[];
  return parseLmsGenres(root);
}

/// 让当前 LMS 播放器播放指定曲目 id。
/// LMS silently ignores `playlist play <numericId>` (that command expects a
/// URL). Loading through playlistcontrol with a `track_id:` item is the only
/// reliable way to play a library track; verified against a live server.
List<String> lmsPlayCommand(String trackId) {
  final item = trackId.startsWith("track_id:") ? trackId : "track_id:$trackId";
  return <String>["playlistcontrol", "cmd:load", item];
}

/// Pick one representative track id per album name, preserving server order.
Map<String, String> lmsRepresentativeTracks(List<SongInfo> tracks) {
  final out = <String, String>{};
  for (final t in tracks) {
    if (t.album.isEmpty || t.id.isEmpty) continue;
    out.putIfAbsent(t.album, () => t.id);
  }
  return out;
}

String _lmsTrackId(String id) =>
    id.startsWith("track_id:") ? id.substring("track_id:".length) : id;

/// Append a library track to the current play queue. `playlist add` treats
/// `track_id:X` as a URL and silently ignores it on LMS 9; playlistcontrol is
/// the only command that reliably appends database tracks.
List<String> lmsQueueCommand(String trackId) => <String>[
  "playlistcontrol",
  "cmd:add",
  "track_id:${_lmsTrackId(trackId)}",
];

/// Replace the whole play queue with the given library tracks in order.
/// `play_index` starts playback from that position without reloading the queue.
List<String> lmsLoadTracksCommand(
  List<String> trackIds, {
  int playIndex = 0,
}) {
  final ids = trackIds.map(_lmsTrackId).where((id) => id.isNotEmpty).join(",");
  return <String>[
    "playlistcontrol",
    "cmd:load",
    "track_id:$ids",
    if (playIndex > 0) "play_index:$playIndex",
  ];
}

/// LMS repeat: 0 off, 1 repeat current track, 2 repeat whole playlist.
/// shuffle: 0 off, 1 on. Verified against the LMS CLI documentation.
List<List<String>> lmsModeCommands(int repeat, int shuffle) =>
    <List<String>>[
      <String>["playlist", "repeat", repeat.toString()],
      <String>["playlist", "shuffle", shuffle.toString()],
    ];

/// LMS does not implement a seek player command; it is silently ignored.
/// The supported absolute jump is time SECONDS (verified on a live server).
List<String> lmsSeekCommand(int seconds) => <String>["time", seconds.toString()];

Future<bool> playLmsTrack(
  LmsTarget target,
  String playerId,
  String trackId, {
  void Function(String)? onError,
}) async {
  if (playerId.isEmpty || trackId.isEmpty) return false;
  final root = await lmsRpc(target, [
    playerId,
    lmsPlayCommand(trackId),
  ], onError: onError);
  return root != null;
}

/// ---- Saved playlists ---------------------------------------------------
/// LMS uses the plural `playlists` CLI family. The singular `playlist tracks`
/// closes the connection on this server, so never use it for saved playlists.

List<PlaylistInfo> parseLmsPlaylists(Map<String, dynamic> root) {
  final loop = _asList(lmsResult(root)["playlists_loop"]);
  return loop.map((e) {
    final m = _asMap(e) ?? <String, dynamic>{};
    final name = _str(m["playlist"] ?? m["name"] ?? m["favorites_title"]);
    if (name.isEmpty) return null;
    return PlaylistInfo(id: _str(m["id"]), name: name, source: "lms");
  }).whereType<PlaylistInfo>().toList();
}

Future<List<PlaylistInfo>> fetchLmsPlaylists(
  LmsTarget target, {
  void Function(String)? onError,
}) async {
  final root = await lmsRpc(target, [
    "",
    ["playlists", 0, 500, "tags:u"],
  ], onError: onError);
  return root == null ? const <PlaylistInfo>[] : parseLmsPlaylists(root);
}

/// `playlists tracks 0 N playlist_id:X` → playlisttracks_loop. The `id` field
/// is the playlist entry id, not the track id; the real track id lives in
/// `url` as `track_id:<id>`.
List<PlaylistEntry> parseLmsPlaylistTracks(
  Map<String, dynamic> root, {
  String base = "",
}) {
  final loop = _asList(lmsResult(root)["playlisttracks_loop"]);
  return loop.asMap().entries.map((e) {
    final m = _asMap(e.value) ?? <String, dynamic>{};
    final url = _str(m["url"]);
    final match = RegExp(r"track_id:(\d+)").firstMatch(url);
    final trackId = match?.group(1) ?? "";
    final coverId = _str(m["coverid"] ?? m["artwork_track_id"]);
    final song = SongInfo(
      // `id` here is the playlist-entry id, never a library track id.
      // Without a `url:track_id:` tag the entry simply has no playable id.
      id: trackId,
      title: _str(m["title"]),
      artist: _str(m["artist"]),
      album: _str(m["album"]),
      duration: _seconds(m["duration"]),
      genre: _str(m["genre"]),
      year: _int(m["year"]),
      track: _int(m["tracknum"]),
      coverUrl: coverId.isEmpty || base.isEmpty
          ? ""
          : "$base/music/$coverId/cover",
    );
    return PlaylistEntry(
      song: song,
      entryId: _str(m["id"]),
      index: _int(m["playlist index"] ?? e.key),
    );
  }).toList();
}

/// Enrich saved-playlist entries with the full library metadata. LMS returns
/// only the title and `url:track_id:` for `playlists tracks`, even when tags
/// are requested, so artist/album/duration/cover come from the track library.
List<PlaylistEntry> mergeLmsPlaylistTrackDetails(
  List<PlaylistEntry> entries,
  List<SongInfo> tracks,
) {
  if (entries.isEmpty) return const <PlaylistEntry>[];
  final byId = <String, SongInfo>{};
  for (final song in tracks) {
    if (song.id.isNotEmpty) byId.putIfAbsent(song.id, () => song);
  }
  return entries
      .map(
        (e) => PlaylistEntry(
          song: byId[e.song.id] ?? e.song,
          entryId: e.entryId,
          index: e.index,
        ),
      )
      .toList(growable: false);
}

/// Command used to read a saved playlist's entries. The `u` tag is required
/// to get `url:track_id:<id>`; without it only playlist-entry ids are sent.
List<Object> lmsPlaylistTracksCommand(String playlistId) => <Object>[
  "playlists",
  "tracks",
  0,
  2000,
  "playlist_id:$playlistId",
  "tags:$_lmsTrackTags",
];

Future<List<PlaylistEntry>> fetchLmsPlaylistTracks(
  LmsTarget target,
  String playlistId, {
  void Function(String)? onError,
}) async {
  // `tags:...u` is mandatory: without the `u` tag LMS omits the url field and
  // the response only carries playlist-entry ids, which cannot be played.
  final root = await lmsRpc(target, [
    "",
    lmsPlaylistTracksCommand(playlistId),
  ], onError: onError);
  if (root == null) return const <PlaylistEntry>[];
  final entries = parseLmsPlaylistTracks(root, base: target.baseUrl);
  if (entries.isEmpty) return const <PlaylistEntry>[];
  final tracks = await fetchLmsTracks(target, onError: onError);
  return mergeLmsPlaylistTrackDetails(entries, tracks);
}

/// Returns the new playlist id, or "" on failure. If a playlist with the
/// same name exists LMS returns `overwritten_playlist_id` instead.
Future<String> createLmsPlaylist(
  LmsTarget target,
  String name, {
  void Function(String)? onError,
}) async {
  final root = await lmsRpc(target, [
    "",
    ["playlists", "new", "name:$name"],
  ], onError: onError);
  if (root == null) return "";
  final r = lmsResult(root);
  return _str(r["playlist_id"] ?? r["overwritten_playlist_id"]);
}

Future<bool> renameLmsPlaylist(
  LmsTarget target,
  String playlistId,
  String newName, {
  void Function(String)? onError,
}) async {
  final root = await lmsRpc(target, [
    "",
    [
      "playlists",
      "rename",
      "playlist_id:$playlistId",
      "newname:$newName",
    ],
  ], onError: onError);
  return root != null;
}

Future<bool> deleteLmsPlaylist(
  LmsTarget target,
  String playlistId, {
  void Function(String)? onError,
}) async {
  final root = await lmsRpc(target, [
    "",
    ["playlists", "delete", "playlist_id:$playlistId"],
  ], onError: onError);
  return root != null;
}

Future<bool> addLmsPlaylistTrack(
  LmsTarget target,
  String playlistId,
  SongInfo song, {
  void Function(String)? onError,
}) async {
  final root = await lmsRpc(target, [
    "",
    [
      "playlists",
      "edit",
      "cmd:add",
      "playlist_id:$playlistId",
      "title:${song.title}",
      "url:track_id:${song.id}",
    ],
  ], onError: onError);
  return root != null;
}

Future<bool> removeLmsPlaylistTrack(
  LmsTarget target,
  String playlistId,
  int index, {
  void Function(String)? onError,
}) async {
  final root = await lmsRpc(target, [
    "",
    [
      "playlists",
      "edit",
      "cmd:delete",
      "playlist_id:$playlistId",
      "index:$index",
    ],
  ], onError: onError);
  return root != null;
}
