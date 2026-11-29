import "dart:math" as math;

/// How audio is produced for a music library.
/// LMS controls an external player (squeezelite); Navidrome streams to this client.
enum PlaybackMode { externalPlayer, clientStream }

class ServerInfo {
  final String type;
  final String version;
  final bool reachable;
  final String? error;
  const ServerInfo({
    required this.type,
    this.version = "",
    this.reachable = false,
    this.error,
  });

  String get statusText => reachable ? "ok" : (error ?? "failed");
}

class UpdateInfo {
  final String current;
  final String latest;
  final List<String> notes;
  final String manualUrl;
  final String source;
  const UpdateInfo({
    this.current = "",
    this.latest = "",
    this.notes = const <String>[],
    this.manualUrl = "",
    this.source = "",
  });

  bool get hasUpdate {
    if (current.isEmpty || latest.isEmpty) return false;
    return compareVersions(latest, current) > 0;
  }
}

/// 当前曲目的技术信息。两个轨道的字段来源不同，缺失项显示 "-"。
class AudioInfo {
  const AudioInfo({
    this.bitrate = "",
    this.sampleRate = 0,
    this.bitDepth = 0,
    this.channels = 0,
    this.format = "",
    this.lossless = false,
  });

  /// 原始展示串，例如 LMS 返回 "815kbps VBR"。
  final String bitrate;
  final int sampleRate;
  final int bitDepth;
  final int channels;
  final String format;
  final bool lossless;

  bool get hasData =>
      bitrate.isNotEmpty || sampleRate > 0 || bitDepth > 0 || format.isNotEmpty;

  String get bitrateText {
    if (bitrate.isEmpty) return "-";
    return bitrate
        .replaceFirst(RegExp(r"kbps"), " kbps")
        .replaceAll(RegExp(r"\s+"), " ")
        .trim();
  }

  String get sampleRateText {
    if (sampleRate <= 0) return "-";
    final k = sampleRate / 1000.0;
    final digits = k == k.roundToDouble() ? 0 : 1;
    return "${k.toStringAsFixed(digits)} kHz";
  }

  String get bitDepthText => bitDepth > 0 ? "$bitDepth bit" : "-";
  String get channelsText =>
      channels > 0 ? (channels == 1 ? "单声道" : "$channels 声道") : "-";

  String get formatText {
    final f = format.trim().toUpperCase();
    if (f.isEmpty) return "-";
    const aliases = <String, String>{
      "FLC": "FLAC",
      "FLAC": "FLAC",
      "M4A": "AAC",
      "M4B": "AAC",
      "AIF": "AIFF",
      "DSF": "DSD",
      "DFF": "DSD",
    };
    return aliases[f] ?? f;
  }

  String get summary {
    if (!hasData) return "暂无音质信息";
    final parts = <String>[
      if (format.isNotEmpty) formatText,
      if (sampleRate > 0) sampleRateText,
      if (bitDepth > 0) bitDepthText,
      if (bitrate.isNotEmpty) bitrateText,
      if (channels > 0) channelsText,
    ];
    return parts.join(" · ");
  }

  static AudioInfo fromLms(Map<String, dynamic> m) {
    final lossless =
        m["lossless"] == true ||
        m["lossless"].toString() == "1" ||
        m["lossless"].toString().toLowerCase() == "true";
    return AudioInfo(
      bitrate: (m["bitrate"] ?? "").toString(),
      sampleRate: int.tryParse((m["samplerate"] ?? "").toString()) ?? 0,
      bitDepth: int.tryParse((m["samplesize"] ?? "").toString()) ?? 0,
      format: (m["type"] ?? "").toString(),
      lossless: lossless,
    );
  }

  static AudioInfo fromSubsonic(Map<String, dynamic> m) {
    final contentType = (m["contentType"] ?? "").toString().toLowerCase();
    final suffix = (m["suffix"] ?? "").toString();
    final fmt = suffix.isNotEmpty
        ? suffix
        : contentType.contains("/")
        ? contentType.split("/").last
        : contentType;
    final bitRate = int.tryParse((m["bitRate"] ?? "").toString()) ?? 0;
    const losslessFormats = <String>{
      "FLAC",
      "ALAC",
      "WAV",
      "AIFF",
      "DSF",
      "DFF",
      "DSD",
    };
    return AudioInfo(
      bitrate: bitRate > 0 ? "$bitRate kbps" : "",
      sampleRate: int.tryParse((m["samplingRate"] ?? "").toString()) ?? 0,
      bitDepth: int.tryParse((m["bitDepth"] ?? "").toString()) ?? 0,
      channels: int.tryParse((m["channelCount"] ?? "").toString()) ?? 0,
      format: fmt,
      lossless: losslessFormats.contains(fmt.toUpperCase()),
    );
  }
}

/// 播放模式：顺序 / 列表循环 / 单曲循环 / 随机。
enum PlayMode { sequential, loopAll, loopOne, shuffle }

extension PlayModeLabel on PlayMode {
  String get label => switch (this) {
        PlayMode.sequential => "顺序播放",
        PlayMode.loopAll => "列表循环",
        PlayMode.loopOne => "单曲循环",
        PlayMode.shuffle => "随机播放",
      };
  String get iconLabel => switch (this) {
        PlayMode.sequential => "列表",
        PlayMode.loopAll => "循环",
        PlayMode.loopOne => "单曲",
        PlayMode.shuffle => "随机",
      };
}

PlayMode playModeFromString(String raw) => switch (raw) {
      "loopAll" => PlayMode.loopAll,
      "loopOne" => PlayMode.loopOne,
      "shuffle" => PlayMode.shuffle,
      _ => PlayMode.sequential,
    };

class PlaybackStatus {
  final String mode;
  final String title;
  final String artist;
  final String album;
  final int duration;
  final int position;
  final int volume;
  final String artworkUrl;
  final String trackId;

  /// LMS cover art id from songinfo tags:Gc. NetworkImage cannot attach the
  /// Basic Auth header, so the UI needs the raw id for LmsCoverImage.
  final String coverId;
  const PlaybackStatus({
    this.mode = "stop",
    this.title = "",
    this.artist = "",
    this.album = "",
    this.duration = 0,
    this.position = 0,
    this.volume = 100,
    this.artworkUrl = "",
    this.trackId = "",
    this.coverId = "",
  });
  bool get isPlaying => mode == "play";

  PlaybackStatus copyWith({
    String? mode,
    String? title,
    String? artist,
    String? album,
    int? duration,
    int? position,
    int? volume,
    String? artworkUrl,
    String? trackId,
    String? coverId,
  }) {
    return PlaybackStatus(
      mode: mode ?? this.mode,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      duration: duration ?? this.duration,
      position: position ?? this.position,
      volume: volume ?? this.volume,
      artworkUrl: artworkUrl ?? this.artworkUrl,
      trackId: trackId ?? this.trackId,
      coverId: coverId ?? this.coverId,
    );
  }
}

class PlayerInfo {
  final String id;
  final String name;

  /// 1 when the player is currently connected to LMS. Stale entries remain
  /// in `players_loop` after a probe/core exits, so the UI must filter on this.
  final bool connected;
  const PlayerInfo({
    required this.id,
    required this.name,
    this.connected = true,
  });
}

class AlbumInfo {
  final String id;
  final String name;
  final String artist;

  /// OpenSubsonic artistId, used by getArtistInfo2.
  final String artistId;
  final String coverUrl;

  /// LMS artwork id; cover URL requires Basic Auth and is built in the UI.
  final String coverId;

  /// Richer metadata returned by the servers when available.
  final int year;
  final String genre;
  final int songCount;
  final int duration;
  final int playCount;
  final String sortName;
  const AlbumInfo({
    required this.id,
    required this.name,
    this.artist = "",
    this.artistId = "",
    this.coverUrl = "",
    this.coverId = "",
    this.year = 0,
    this.genre = "",
    this.songCount = 0,
    this.duration = 0,
    this.playCount = 0,
    this.sortName = "",
  });

  AlbumInfo copyWith({
    String? id,
    String? name,
    String? artist,
    String? artistId,
    String? coverUrl,
    String? coverId,
    int? year,
    String? genre,
    int? songCount,
    int? duration,
    int? playCount,
    String? sortName,
  }) {
    return AlbumInfo(
      id: id ?? this.id,
      name: name ?? this.name,
      artist: artist ?? this.artist,
      artistId: artistId ?? this.artistId,
      coverUrl: coverUrl ?? this.coverUrl,
      coverId: coverId ?? this.coverId,
      year: year ?? this.year,
      genre: genre ?? this.genre,
      songCount: songCount ?? this.songCount,
      duration: duration ?? this.duration,
      playCount: playCount ?? this.playCount,
      sortName: sortName ?? this.sortName,
    );
  }

  String get metaText {
    final parts = <String>[
      if (year > 0) "$year",
      if (genre.isNotEmpty) genre,
      if (songCount > 0) "$songCount 首",
      if (duration > 0) _shortDuration(duration),
    ];
    return parts.join(" · ");
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    "id": id,
    "name": name,
    "artist": artist,
    "artistId": artistId,
    "coverUrl": coverUrl,
    "coverId": coverId,
    "year": year,
    "genre": genre,
    "songCount": songCount,
    "duration": duration,
    "playCount": playCount,
    "sortName": sortName,
  };

  static AlbumInfo fromJson(Map<String, dynamic> m) {
    int num(String k) => int.tryParse((m[k] ?? 0).toString()) ?? 0;
    return AlbumInfo(
      id: (m["id"] ?? "").toString(),
      name: (m["name"] ?? "").toString(),
      artist: (m["artist"] ?? "").toString(),
      artistId: (m["artistId"] ?? "").toString(),
      coverUrl: (m["coverUrl"] ?? "").toString(),
      coverId: (m["coverId"] ?? "").toString(),
      year: num("year"),
      genre: (m["genre"] ?? "").toString(),
      songCount: num("songCount"),
      duration: num("duration"),
      playCount: num("playCount"),
      sortName: (m["sortName"] ?? "").toString(),
    );
  }
}

class SongInfo {
  final String id;
  final String title;
  final String artist;
  final String album;
  final int duration;

  /// Authenticated getCoverArt URL; never contains the plain password.
  final String coverUrl;

  /// Technical metadata when the server provides it.
  final AudioInfo? audio;

  /// LMS artwork id (songinfo coverid); used by the authenticated provider.
  final String coverId;

  /// Position inside the album and richer library metadata.
  final int track;
  final int disc;
  final int year;
  final String genre;
  final String path;
  final int size;
  final int playCount;
  const SongInfo({
    required this.id,
    required this.title,
    this.artist = "",
    this.album = "",
    this.duration = 0,
    this.coverUrl = "",
    this.audio,
    this.coverId = "",
    this.track = 0,
    this.disc = 0,
    this.year = 0,
    this.genre = "",
    this.path = "",
    this.size = 0,
    this.playCount = 0,
  });

  String get trackText => track > 0 ? (disc > 1 ? "$disc-$track" : "$track") : "";

  String get metaText {
    final parts = <String>[
      if (trackText.isNotEmpty) trackText,
      if (year > 0) "$year",
      if (genre.isNotEmpty) genre,
      if (duration > 0) _shortDuration(duration),
    ];
    return parts.join(" · ");
  }

  /// AudioInfo is intentionally not persisted: it is resolved on play.
  Map<String, dynamic> toJson() => <String, dynamic>{
    "id": id,
    "title": title,
    "artist": artist,
    "album": album,
    "duration": duration,
    "coverUrl": coverUrl,
    "coverId": coverId,
    "track": track,
    "disc": disc,
    "year": year,
    "genre": genre,
    "path": path,
    "size": size,
    "playCount": playCount,
  };

  static SongInfo fromJson(Map<String, dynamic> m) {
    int num(String k) => int.tryParse((m[k] ?? 0).toString()) ?? 0;
    return SongInfo(
      id: (m["id"] ?? "").toString(),
      title: (m["title"] ?? "").toString(),
      artist: (m["artist"] ?? "").toString(),
      album: (m["album"] ?? "").toString(),
      duration: num("duration"),
      coverUrl: (m["coverUrl"] ?? "").toString(),
      coverId: (m["coverId"] ?? "").toString(),
      track: num("track"),
      disc: num("disc"),
      year: num("year"),
      genre: (m["genre"] ?? "").toString(),
      path: (m["path"] ?? "").toString(),
      size: num("size"),
      playCount: num("playCount"),
    );
  }
}

/// One entry of an artist index (OpenSubsonic getArtists / LMS artists).
class ArtistInfo {
  final String id;
  final String name;
  final String coverUrl;
  final int albumCount;
  final String sortName;
  const ArtistInfo({
    required this.id,
    required this.name,
    this.coverUrl = "",
    this.albumCount = 0,
    this.sortName = "",
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
    "id": id,
    "name": name,
    "coverUrl": coverUrl,
    "albumCount": albumCount,
    "sortName": sortName,
  };

  static ArtistInfo fromJson(Map<String, dynamic> m) => ArtistInfo(
    id: (m["id"] ?? "").toString(),
    name: (m["name"] ?? "").toString(),
    coverUrl: (m["coverUrl"] ?? "").toString(),
    albumCount: int.tryParse((m["albumCount"] ?? 0).toString()) ?? 0,
    sortName: (m["sortName"] ?? "").toString(),
  );
}

/// One entry of the genre index (OpenSubsonic getGenres / LMS genres).
class GenreInfo {
  final String name;
  final int albumCount;
  final int songCount;
  const GenreInfo({
    required this.name,
    this.albumCount = 0,
    this.songCount = 0,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
    "name": name,
    "albumCount": albumCount,
    "songCount": songCount,
  };

  static GenreInfo fromJson(Map<String, dynamic> m) => GenreInfo(
    name: (m["name"] ?? "").toString(),
    albumCount: int.tryParse((m["albumCount"] ?? 0).toString()) ?? 0,
    songCount: int.tryParse((m["songCount"] ?? 0).toString()) ?? 0,
  );
}

/// How the library page groups and drills down into the catalogue.
enum LibraryGrouping { all, artist, genre, year }

class LyricLine {
  final int timeMs;
  final String text;
  const LyricLine({required this.timeMs, required this.text});
}

/// Compare dotted versions such as 9.1.1, 2.0.0.1465, 0.55.2 (a057a680).
/// Returns -1 / 0 / 1. Non-numeric segments are ignored.
int compareVersions(String a, String b) {
  List<int> parts(String v) {
    final head = v.trim().split(RegExp(r"\s+")).first;
    final clean = head.replaceFirst(RegExp(r"^v"), "");
    return clean
        .split(RegExp(r"[.\-]"))
        .map((s) => int.tryParse(s) ?? 0)
        .toList();
  }

  final pa = parts(a);
  final pb = parts(b);
  final n = math.max(pa.length, pb.length);
  for (var i = 0; i < n; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x < y ? -1 : 1;
  }
  return 0;
}

String _shortDuration(int seconds) {
  if (seconds <= 0) return "";
  final m = seconds ~/ 60;
  final sec = seconds % 60;
  return "$m:${sec.toString().padLeft(2, "0")}";
}

/// A saved playlist on the active music server (LMS or OpenSubsonic).
class PlaylistInfo {
  final String id;
  final String name;
  final int songCount;
  final String source;

  const PlaylistInfo({
    required this.id,
    required this.name,
    this.songCount = 0,
    this.source = "",
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
    "id": id,
    "name": name,
    "songCount": songCount,
    "source": source,
  };

  static PlaylistInfo fromJson(Map<String, dynamic> m) => PlaylistInfo(
    id: (m["id"] ?? "").toString(),
    name: (m["name"] ?? "").toString(),
    songCount: int.tryParse((m["songCount"] ?? 0).toString()) ?? 0,
    source: (m["source"] ?? "").toString(),
  );
}

/// One track inside a saved playlist. [entryId] is the server-side id used
/// for removal; [index] is the position passed to the remove command.
class PlaylistEntry {
  final SongInfo song;
  final String entryId;
  final int index;

  const PlaylistEntry({
    required this.song,
    required this.entryId,
    this.index = 0,
  });
}
