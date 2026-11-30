import "dart:async";
import "dart:io";

import "package:just_audio/just_audio.dart";

import "../core/models.dart";
import "cache.dart";
import "subsonic.dart";

/// Client-side streaming for the Navidrome/OpenSubsonic track.
///
/// LMS uses an external player (squeezelite), so audio is produced outside the
/// app. Navidrome has no slimproto player: this class owns the only in-app
/// audio pipeline. Keep it isolated so the two tracks never mix.
class NavidromeAudio {
  NavidromeAudio({
    this.onLog,
    NavidromeCache? cache,
    this.onCacheReady,
  }) : _cache = cache ?? NavidromeCache();

  final void Function(String)? onLog;
  final void Function()? onCacheReady;
  final NavidromeCache _cache;
  final AudioPlayer _player = AudioPlayer();

  /// A full local copy of the current track. AVPlayer can seek a local FLAC
  /// precisely, but seeking an already playing HTTP stream often reports the
  /// requested time while decoding from an earlier seek point.
  File? _localFile;
  String? _downloadId;
  Completer<void>? _localReady;
  bool _usingLocal = false;

  bool get usingLocalFile => _usingLocal;

  /// Path of the cached file currently in use, so cache pruning can keep it.
  String? get localPath => _usingLocal ? _localFile?.path : null;

  /// Completes once the local copy is ready (or caching has failed).
  Future<void> ensureLocalReady() => _localReady?.future ?? Future<void>.value();

  /// Builds an authenticated /rest/stream URL.
  ///
  /// Important: the password is never sent; only the md5 token is. `f=json`
  /// is removed because the stream endpoint returns binary audio, not JSON.
  static String streamUrl({
    required String host,
    required SubsonicAuth auth,
    required String songId,
  }) {
    final q = <String, String>{"id": songId, ...auth.query()}..remove("f");
    return "http://$host/rest/stream?${Uri(queryParameters: q).query}";
  }

  bool get isPlaying => _player.playing;
  Duration? get duration => _player.duration;
  Duration get position => _player.position;
  Stream<Duration> get positionStream => _player.positionStream;
  Stream<Duration?> get durationStream => _player.durationStream;
  Stream<PlayerState> get stateStream => _player.playerStateStream;

  Future<void> playSong({
    required String host,
    required SubsonicAuth auth,
    required SongInfo song,
    Duration? initialPosition,
    String? cacheKey,
  }) async {
    final url = streamUrl(host: host, auth: auth, songId: song.id);
    _log("stream ${url.replaceFirst(RegExp(r"t=[^&]+"), "t=<hidden>")}");
    final id = song.id;

    // A complete cached copy is always preferred: local FLAC seeks precisely
    // and avoids a second full download of the same track.
    final cachedPath = _cache.existingPath(cacheKey ?? song.id);
    if (cachedPath != null) {
      // Older caches may hold FLAC, which AVPlayer cannot complete on macOS.
      final playable = await _cache.playablePath(cachedPath);
      _downloadId = id;
      _usingLocal = true;
      _localFile = File(playable);
      final hitReady = Completer<void>();
      _localReady = hitReady;
      await _player.setFilePath(playable);
      if (initialPosition != null && initialPosition > Duration.zero) {
        await _player.seek(initialPosition);
      }
      await _player.play().timeout(
            const Duration(seconds: 3),
            onTimeout: () {},
          );
      hitReady.complete();
      _log("命中本地缓存，直接播放：${song.title}");
      onCacheReady?.call();
      return;
    }

    _downloadId = id;
    _usingLocal = false;
    final ready = Completer<void>();
    _localReady = ready;
    final d = await _player.setUrl(url, initialPosition: initialPosition);
    _log("loaded ${song.title} duration=${d?.inSeconds ?? -1}s");
    // On headless VMs AVAudioSession may never report a device; do not let
    // that block the control path. Playback errors still surface via streams.
    await _player.play().timeout(
          const Duration(seconds: 3),
          onTimeout: () {},
        );
    _log("play requested");
    unawaited(
      _cacheLocally(
        url: url,
        id: id,
        key: cacheKey ?? song.id,
        ready: ready,
      ),
    );
  }

  /// Download the whole track into the managed cache and switch the player to
  /// that file. Expired/oversized entries are pruned before the switch.
  Future<void> _cacheLocally({
    required String url,
    required String id,
    required String key,
    required Completer<void> ready,
  }) async {
    final client = HttpClient();
    File? cached;
    try {
      final req = await client.getUrl(Uri.parse(url));
      final res = await req.close();
      if (res.statusCode != 200) {
        throw HttpException("stream returned ${res.statusCode}");
      }
      final mime = res.headers.contentType?.mimeType ?? "";
      final ext = mime.contains("flac")
          ? ".flac"
          : mime.contains("mpeg")
              ? ".mp3"
              : mime.contains("mp4")
                  ? ".m4a"
                  : ".audio";
      await _cache.ensure();
      final path = _cache.pathForKey(key, ext);
      final file = File(path);
      final sink = file.openWrite();
      await res.pipe(sink);
      await sink.close();
      cached = file;

      // A newer track started while this one was downloading.
      if (_downloadId != id) {
        await _discard(file);
        return;
      }

      // AVPlayer cannot parse FLAC duration on macOS: it plays past the tag
      // duration and never completes. Transcode losslessly to ALAC/m4a first.
      final playable = await _cache.playablePath(path);
      final playableFile = File(playable);
      final pos = _player.position;
      final wasPlaying = _player.playing;
      await _cache.expire(keepPath: playable);
      await _cache.trim(keepPath: playable);
      await _player.setFilePath(playable);
      if (pos > Duration.zero) await _player.seek(pos);
      if (wasPlaying) await _player.play();
      final old = _localFile;
      _localFile = playableFile;
      _usingLocal = true;
      if (old != null && old.path != playable) await _discard(old);
      // Drop the source FLAC once the lossless m4a exists: keeping both would
      // double cache usage, and FLAC has no advantage for this player.
      if (playable != path) await _discard(file);
      _log("本地缓存就绪（ALAC 无损转码）：进度定位与结束检测均可用");
    } catch (e) {
      _log("本地缓存失败：${e.toString().split("\n").first}");
      if (cached != null) await _discard(cached);
    } finally {
      client.close(force: true);
      if (!ready.isCompleted) ready.complete();
      onCacheReady?.call();
    }
  }

  Future<void> _discard(File file) async {
    try {
      if (file.existsSync()) await file.delete();
    } catch (_) {}
  }

  Future<void> resume() => _player.play();
  Future<void> pause() => _player.pause();
  Future<void> seek(Duration position) => _player.seek(position);

  Future<void> setVolume(double volume) =>
      _player.setVolume(volume.clamp(0.0, 1.0));

  Future<void> setLoopMode(LoopMode mode) => _player.setLoopMode(mode);
  Future<void> setShuffleModeEnabled(bool enabled) =>
      _player.setShuffleModeEnabled(enabled);
  Future<void> stop() => _player.stop();

  Future<void> dispose() => _player.dispose();

  void _log(String line) => onLog?.call(line);
}
