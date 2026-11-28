// Online lyric search: built-in QQ / NetEase / Kugou providers plus any
// user-defined lyric servers. Searching is explicit (the "更换歌词" action);
// normal playback only uses the music server's own lyrics.
import "dart:convert";
import "dart:io";

import "../core/services.dart";
import "../core/settings.dart";

class LyricHit {
  final String kind; // qq | netease | kugou | custom
  final String provider;
  final String id;
  final String accessKey;
  final String title;
  final String artist;
  final String album;
  final String customServerId;

  const LyricHit({
    required this.kind,
    required this.provider,
    required this.id,
    required this.title,
    this.accessKey = "",
    this.artist = "",
    this.album = "",
    this.customServerId = "",
  });

  String get label {
    final parts = <String>[if (artist.isNotEmpty) artist, if (album.isNotEmpty) album];
    return parts.isEmpty ? title : "$title · ${parts.join(" · ")}";
  }
}

Future<String> _get(
  String url, {
  Map<String, String> headers = const <String, String>{},
  Duration timeout = const Duration(seconds: 8),
}) async {
  final req = await httpClient.getUrl(Uri.parse(url)).timeout(timeout);
  req.headers.set(
    HttpHeaders.userAgentHeader,
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36",
  );
  headers.forEach((key, value) => req.headers.set(key, value));
  final resp = await req.close().timeout(timeout);
  final body = await utf8.decoder.bind(resp).join();
  if (resp.statusCode != 200) throw Exception("HTTP ${resp.statusCode}");
  return body;
}

String _query(String value) => Uri.encodeQueryComponent(value.trim());

String _fillTemplate(String template, Map<String, String> values) {
  return template.replaceAllMapped(
    RegExp(r"\{(query|id|accesskey)\}"),
    (m) => _query(values[m.group(1) ?? ""] ?? ""),
  );
}

List<Map<String, dynamic>> _songMaps(dynamic decoded) {
  if (decoded is List) {
    return decoded.whereType<Map<String, dynamic>>().toList();
  }
  if (decoded is! Map) return const <Map<String, dynamic>>[];
  final root = decoded as Map<String, dynamic>;
  final keys = <String>[
    "songs",
    "list",
    "data",
    "candidates",
    "result",
    "data.song",
  ];
  for (final key in keys) {
    final value = key.contains(".") && root[key.split(".").first] is Map
        ? (root[key.split(".").first] as Map)[key.split(".").last]
        : root[key];
    final nested = _songMaps(value);
    if (nested.isNotEmpty) return nested;
  }
  // QQ: data.song.list
  final data = root["data"];
  if (data is Map && data["song"] is Map && (data["song"] as Map)["list"] is List) {
    return _songMaps((data["song"] as Map)["list"]);
  }
  return const <Map<String, dynamic>>[];
}

String _textOf(dynamic value) {
  if (value == null) return "";
  if (value is List && value.isNotEmpty) return _textOf(value.first);
  if (value is Map) return _textOf(value["name"] ?? value["title"]);
  return value.toString();
}

String _decodeLyricContent(dynamic decoded) {
  var raw = "";
  if (decoded is Map<String, dynamic>) {
    raw = (decoded["lyric"] ?? decoded["lrc"] ?? decoded["content"] ?? "").toString();
    if (raw.isEmpty && decoded["data"] is Map) {
      raw = _decodeLyricContent(decoded["data"] as Map<String, dynamic>);
    }
  } else if (decoded is String) {
    raw = decoded;
  }
  raw = raw.trim();
  if (raw.isEmpty) return "";
  if (raw.contains("[") || raw.contains("\n")) {
    return raw.replaceFirst("\uFEFF", "");
  }
  try {
    return utf8.decode(base64.decode(raw)).replaceFirst("\uFEFF", "");
  } catch (_) {
    return raw;
  }
}

Future<List<LyricHit>> _qq(String title, String artist) async {
  final query = "$title $artist".trim();
  if (query.isEmpty) return const <LyricHit>[];
  final headers = <String, String>{"Referer": "https://y.qq.com/"};
  final body = await _get(
    "https://c.y.qq.com/soso/fcgi-bin/client_search_cp?w=${_query(query)}"
    "&format=json&n=8&p=1",
    headers: headers,
  );
  final songs = _songMaps(jsonDecode(body));
  return <LyricHit>[
    for (final song in songs.take(6))
      if (_textOf(song["songmid"]).isNotEmpty)
        LyricHit(
          kind: "qq",
          provider: "QQ 音乐",
          id: _textOf(song["songmid"]),
          title: _textOf(song["songname"]),
          artist: _textOf(song["singer"]),
          album: _textOf(song["albumname"]),
        ),
  ];
}

Future<List<LyricHit>> _netease(String title, String artist) async {
  final query = "$title $artist".trim();
  if (query.isEmpty) return const <LyricHit>[];
  final headers = <String, String>{"Referer": "https://music.163.com"};
  final body = await _get(
    "https://music.163.com/api/search/get?s=${_query(query)}"
    "&type=1&offset=0&limit=8",
    headers: headers,
  );
  final songs = _songMaps(jsonDecode(body));
  return <LyricHit>[
    for (final song in songs.take(6))
      if (_textOf(song["id"]).isNotEmpty)
        LyricHit(
          kind: "netease",
          provider: "网易云音乐",
          id: _textOf(song["id"]),
          title: _textOf(song["name"]),
          artist: _textOf(song["artists"]),
          album: _textOf(song["album"]),
        ),
  ];
}

Future<List<LyricHit>> _kugou(String title, String artist, int durationMs) async {
  final query = "$title $artist".trim();
  if (query.isEmpty) return const <LyricHit>[];
  final headers = <String, String>{"Referer": "https://www.kugou.com/"};
  final duration = durationMs > 0 ? "&duration=$durationMs" : "";
  final body = await _get(
    "https://lyrics.kugou.com/search?ver=1&man=yes&client=pc"
    "&keyword=${_query(query)}$duration",
    headers: headers,
  );
  final songs = _songMaps(jsonDecode(body));
  return <LyricHit>[
    for (final song in songs.take(6))
      if (_textOf(song["id"]).isNotEmpty)
        LyricHit(
          kind: "kugou",
          provider: "酷狗音乐",
          id: _textOf(song["id"]),
          accessKey: _textOf(song["accesskey"]),
          title: _textOf(song["song"]),
          artist: _textOf(song["singer"]),
        ),
  ];
}

Future<List<LyricHit>> _custom(
  LyricServer server,
  String title,
  String artist,
  String album,
) async {
  if (!server.enabled || server.searchUrl.isEmpty || server.lyricUrl.isEmpty) {
    return const <LyricHit>[];
  }
  final query = "$title $artist $album".trim();
  if (query.isEmpty) return const <LyricHit>[];
  final url = _fillTemplate(server.searchUrl, <String, String>{"query": query});
  final raw = await _get(url);
  dynamic decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    decoded = raw;
  }
  return <LyricHit>[
    for (final song in _songMaps(decoded).take(6))
      if (_textOf(song["id"] ?? song["mid"]).isNotEmpty)
        LyricHit(
          kind: "custom",
          provider: server.name,
          id: _textOf(song["id"] ?? song["mid"]),
          accessKey: _textOf(song["accesskey"]),
          title: _textOf(song["title"] ?? song["name"]),
          artist: _textOf(song["artist"]),
          album: _textOf(song["album"]),
          customServerId: server.id,
        ),
  ];
}

/// Searches all configured sources in parallel. A failing provider is ignored
/// so one broken endpoint never blocks the picker.
Future<List<LyricHit>> searchOnlineLyrics({
  required String title,
  String artist = "",
  String album = "",
  int durationMs = 0,
  List<LyricServer> servers = const <LyricServer>[],
}) async {
  final tasks = <Future<List<LyricHit>>>[
    _qq(title, artist).catchError((_) => <LyricHit>[]),
    _netease(title, artist).catchError((_) => <LyricHit>[]),
    _kugou(title, artist, durationMs).catchError((_) => <LyricHit>[]),
    for (final server in servers)
      _custom(server, title, artist, album).catchError((_) => <LyricHit>[]),
  ];
  final groups = await Future.wait(tasks);
  final seen = <String>{};
  final out = <LyricHit>[];
  for (final hits in groups) {
    for (final hit in hits) {
      final key = "${hit.kind}:${hit.id}";
      if (seen.add(key)) out.add(hit);
    }
  }
  return out;
}

/// Downloads the LRC text for one search result chosen by the user.
Future<String> fetchOnlineLyricText(
  LyricHit hit, {
  List<LyricServer> servers = const <LyricServer>[],
}) async {
  switch (hit.kind) {
    case "qq":
      final body = await _get(
        "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg"
        "?songmid=${_query(hit.id)}&format=json&nobase64=1",
        headers: const <String, String>{"Referer": "https://y.qq.com/"},
      );
      return _decodeLyricContent(jsonDecode(body));
    case "netease":
      final body = await _get(
        "https://music.163.com/api/song/lyric?id=${_query(hit.id)}"
        "&lv=1&kv=1&tv=-1",
        headers: const <String, String>{"Referer": "https://music.163.com"},
      );
      return _decodeLyricContent(jsonDecode(body));
    case "kugou":
      final body = await _get(
        "https://lyrics.kugou.com/download?ver=1&client=pc"
        "&id=${_query(hit.id)}&accesskey=${_query(hit.accessKey)}"
        "&fmt=lrc&charset=utf8",
        headers: const <String, String>{"Referer": "https://www.kugou.com/"},
      );
      return _decodeLyricContent(jsonDecode(body));
    case "custom":
      final server = servers.firstWhere(
        (s) => s.id == hit.customServerId,
        orElse: () => const LyricServer(id: "", name: "", searchUrl: "", lyricUrl: ""),
      );
      if (server.lyricUrl.isEmpty) return "";
      final url = _fillTemplate(server.lyricUrl, <String, String>{
        "id": hit.id,
        "accesskey": hit.accessKey,
        "query": "${hit.title} ${hit.artist}".trim(),
      });
      final raw = await _get(url);
      try {
        return _decodeLyricContent(jsonDecode(raw));
      } catch (_) {
        return raw.replaceFirst("\uFEFF", "");
      }
    default:
      return "";
  }
}
