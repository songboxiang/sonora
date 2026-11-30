import "dart:convert";

import "metadata_cache.dart";
import "services.dart";

/// Metadata collected from public sources when the music server has no data.
/// Server-provided fields always win: the UI only calls this on demand.
class ScrapedMetadata {
  const ScrapedMetadata({
    this.artist = "",
    this.album = "",
    this.artistBio = "",
    this.albumNote = "",
    this.trackNote = "",
    this.artistImageUrl = "",
    this.source = "",
  });

  final String artist;
  final String album;
  final String artistBio;
  final String albumNote;
  final String trackNote;
  final String artistImageUrl;
  final String source;

  bool get isEmpty =>
      artistBio.isEmpty &&
      albumNote.isEmpty &&
      trackNote.isEmpty &&
      artistImageUrl.isEmpty;

  ScrapedMetadata copyWith({
    String? artistBio,
    String? albumNote,
    String? trackNote,
    String? artistImageUrl,
    String? source,
  }) {
    return ScrapedMetadata(
      artist: artist,
      album: album,
      artistBio: artistBio ?? this.artistBio,
      albumNote: albumNote ?? this.albumNote,
      trackNote: trackNote ?? this.trackNote,
      artistImageUrl: artistImageUrl ?? this.artistImageUrl,
      source: source ?? this.source,
    );
  }

  /// Fill only the blanks; never overwrite data already collected.
  ScrapedMetadata merge(ScrapedMetadata other) {
    final sources = <String>{
      if (source.isNotEmpty) source,
      if (other.source.isNotEmpty) other.source,
    };
    return ScrapedMetadata(
      artist: artist.isNotEmpty ? artist : other.artist,
      album: album.isNotEmpty ? album : other.album,
      artistBio: artistBio.isNotEmpty ? artistBio : other.artistBio,
      albumNote: albumNote.isNotEmpty ? albumNote : other.albumNote,
      trackNote: trackNote.isNotEmpty ? trackNote : other.trackNote,
      artistImageUrl:
          artistImageUrl.isNotEmpty ? artistImageUrl : other.artistImageUrl,
      source: sources.join(" · "),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        "artist": artist,
        "album": album,
        "artistBio": artistBio,
        "albumNote": albumNote,
        "trackNote": trackNote,
        "artistImageUrl": artistImageUrl,
        "source": source,
      };

  factory ScrapedMetadata.fromJson(Map<String, dynamic> m) => ScrapedMetadata(
        artist: (m["artist"] ?? "").toString(),
        album: (m["album"] ?? "").toString(),
        artistBio: (m["artistBio"] ?? "").toString(),
        albumNote: (m["albumNote"] ?? "").toString(),
        trackNote: (m["trackNote"] ?? "").toString(),
        artistImageUrl: (m["artistImageUrl"] ?? "").toString(),
        source: (m["source"] ?? "").toString(),
      );
}

/// Conservative HTML-to-text conversion; enough for Douban summary blocks.
String stripScrapedHtml(String raw) {
  var text = raw
      .replaceAll(RegExp(r"<script[\s\S]*?</script>", caseSensitive: false), " ")
      .replaceAll(RegExp(r"<style[\s\S]*?</style>", caseSensitive: false), " ")
      .replaceAll(RegExp(r"<br\s*/?>", caseSensitive: false), "\n")
      .replaceAll(RegExp(r"<[^>]+>"), " ")
      .replaceAll("&nbsp;", " ")
      .replaceAll("&amp;", "&")
      .replaceAll("&quot;", '"')
      .replaceAll("&#39;", "'");
  text = text.replaceAll(RegExp(r"[ \t]+"), " ");
  text = text.replaceAll(RegExp(r" +\n"), "\n");
  text = text.replaceAll(RegExp(r"\n\s*\n+"), "\n");
  return text.trim();
}

/// Douban music search pages link to subject ids such as /subject/2040621/.
List<String> parseDoubanSubjectIds(String html) {
  final ids = <String>{};
  for (final m in RegExp(r"music\.douban\.com/subject/(\d+)").allMatches(html)) {
    ids.add(m.group(1)!);
  }
  return ids.toList();
}

ScrapedMetadata parseDoubanSubject(String html) {
  String field(String property) {
    final m = RegExp(
      '<[^>]*property="$property"[^>]*>([\\s\\S]*?)</',
      caseSensitive: false,
    ).firstMatch(html);
    return m == null ? "" : stripScrapedHtml(m.group(1) ?? "");
  }

  final summary = field("v:summary");
  final reviewed = field("v:itemreviewed");
  return ScrapedMetadata(
    artistBio: reviewed,
    albumNote: summary,
    source: "豆瓣音乐",
  );
}

ScrapedMetadata parseMusicBrainzRecording(Map<String, dynamic> root) {
  final list = root["recordings"];
  if (list is! List || list.isEmpty) return const ScrapedMetadata();
  final first = list.first;
  if (first is! Map) return const ScrapedMetadata();
  final credits = first["artist-credit"];
  String artist = "";
  if (credits is List && credits.isNotEmpty && credits.first is Map) {
    artist = (credits.first as Map)["artist"]?["name"]?.toString() ?? "";
  }
  final releases = first["releases"];
  String album = "";
  if (releases is List && releases.isNotEmpty && releases.first is Map) {
    album = (releases.first as Map)["title"]?.toString() ?? "";
  }
  final tags = first["tags"];
  final label = <String>[];
  if (tags is List) {
    for (final t in tags.take(5)) {
      if (t is! Map) continue;
      final name = t["name"]?.toString() ?? "";
      if (name.isNotEmpty) label.add(name);
    }
  }
  final parts = <String>[
    if (artist.isNotEmpty) "艺人：$artist",
    if (album.isNotEmpty) "专辑：$album",
    if (label.isNotEmpty) "标签：${label.join("、")}",
    "来源：MusicBrainz",
  ];
  return ScrapedMetadata(
    artist: artist,
    album: album,
    trackNote: parts.join(" · "),
    source: "MusicBrainz",
  );
}

/// Wikipedia REST summary supplies a short bio and an avatar thumbnail.
ScrapedMetadata parseWikipediaSummary(Map<String, dynamic> root) {
  final extract = (root["extract"] ?? "").toString().trim();
  final thumb = root["thumbnail"]?["source"] ??
      root["originalimage"]?["source"] ??
      "";
  return ScrapedMetadata(
    artistBio: extract,
    artistImageUrl: thumb.toString(),
    source: "维基百科",
  );
}

Future<String?> _fetchText(String url) async {
  try {
    final req = await httpClient
        .getUrl(Uri.parse(url))
        .timeout(const Duration(seconds: 8));
    req.headers.set(
      "user-agent",
      "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) Sonora/2.10 "
      "(metadata lookup)",
    );
    req.headers.set("accept-language", "zh-CN,zh;q=0.9,en;q=0.8");
    final resp = await req.close().timeout(const Duration(seconds: 8));
    if (resp.statusCode != 200) {
      await resp.drain<void>();
      return null;
    }
    return await utf8.decoder.bind(resp).join();
  } catch (_) {
    return null;
  }
}

/// On-demand metadata lookup. Sources are tried in order and each failure is
/// ignored; a later source fills only what earlier ones left blank.
Future<ScrapedMetadata> scrapeMetadata({
  String artist = "",
  String album = "",
  String title = "",
  bool force = false,
}) async {
  final query = <String>[title, artist, album].where((s) => s.isNotEmpty).join("|");
  if (query.isEmpty) return const ScrapedMetadata();
  final key = "scrape:$query";
  if (!force) {
    final cached = metadataCache.read<Map<String, dynamic>>(key);
    if (cached != null) return ScrapedMetadata.fromJson(cached);
  }

  var result = ScrapedMetadata(artist: artist, album: album);

  if (album.isNotEmpty) {
    final searchUrl =
        "https://search.douban.com/music/subject_search?search_text=${Uri.encodeQueryComponent("$album $artist".trim())}";
    final searchHtml = await _fetchText(searchUrl);
    final ids = searchHtml == null
        ? const <String>[]
        : parseDoubanSubjectIds(searchHtml);
    if (ids.isNotEmpty) {
      final subjectHtml =
          await _fetchText("https://music.douban.com/subject/${ids.first}/");
      if (subjectHtml != null) {
        result = result.merge(parseDoubanSubject(subjectHtml));
      }
    }
  }

  if (title.isNotEmpty || artist.isNotEmpty) {
    final queryText = <String>[
      if (artist.isNotEmpty) 'artist:"$artist"',
      if (title.isNotEmpty) 'recording:"$title"',
    ].join(" AND ");
    final url = "https://musicbrainz.org/ws/2/recording/?query=${Uri.encodeQueryComponent(queryText)}&fmt=json&limit=3";
    final body = await _fetchText(url);
    if (body != null) {
      try {
        final decoded = jsonDecode(body);
        if (decoded is Map<String, dynamic>) {
          result = result.merge(parseMusicBrainzRecording(decoded));
        }
      } catch (_) {}
    }
  }

  final who = artist.isNotEmpty ? artist : album;
  if (who.isNotEmpty) {
    final body = await _fetchText(
      "https://zh.wikipedia.org/api/rest_v1/page/summary/${Uri.encodeComponent(who)}",
    );
    if (body != null) {
      try {
        final decoded = jsonDecode(body);
        if (decoded is Map<String, dynamic>) {
          final wiki = parseWikipediaSummary(decoded);
          result = result.merge(
            ScrapedMetadata(
              artistBio: wiki.artistBio,
              artistImageUrl: wiki.artistImageUrl,
              source: wiki.source,
            ),
          );
        }
      } catch (_) {}
    }
  }

  if (!result.isEmpty) metadataCache.write(key, result.toJson());
  return result;
}
