import "dart:async";
import "dart:io";

import "package:flutter/material.dart";
import "package:just_audio/just_audio.dart";
import "package:flutter/services.dart";

import "core/models.dart";
import "core/services.dart";
import "core/installer.dart";
import "core/settings.dart";
import "core/updates.dart";
import "lms/cover.dart";
import "lms/library.dart";
import "core/lyrics.dart";
import "lyrics/online.dart";
import "core/pinyin.dart";
import "core/metadata_cache.dart";
import "core/lyric_cache.dart";
import "core/scraper.dart";
import "lms/protocol.dart";
import "lms/sync.dart";
import "audio/diagnostics.dart";
import "navidrome/audio.dart";
import "navidrome/cache.dart";
import "navidrome/playback.dart";
import "navidrome/subsonic.dart";
import "squeezelite/core_runner.dart";
import "ui/sonora_theme.dart";
import "ui/big_screen.dart";
import "ui/keyboard_shortcuts.dart";
import "ui/playlists.dart";

/// Startup auto-restore can be disabled in widget tests to avoid real network
/// and CoreRunner side effects. Production always keeps the default true.
bool sonoraAutoRestore = true;
bool sonoraSkipCoverEnrichment = false;

/// Headless verification must not persist its temporary library/player state.
bool sonoraHeadless = false;

/// A persisted red-heart entry. Song JSON is stored explicitly (AudioInfo is
/// deliberately dropped) so favorites can be replayed after a restart.
class _FavoriteEntry {
  const _FavoriteEntry({
    required this.song,
    required this.source,
    required this.serverId,
  });

  final SongInfo song;
  final String source;
  final String serverId;

  Map<String, dynamic> toJson() => <String, dynamic>{
    "source": source,
    "serverId": serverId,
    "song": <String, dynamic>{
      "id": song.id,
      "title": song.title,
      "artist": song.artist,
      "album": song.album,
      "duration": song.duration,
      "coverUrl": song.coverUrl,
      "coverId": song.coverId,
      "track": song.track,
      "disc": song.disc,
      "year": song.year,
      "genre": song.genre,
      "path": song.path,
      "size": song.size,
      "playCount": song.playCount,
    },
  };

  static _FavoriteEntry? fromJson(dynamic v) {
    if (v is! Map<String, dynamic>) return null;
    final s = v["song"];
    if (s is! Map<String, dynamic>) return null;
    int num(dynamic k) => int.tryParse((s[k] ?? 0).toString()) ?? 0;
    return _FavoriteEntry(
      source: (v["source"] ?? "lms").toString(),
      serverId: (v["serverId"] ?? "").toString(),
      song: SongInfo(
        id: (s["id"] ?? "").toString(),
        title: (s["title"] ?? "").toString(),
        artist: (s["artist"] ?? "").toString(),
        album: (s["album"] ?? "").toString(),
        duration: num("duration"),
        coverUrl: (s["coverUrl"] ?? "").toString(),
        coverId: (s["coverId"] ?? "").toString(),
        track: num("track"),
        disc: num("disc"),
        year: num("year"),
        genre: (s["genre"] ?? "").toString(),
        path: (s["path"] ?? "").toString(),
        size: num("size"),
        playCount: num("playCount"),
      ),
    );
  }
}

void main() => runApp(const SonoraApp());

class SonoraApp extends StatelessWidget {
  const SonoraApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: "Sonora v2",
      theme: sonoraTheme(),
      home: const SonoraHome(),
    );
  }
}

class SonoraHome extends StatefulWidget {
  const SonoraHome({super.key});

  @override
  State<SonoraHome> createState() => _SonoraHomeState();
}

class _SonoraHomeState extends State<SonoraHome> with WidgetsBindingObserver {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _settingsScaffoldKey = GlobalKey<ScaffoldState>();

  /// The settings route is pushed as an overlay, so parent setState alone
  /// cannot refresh it. Bumping this notifier keeps server switching instant.
  final ValueNotifier<int> _settingsRevision = ValueNotifier<int>(0);
  static const _windowChannel = MethodChannel("sonora/window");

  /// Navigation: the library is the only main page; the player is opened by
  /// tapping the cover in the fixed bottom bar.
  bool _playerOpen = false;
  bool _queuePanelOpen = false;
  String _queuePanelTab = "queue";
  bool _showFavoritesOnly = false;

  /// Playback extras.
  PlayMode _playMode = PlayMode.sequential;
  bool _showLyrics = false;
  bool _showArtistInfo = false;
  bool _showAlbumInfo = false;
  bool _showQueue = true;
  bool _showTrackInfo = false;

  /// Red-heart favorites and OpenSubsonic artist avatars.
  List<_FavoriteEntry> _favorites = <_FavoriteEntry>[];
  Map<String, String> _artistImages = <String, String>{};
  Map<String, String> _artistCoverUrls = <String, String>{};
  Map<String, String> _trackInfo = const <String, String>{};
  String _lyricSource = "";
  /// Raw LRC text behind the currently displayed lyrics, when downloaded.
  String _lyricRawText = "";
  String _lyricCacheKey = "";
  bool _scraping = false;

  /// OpenSubsonic address actually selected after LAN/WAN probing.
  String _navResolvedHost = "";
  String _navResolvedServerId = "";
  ServerInfo? _navLastProbe;

  /// Positive offset delays the displayed lyrics (lyrics run ahead of audio).
  int _lyricOffsetMs = 0;
  final ScrollController _lyricScroll = ScrollController();
  final ScrollController _bigScreenLyricScroll = ScrollController();
  static const double _playerLyricExtent = 32;
  int _lastLyricScrollIndex = -1;

  /// Library presentation controls.
  String _libraryView = "grid";
  String _librarySort = "name";
  String _letterFilter = "";
  final _host = TextEditingController(text: "192.168.199.2");
  final _port = TextEditingController(text: "9000");
  final _slim = TextEditingController(text: "3483");
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _lmsCreds = TextEditingController(
    text: "/Users/song/.squeezelite_gui/config.json",
  );
  final _navName = TextEditingController(text: "我的音乐服务器");
  final _navHost = TextEditingController(text: "192.168.199.2:4533");
  final _navExternalHost = TextEditingController();
  final _navCreds = TextEditingController(
    text: "/Users/song/navidrome_creds.json",
  );
  final _navUser = TextEditingController();
  final _navPass = TextEditingController();
  final _navSearch = TextEditingController();
  final _deviceNameCtrl = TextEditingController();
  final _playerNameCtrl = TextEditingController(text: "Sonora-UI");
  final _lmsNameCtrl = TextEditingController(text: "我的 LMS 服务器");
  final _latencyCtrl = TextEditingController(text: "10");
  final _ratesCtrl = TextEditingController(text: "44100-384000");
  final _streamBufCtrl = TextEditingController(text: "2048");
  final _outBufCtrl = TextEditingController(text: "3445");
  final _modelCtrl = TextEditingController();
  final _extraCtrl = TextEditingController();
  final _settingsStore = SettingsStore();
  late AppSettings _settings;
  OpenSubsonicServer? get _activeServer => _settings.activeServer;
  String get _currentServerName => _activeServer?.name ?? "我的音乐服务器";
  CoreParams _coreParams = const CoreParams();
  List<OutputDevice> _deviceOptions = <OutputDevice>[];
  String _activeLibrary = "lms";
  List<AlbumInfo> _lmsAlbums = <AlbumInfo>[];
  List<LyricLine> _lyrics = <LyricLine>[];
  String _albumNote = "";
  String _artistBio = "";

  LmsTarget? _target;
  CoreRunner? _runner;
  Timer? _timer;
  String? _playerId;
  /// LMS multi-room sync state.
  List<PlayerInfo> _onlinePlayers = <PlayerInfo>[];
  List<SyncGroup> _syncGroups = <SyncGroup>[];
  Set<String> _mySyncPeers = <String>{};
  bool _syncBusy = false;
  final ValueNotifier<int> _syncRevision = ValueNotifier<int>(0);
  /// Latest generated audio-path diagnostic.
  AudioDiagnostic? _audioDiagnostic;
  bool _busy = false;
  String _lmsVersion = "-";
  int _playerCount = -1;
  String _coreStatus = "未启动";
  PlaybackStatus _status = const PlaybackStatus();
  int _volume = 100;
  int _volumeBeforeMute = 100;

  /// Shared with the fullscreen route so Escape can leave focus mode.
  final ValueNotifier<bool> _focusMode = ValueNotifier<bool>(false);

  /// The big screen lives in a separate Navigator route, so a setState here
  /// does not rebuild it. Notify that route after updates so its transport
  /// icons and panels follow the main page.
  final ValueNotifier<int> _playerRevision = ValueNotifier<int>(0);
  bool _revisionScheduled = false;

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _scheduleFullscreenRefresh();
  }

  void _scheduleFullscreenRefresh() {
    if (_revisionScheduled || !mounted || !_playerOpen) return;
    _revisionScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revisionScheduled = false;
      if (mounted) _playerRevision.value++;
    });
  }
  /// Dedicated notifier: a log line must not rebuild the whole player tree.
  final ValueNotifier<List<String>> _logs =
      ValueNotifier<List<String>>(<String>[]);
  List<AlbumInfo> _albums = <AlbumInfo>[];
  List<SongInfo> _songs = <SongInfo>[];

  /// Server-side hierarchy indexes and the active drill-down selection.
  LibraryGrouping _libraryGrouping = LibraryGrouping.all;
  String? _groupArtist;
  String? _groupGenre;
  int? _groupYear;
  List<ArtistInfo> _artistIndex = <ArtistInfo>[];
  List<GenreInfo> _genreIndex = <GenreInfo>[];

  /// Inline expansion state for the library page. The key identifies an
  /// album or a hierarchy group; tracks render directly under their header.
  String? _expandedKey;
  List<SongInfo> _expandedTracks = <SongInfo>[];
  bool _loadingTracks = false;

  /// Album drill-down replaces the album grid inside the library tab.
  AlbumInfo? _detailAlbum;

  /// Right-hand playback panel: lyrics (default) or track information.
  NavidromeAudio? _audio;
  late final NavidromeCache _audioCache;
  bool _prefetching = false;
  String _currentCacheKey = "";
  bool _audioSubscribed = false;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<PlayerState>? _stateSub;
  bool _autoAdvancing = false;
  /// Incremented on each Navidrome track load. A decoded duration from the
  /// previous track is stale until durationStream reports the new one.
  int _navLoadEpoch = 0;
  int _navDurationEpoch = -1;
  String _source = "lms";
  SongInfo? _currentSong;
  AudioInfo? _audioInfo;
  String _lastAudioTrackId = "";
  bool _seeking = false;
  double _seekValue = 0;

  /// 连接页当前展开配置的服务器 key："lms" 或 OpenSubsonic 的 server id。
  String _selectedServerKey = "lms";
  String _navStatusText = "未检测";
  bool _navConnected = false;

  // 升级页（主体 / 核心下载校验，不做自动替换）
  final _appZipUrl = TextEditingController();
  final _appSumsUrl = TextEditingController();
  String _appCurrent = "2.3.0";
  String _appLatest = "-";
  List<String> _appNotes = <String>[];
  VerifyResult? _appVerify;
  String _coreCurrent = "-";
  ReleaseAsset? _coreAsset;
  VerifyResult? _coreVerify;
  UpdateInstaller? _installer;
  InstallResult? _appInstall;
  InstallResult? _coreInstall;
  List<BackupRecord> _appBackups = <BackupRecord>[];
  List<BackupRecord> _coreBackups = <BackupRecord>[];
  String? _appBackupId;
  String? _coreBackupId;

  @override
  void initState() {
    super.initState();
    _settings = _settingsStore.load();
    _audioCache = NavidromeCache(
      maxBytes: _settings.cacheMaxMb * 1024 * 1024,
      ttl: Duration(days: _settings.cacheTtlDays),
    );
    if (!sonoraHeadless) unawaited(_audioCache.expire());
    _favorites = _settings.favorites
        .map(_FavoriteEntry.fromJson)
        .whereType<_FavoriteEntry>()
        .toList();
    if (!sonoraHeadless) metadataCache.prune();
    lyricCache.maxBytes = _settings.lyricCacheMaxMb * 1024 * 1024;
    if (!sonoraHeadless) lyricCache.prune();
    _lmsNameCtrl.text = _settings.lmsName;
    _host.text = _settings.lmsHost;
    _port.text = _settings.lmsPort;
    _slim.text = _settings.slimPort;
    _user.text = _settings.lmsUser;
    _pass.text = _settings.lmsPassword;
    _lmsCreds.text = _settings.lmsCredsPath;
    _appZipUrl.text = _settings.appZipUrl;
    _appSumsUrl.text = _settings.appSumsUrl;
    _activeLibrary = _settings.activeLibrary == "navidrome"
        ? "navidrome"
        : "lms";
    _source = _activeLibrary;
    _playMode = playModeFromString(_settings.playMode);
    _libraryView = _settings.libraryView;
    _librarySort = _settings.librarySort;
    _selectedServerKey = _activeLibrary == "lms"
        ? "lms"
        : _settings.activeServerId;
    // Must happen AFTER _selectedServerKey is resolved: loading while the key
    // is still "lms" fills every server controller with empty strings, and a
    // later save silently wipes the stored server address.
    _loadActiveServerIntoControllers();
    _coreParams = _settings.coreParams;
    _syncParamControllers();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_scanOutputDevices());
    });
    WidgetsBinding.instance.addObserver(this);
    _appCurrent = _readAppVersion();
    final autoLmsPlay = Platform.environment["SONORA_LMS_VERIFY"] == "1";
    final autoConnect = Platform.environment["SONORA_AUTO_CONNECT"] == "1";
    final autoPlay = Platform.environment["SONORA_AUTO_PLAY"] == "1";
    final autoUpdate = Platform.environment["SONORA_AUTO_UPDATE"] == "1";

    // Restore the last active library automatically: LMS needs a live player
    // (target + playerId) before play works; OpenSubsonic needs its album list.
    if (sonoraAutoRestore &&
        !autoConnect &&
        !autoPlay &&
        !autoUpdate &&
        !autoLmsPlay) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_autoRestoreLibrary());
      });
    }
    if (autoConnect || autoPlay || autoUpdate || autoLmsPlay) {
      // ignore: avoid_print
      print("SONORA headless hooks armed");
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // ignore: avoid_print
        print("SONORA headless hooks firing");
        if (autoUpdate) {
          final zip = Platform.environment["SONORA_APP_ZIP"] ?? "";
          final sums = Platform.environment["SONORA_APP_SUMS"] ?? "";
          final core = Platform.environment["SONORA_CORE_VERIFY"] == "1";
          unawaited(() async {
            await _initUpdates();
            if (zip.isNotEmpty) {
              _appZipUrl.text = zip;
              if (sums.isNotEmpty) _appSumsUrl.text = sums;
              await _verifyAppDownload();
              if (Platform.environment["SONORA_APP_INSTALL"] == "1") {
                await _installApp();
                if (Platform.environment["SONORA_ROLLBACK"] == "1") {
                  await _rollbackApp();
                }
              }
            }
            if (core) {
              await _verifyCoreDownload();
              if (Platform.environment["SONORA_CORE_INSTALL"] == "1") {
                await _installCore();
                if (Platform.environment["SONORA_ROLLBACK"] == "1") {
                  await _rollbackCore();
                }
              }
            }
          }());
        } else if (autoLmsPlay) {
          unawaited(_verifyLmsAutoPlay());
        } else {
          unawaited(autoConnect ? _connect() : _autoPlayNavidrome());
        }
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _settingsRevision.dispose();
    _focusMode.dispose();
    _playerRevision.dispose();
    _logs.dispose();
    _syncRevision.dispose();
    _lyricScroll.dispose();
    _bigScreenLyricScroll.dispose();
    _positionSub?.cancel();
    _durationSub?.cancel();
    _stateSub?.cancel();
    _timer?.cancel();
    unawaited(_runner?.stop());
    unawaited(_audio?.dispose());
    for (final c in <TextEditingController>[
      _host,
      _port,
      _slim,
      _user,
      _pass,
      _lmsCreds,
      _lmsNameCtrl,
      _navName,
      _navHost,
      _navExternalHost,
      _navCreds,
      _navUser,
      _navPass,
      _navSearch,
      _deviceNameCtrl,
      _playerNameCtrl,
      _latencyCtrl,
      _ratesCtrl,
      _streamBufCtrl,
      _outBufCtrl,
      _modelCtrl,
      _extraCtrl,
      _appZipUrl,
      _appSumsUrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      unawaited(_stopCore());
      closeHttpClient();
    }
  }

  String get _favoriteServerId =>
      _source == "navidrome" ? _settings.activeServerId : "lms";

  List<SongInfo> get _visibleFavorites => _favorites
      .where(
        (f) => f.source == _source && f.serverId == _favoriteServerId,
      )
      .map((f) => f.song)
      .toList();

  bool _isFavorite(SongInfo song) => _favorites.any(
        (f) =>
            f.song.id == song.id &&
            f.source == _source &&
            f.serverId == _favoriteServerId,
      );

  Future<void> _toggleFavorite(SongInfo song) async {
    final source = _source;
    final serverId = _favoriteServerId;
    setState(() {
      final existed = _favorites.any(
        (f) =>
            f.song.id == song.id &&
            f.source == source &&
            f.serverId == serverId,
      );
      if (existed) {
        _favorites.removeWhere(
          (f) =>
              f.song.id == song.id &&
              f.source == source &&
              f.serverId == serverId,
        );
      } else {
        _favorites.add(
          _FavoriteEntry(song: song, source: source, serverId: serverId),
        );
      }
      _settings.favorites = _favorites.map((f) => f.toJson()).toList();
    });
    await _saveSettings();
    if (!mounted) return;
    final liked = _isFavorite(song);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text("${liked ? "已收藏" : "已取消收藏"}：${song.title}"),
        duration: const Duration(milliseconds: 1200),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// Play a list as one queue: local queue on Navidrome, server-side queue on
  /// LMS so next/previous follow the same order as the displayed list.
  Future<void> _playSongList(
    List<SongInfo> songs, {
    int startIndex = 0,
  }) async {
    if (songs.isEmpty) return;
    final index = startIndex < 0
        ? 0
        : (startIndex >= songs.length ? songs.length - 1 : startIndex);
    if (_activeLibrary == "navidrome") {
      if (mounted) {
        setState(() {
          _songs = List<SongInfo>.from(songs);
          _source = "navidrome";
        });
      }
      await _playSong(songs[index]);
      return;
    }
    // LMS path: make sure the mutable playback source really is LMS before
    // applying the mode. After switching from OpenSubsonic it can still read
    // "navidrome", which used to send repeat to the wrong backend and left the
    // server on repeat-one, making saved playlists loop on one track.
    if (_source != "lms" || _target == null || _playerId == null) {
      await _connect();
    }
    if (_source != "lms") {
      if (mounted) setState(() => _source = "lms");
    }
    final ids = songs.map((s) => s.id).where((id) => id.isNotEmpty).toList();
    if (ids.isEmpty) return;
    final wantedId = songs[index].id;
    final serverIndex = ids.indexOf(wantedId);
    if (mounted) {
      setState(() {
        _songs = List<SongInfo>.from(songs);
        _currentSong = songs[index];
      });
    }
    // Re-apply the visible mode before replacing the queue. A stale repeat
    // value on the server would otherwise loop the first track forever.
    await _setPlayMode(_playMode);
    _log("播放队列：${songs.length} 首，模式 ${_playMode.label}");
    await _command(
      lmsLoadTracksCommand(ids, playIndex: serverIndex < 0 ? 0 : serverIndex),
      "播放列表 ${songs.length} 首",
    );
  }

  Future<void> _playAllFavorites() async {
    final songs = _visibleFavorites;
    if (songs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("还没有收藏歌曲，点曲目右侧红心即可收藏"),
          duration: Duration(milliseconds: 1600),
        ),
      );
      return;
    }
    if (mounted) setState(() => _showFavoritesOnly = false);
    await _playSongList(songs);
  }

  Future<void> _playFavoritesFrom(SongInfo song) async {
    final songs = _visibleFavorites;
    final index = songs.indexWhere((s) => s.id == song.id);
    await _playSongList(songs, startIndex: index < 0 ? 0 : index);
  }

  void _openPlayerPage() => setState(() => _playerOpen = true);

  /// Navidrome getArtistInfo2 exposes an avatar URL when the server has one;
  /// otherwise the artist's album cover is used as the visual fallback.
  Future<void> _loadArtistImages() async {
    if (_activeLibrary != "navidrome") return;
    final covers = <String, String>{};
    for (final album in _albums) {
      if (album.artist.isNotEmpty && album.coverUrl.isNotEmpty) {
        covers.putIfAbsent(album.artist, () => album.coverUrl);
      }
    }
    final key = "nav:${_settings.activeServerId}:artistImages";
    final cached = metadataCache.read<Map<String, dynamic>>(
      key,
      maxAge: const Duration(days: 30),
    );
    final found = <String, String>{};
    if (cached != null) {
      cached.forEach((k, v) => found[k.toString()] = v.toString());
    }
    if (mounted) {
      setState(() {
        _artistCoverUrls = covers;
        if (cached != null) _artistImages = found;
      });
    }
    if (cached != null &&
        metadataCache.isFresh(key, freshFor: const Duration(days: 1))) {
      return;
    }
    final target = _navidromeTarget();
    if (target == null) return;
    final ids = <String, String>{};
    for (final album in _albums) {
      if (album.artist.isNotEmpty && album.artistId.isNotEmpty) {
        ids.putIfAbsent(album.artist, () => album.artistId);
      }
    }
    final entries = ids.entries.take(16).toList();
    final urls = await Future.wait(
      entries.map(
        (e) => fetchNavidromeArtistImage(target, e.value, onError: (_) {}),
      ),
    );
    for (var i = 0; i < entries.length; i++) {
      if (urls[i].isNotEmpty) found[entries[i].key] = urls[i];
    }
    metadataCache.write(key, found);
    if (!mounted) return;
    setState(() => _artistImages = found);
  }

  ImageProvider? _artistAvatarProvider(String name) {
    final url = _artistImages[name];
    if (url != null && url.isNotEmpty) return NetworkImage(url);
    final cover = _artistCoverUrls[name];
    if (cover != null && cover.isNotEmpty) return NetworkImage(cover);
    for (final artist in _artistIndex) {
      if (artist.name == name && artist.coverUrl.isNotEmpty) {
        return NetworkImage(artist.coverUrl);
      }
    }
    return null;
  }

  Widget _artistAvatar(String name) {
    final provider = _artistAvatarProvider(name);
    return CircleAvatar(
      radius: 20,
      backgroundColor: SonoraColors.surface2,
      backgroundImage: provider,
      child: provider == null ? const Icon(Icons.person, size: 18) : null,
    );
  }

  Directory? _logDir;

  void _log(String line) {
    final stamped =
        "${DateTime.now().toIso8601String().substring(11, 19)} $line";
    // Mirror the log to disk synchronously so concurrent lines cannot
    // interleave. Resolve the directory once instead of stat-ing it per line.
    try {
      if (_logDir == null) {
        final dir = Directory(
          "${Platform.environment["HOME"] ?? "."}/Library/Application Support/Sonora/Diagnostics",
        );
        if (!dir.existsSync()) dir.createSync(recursive: true);
        _logDir = dir;
      }
      final f = File("${_logDir!.path}/session.log");
      f.writeAsStringSync("$stamped\n", mode: FileMode.append);
    } catch (_) {}
    if (Platform.environment["SONORA_AUTO_CONNECT"] == "1" ||
        Platform.environment["SONORA_AUTO_PLAY"] == "1" ||
        Platform.environment["SONORA_AUTO_UPDATE"] == "1" ||
        Platform.environment["SONORA_LMS_VERIFY"] == "1") {
      // ignore: avoid_print
      print(stamped);
    }
    final next = <String>[..._logs.value, stamped];
    if (next.length > 200) next.removeAt(0);
    _logs.value = next;
  }

  /// 升级页初始化：读取当前版本，检查远端版本源。
  Future<void> _initUpdates() async {
    _appCurrent = _readAppVersion();
    _ensureInstaller();
    _reloadCoreVersion();
    _refreshBackups();
    await _checkUpdates();
  }

  /// 升级服务惰性初始化；headless 可用环境变量注入假安装目标。
  UpdateInstaller _ensureInstaller() {
    final existing = _installer;
    if (existing != null) return existing;
    final created = UpdateInstaller(
      appTarget: Platform.environment["SONORA_APP_TARGET"],
      coreTarget: Platform.environment["SONORA_CORE_TARGET"],
      onLog: _log,
    );
    _installer = created;
    return created;
  }

  /// 用户目录的 manifest 优先于 bundle 内置清单，反映真实已装核心。
  void _reloadCoreVersion() {
    final user = readCoreManifest(userCoreManifestPath());
    final bundledPath =
        CoreRunner.bundledCorePath()?.replaceFirst(
          "/squeezelite",
          "/core-manifest.json",
        ) ??
        "";
    final m = user ?? readCoreManifest(bundledPath);
    if (m == null) {
      _coreCurrent = "未知";
      return;
    }
    final v = (m["version"] ?? "未知").toString();
    final rev = m["revision"];
    _coreCurrent = rev == null ? v : "$v r$rev";
  }

  void _refreshBackups() {
    final ins = _ensureInstaller();
    final apps = ins.listBackups(UpdateTrack.app);
    final cores = ins.listBackups(UpdateTrack.core);
    if (!mounted) return;
    setState(() {
      _appBackups = apps;
      _coreBackups = cores;
      if (_appBackupId == null || !apps.any((b) => b.id == _appBackupId)) {
        _appBackupId = apps.isEmpty ? null : apps.first.id;
      }
      if (_coreBackupId == null || !cores.any((b) => b.id == _coreBackupId)) {
        _coreBackupId = cores.isEmpty ? null : cores.first.id;
      }
    });
  }

  Widget _backupSelector(
    List<BackupRecord> backups,
    String? value,
    ValueChanged<String?> onChanged,
  ) {
    final valid = value != null && backups.any((b) => b.id == value)
        ? value
        : null;
    return DropdownButton<String>(
      value: valid,
      hint: const Text("选择备份版本"),
      isExpanded: true,
      dropdownColor: SonoraColors.surface,
      style: const TextStyle(fontSize: 12, color: SonoraColors.text),
      items: backups.map((b) {
        final when = b.createdAt.length >= 19
            ? b.createdAt.substring(0, 19).replaceFirst("T", " ")
            : b.createdAt;
        return DropdownMenuItem<String>(
          value: b.id,
          child: Text(
            "${b.version} · $when",
            style: const TextStyle(fontSize: 12, color: SonoraColors.text),
          ),
        );
      }).toList(),
      onChanged: backups.isEmpty ? null : onChanged,
    );
  }

  String _readAppVersion() {
    // 优先从运行中的 bundle Info.plist 读取；开发态回退到 pubspec 常量。
    final exe = Platform.resolvedExecutable;
    final m = RegExp(r"(.*\.app)/Contents/MacOS/[^/]+$").firstMatch(exe);
    if (m != null) {
      try {
        final plist = File(
          "${m.group(1)}/Contents/Info.plist",
        ).readAsStringSync();
        final v = RegExp(
          r"<key>CFBundleShortVersionString</key>\s*<string>([^<]+)</string>",
        ).firstMatch(plist)?.group(1);
        if (v != null && v.isNotEmpty) return v;
      } catch (_) {}
    }
    return "2.3.0";
  }

  Future<void> _checkUpdates() async {
    setState(() => _busy = true);
    try {
      final atom = await getText(
        "https://github.com/songboxiang/sonora/releases.atom",
      );
      final v = parseReleaseVersion(atom);
      if (!mounted) return;
      setState(() {
        _appLatest = v ?? "未知";
        _appNotes = parseReleaseNotes(atom);
      });
      _log("主体最新版本：${v ?? '未知'}");
    } catch (e) {
      _log("主体版本检查失败 ${e.toString().split("\n").first}");
      if (mounted) setState(() => _appLatest = "检查失败");
    }
    try {
      final rss = await getText(
        "https://sourceforge.net/projects/lmsclients/rss?path=/squeezelite/osx/m1",
      );
      final asset = parseCoreRss(rss);
      if (!mounted) return;
      setState(() => _coreAsset = asset);
      _log(
        "核心最新版本：${asset?.displayVersion ?? '未知'}"
        " ${asset != null && asset.md5.isNotEmpty ? 'md5 可用' : 'md5 缺失'}",
      );
    } catch (e) {
      _log("核心版本检查失败 ${e.toString().split("\n").first}");
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _verifyAppDownload() async {
    final zipUrl = _appZipUrl.text.trim();
    final sumsUrl = _appSumsUrl.text.trim();
    if (zipUrl.isEmpty) {
      _log("请填写主体 zip 下载地址");
      return;
    }
    setState(() {
      _busy = true;
      _appVerify = null;
    });
    _log("主体下载校验：$zipUrl");
    final r = await verifyAppArchive(
      zipUrl: zipUrl,
      sumsUrl: sumsUrl.isEmpty ? null : sumsUrl,
      onLog: _log,
    );
    if (!mounted) return;
    setState(() {
      _appVerify = r;
      _busy = false;
    });
    _log("主体校验${r.ok ? '通过' : '失败'}（${r.stage}）：${r.detail}");
  }

  Future<void> _verifyCoreDownload() async {
    final asset = _coreAsset;
    if (asset == null) {
      _log("请先检查更新以获取核心下载地址");
      return;
    }
    setState(() {
      _busy = true;
      _coreVerify = null;
    });
    _log("核心下载校验：${asset.filename}");
    final r = await verifyCoreArchive(release: asset, onLog: _log);
    if (!mounted) return;
    setState(() {
      _coreVerify = r;
      _busy = false;
    });
    _log("核心校验${r.ok ? '通过' : '失败'}（${r.stage}）：${r.detail}");
  }

  Future<void> _installApp() async {
    final v = _appVerify;
    if (v == null || !v.ok) {
      _log("请先下载并校验主体，再执行替换");
      return;
    }
    if (mounted) setState(() => _busy = true);
    final r = await _ensureInstaller().installApp(
      zipPath: v.path,
      expectedSha: v.sha256,
    );
    if (!mounted) return;
    setState(() {
      _appInstall = r;
      _busy = false;
    });
    _refreshBackups();
    _log("主体替换${r.ok ? '成功' : '失败'}（${r.stage}）：${r.detail}");
  }

  Future<void> _installCore() async {
    final v = _coreVerify;
    final asset = _coreAsset;
    if (v == null || !v.ok || v.binaryPath.isEmpty || asset == null) {
      _log("请先下载并校验核心，再执行替换");
      return;
    }
    final wasRunning = _runner?.isRunning ?? false;
    if (wasRunning) await _stopCore();
    if (mounted) setState(() => _busy = true);
    late final InstallResult r;
    try {
      r = await _ensureInstaller().installCore(
        verification: v,
        version: asset.version,
        revision: asset.revision,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (wasRunning && r.ok && _target != null) await _startCore(_target!);
    if (!mounted) return;
    setState(() => _coreInstall = r);
    _reloadCoreVersion();
    _refreshBackups();
    _log("核心替换${r.ok ? '成功' : '失败'}（${r.stage}）：${r.detail}");
  }

  Future<void> _rollbackApp() async {
    final id = _appBackupId;
    if (id == null) {
      _log("没有可回滚的主体备份");
      return;
    }
    if (mounted) setState(() => _busy = true);
    final r = await _ensureInstaller().rollback(
      track: UpdateTrack.app,
      backupId: id,
    );
    if (!mounted) return;
    setState(() {
      _appInstall = r;
      _busy = false;
    });
    _refreshBackups();
    _log("主体回滚${r.ok ? '成功' : '失败'}（${r.stage}）：${r.detail}");
  }

  Future<void> _rollbackCore() async {
    final id = _coreBackupId;
    if (id == null) {
      _log("没有可回滚的核心备份");
      return;
    }
    final wasRunning = _runner?.isRunning ?? false;
    if (wasRunning) await _stopCore();
    if (mounted) setState(() => _busy = true);
    late final InstallResult r;
    try {
      r = await _ensureInstaller().rollback(
        track: UpdateTrack.core,
        backupId: id,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (wasRunning && r.ok && _target != null) await _startCore(_target!);
    if (!mounted) return;
    setState(() => _coreInstall = r);
    _reloadCoreVersion();
    _refreshBackups();
    _log("核心回滚${r.ok ? '成功' : '失败'}（${r.stage}）：${r.detail}");
  }

  void _importLmsCreds() {
    final path = _lmsCreds.text.trim();
    final c = readCreds(path);
    if (c.isEmpty) {
      _log("凭证文件为空或不存在：$path");
      return;
    }
    final host = c["lms_host"];
    if (host != null && host.isNotEmpty) _host.text = host;
    final port = int.tryParse(c["lms_port"] ?? "");
    if (port != null) _port.text = port.toString();
    final slim = int.tryParse(c["slim_port"] ?? "");
    if (slim != null) _slim.text = slim.toString();
    final user = c["lms_user"] ?? c["user"];
    if (user != null && user.isNotEmpty) _user.text = user;
    final pass = c["lms_pass"] ?? c["pass"] ?? c["password"];
    if (pass != null && pass.isNotEmpty) _pass.text = pass;
    _log("已从本地配置导入连接参数（密码未显示）");
  }

  CoreParams _collectParamsFromFields() {
    return _coreParams.copyWith(
      deviceName: _deviceNameCtrl.text.trim(),
      playerName: _playerNameCtrl.text.trim().isEmpty
          ? "Sonora-UI"
          : _playerNameCtrl.text.trim(),
      latencyMs: int.tryParse(_latencyCtrl.text.trim()) ?? 10,
      rates: _ratesCtrl.text.trim(),
      streamBufferKb: int.tryParse(_streamBufCtrl.text.trim()) ?? 2048,
      outputBufferKb: int.tryParse(_outBufCtrl.text.trim()) ?? 3445,
      modelName: _modelCtrl.text.trim(),
      extraArgs: _extraCtrl.text.trim(),
    );
  }

  void _syncParamControllers() {
    _deviceNameCtrl.text = _coreParams.deviceName;
    _playerNameCtrl.text = _coreParams.playerName;
    _latencyCtrl.text = _coreParams.latencyMs.toString();
    _ratesCtrl.text = _coreParams.rates;
    _streamBufCtrl.text = _coreParams.streamBufferKb.toString();
    _outBufCtrl.text = _coreParams.outputBufferKb.toString();
    _modelCtrl.text = _coreParams.modelName;
    _extraCtrl.text = _coreParams.extraArgs;
  }

  List<Widget> _serverListWidgets() {
    final items = <Widget>[
      const Text("LMS 音乐服务器", style: TextStyle(fontWeight: FontWeight.bold)),
      const SizedBox(height: 6),
    ];
    for (final lms in _settings.lmsServers) {
      final active =
          _settings.activeLmsId == lms.id && _activeLibrary == "lms";
      items.add(
        Card(
          child: ListTile(
            selected: _selectedServerKey == "lms" && _settings.activeLmsId == lms.id,
            leading: const Icon(Icons.dns_outlined),
            title: Text(lms.name),
            subtitle: Text(
              lms.host.isEmpty
                  ? "未设置地址"
                  : "${lms.host}:${lms.port} · ${active ? _lmsVersion : "未选中"}",
            ),
            trailing: Wrap(
              spacing: 4,
              children: <Widget>[
                if (active)
                  const Icon(Icons.check_circle, color: Colors.indigo)
                else
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => unawaited(() async {
                            try {
                              await _switchLmsServer(lms.id);
                            } finally {
                              final nav = _settingsScaffoldKey.currentContext;
                              if (nav != null && nav.mounted) {
                                Navigator.of(nav).pop();
                              }
                            }
                          }()),
                    child: const Text("切换"),
                  ),
                TextButton(
                  onPressed: () =>
                      unawaited(_showServerEditor(editKey: "lms:${lms.id}")),
                  child: const Text("修改"),
                ),
                IconButton(
                  tooltip: "删除服务器",
                  icon: const Icon(Icons.delete_outline),
                  onPressed: _settings.lmsServers.length <= 1
                      ? null
                      : () => unawaited(_deleteLmsServer(lms.id)),
                ),
              ],
            ),
          ),
        ),
      );
    }
    items.add(const SizedBox(height: 8));
    items.add(
      const Text(
        "Subsonic REST 服务器",
        style: TextStyle(fontWeight: FontWeight.bold),
      ),
    );
    items.add(const SizedBox(height: 6));
    for (final server in _settings.servers) {
      final active =
          _settings.activeServerId == server.id &&
          _activeLibrary == "navidrome";
      items.add(
        Card(
          child: ListTile(
            selected: _selectedServerKey == server.id,
            leading: const Icon(Icons.cloud_outlined),
            title: Text(server.name),
            subtitle: Text(
              server.host.isEmpty && server.externalHost.isEmpty
                  ? "未设置地址"
                  : "${server.host}${server.externalHost.isNotEmpty ? " → ${server.externalHost}" : ""} · ${server.id == _settings.activeServerId ? _navStatusText : "未选中"}",
            ),
            trailing: Wrap(
              spacing: 4,
              children: <Widget>[
                if (active)
                  const Icon(Icons.check_circle, color: Colors.indigo)
                else
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => unawaited(() async {
                            try {
                              await _switchServer(server.id);
                            } finally {
                              final nav = _settingsScaffoldKey.currentContext;
                              if (nav != null && nav.mounted) {
                                Navigator.of(nav).pop();
                              }
                            }
                          }()),
                    child: const Text("切换"),
                  ),
                TextButton(
                  onPressed: () => unawaited(
                    _showServerEditor(editKey: "subsonic:${server.id}"),
                  ),
                  child: const Text("修改"),
                ),
                IconButton(
                  tooltip: "删除服务器",
                  icon: const Icon(Icons.delete_outline),
                  onPressed: _settings.servers.length <= 1
                      ? null
                      : () => unawaited(_deleteServer(server.id)),
                ),
              ],
            ),
          ),
        ),
      );
    }
    items.add(
      OutlinedButton.icon(
        onPressed: () => unawaited(_showServerEditor()),
        icon: const Icon(Icons.add),
        label: const Text("添加服务器"),
      ),
    );
    return items;
  }

  Future<void> _testNavConnection() async {
    _navResolvedHost = "";
    _navResolvedServerId = "";
    await _ensureNavHost();
    final target = _navidromeTarget();
    if (target == null) {
      if (mounted) {
        setState(() {
          _navConnected = false;
          _navStatusText = "未连接 · 凭证不完整";
        });
      }
      return;
    }
    if (mounted) setState(() => _busy = true);
    try {
      final info = await probeNavidrome(
        target,
        onError: (m) => _log("OpenSubsonic $m"),
      );
      if (!mounted) return;
      setState(() {
        _navConnected = info.reachable;
        _navStatusText = info.reachable
            ? "已连接 · ${info.version.isEmpty ? "未知版本" : info.version}"
            : "未连接 · ${info.statusText}";
      });
      _log("$_currentServerName $_navStatusText");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<Widget> _serverDetailWidgets() {
    void markCustom() {
      if (_coreParams.profile != "custom") {
        _coreParams = _coreParams.copyWith(profile: "custom");
      }
    }

    if (_selectedServerKey != "lms") {
      return <Widget>[
        const Text("服务器配置", style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        _field("服务器名称", _navName),
        _field("内网地址（IP:端口）", _navHost),
        _field("外网地址（域名，可选）", _navExternalHost),
        _field("账号", _navUser),
        _field("密码", _navPass, obscure: true),
        _field("凭证路径（账号密码为空时读取）", _navCreds),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: <Widget>[
            ElevatedButton.icon(
              onPressed: _busy ? null : () => unawaited(_testNavConnection()),
              icon: const Icon(Icons.link),
              label: const Text("测试连接"),
            ),
            OutlinedButton.icon(
              onPressed: () => unawaited(_saveSettings()),
              icon: const Icon(Icons.save),
              label: const Text("保存配置"),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          _navStatusText,
          style: TextStyle(
            color: _navConnected ? Colors.green.shade700 : Colors.grey.shade700,
          ),
        ),
      ];
    }

    return <Widget>[
      const Text("服务器配置", style: TextStyle(fontWeight: FontWeight.bold)),
      const SizedBox(height: 6),
      _field("服务器名称", _lmsNameCtrl),
      _field("主机", _host),
      _field("JSON-RPC 端口", _port),
      _field("slimproto 端口", _slim),
      _field("用户名（可留空，用配置文件）", _user),
      _field("密码", _pass, obscure: true),
      _field("旧配置路径（只读导入）", _lmsCreds),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: <Widget>[
          ElevatedButton.icon(
            onPressed: _busy ? null : _importLmsCreds,
            icon: const Icon(Icons.file_open_outlined),
            label: const Text("导入凭证"),
          ),
          ElevatedButton.icon(
            onPressed: _busy ? null : () => unawaited(_connect()),
            icon: const Icon(Icons.link),
            label: const Text("连接并自动拉起核心"),
          ),
          OutlinedButton.icon(
            onPressed: _busy ? null : () => unawaited(_stopCore()),
            icon: const Icon(Icons.stop_circle_outlined),
            label: const Text("停止核心"),
          ),
          OutlinedButton.icon(
            onPressed: () => unawaited(_saveSettings()),
            icon: const Icon(Icons.save),
            label: const Text("保存配置"),
          ),
        ],
      ),
      const Divider(),
      const Text("输出设备", style: TextStyle(fontWeight: FontWeight.bold)),
      Wrap(
        spacing: 8,
        children: <Widget>[
          ElevatedButton.icon(
            onPressed: () => unawaited(_scanOutputDevices()),
            icon: const Icon(Icons.radar),
            label: const Text("扫描设备"),
          ),
        ],
      ),
      if (_deviceOptions.isEmpty)
        const Text(
          "尚未扫描。上一次使用的设备会自动作为默认值；点「扫描设备」列出可用输出。",
          style: TextStyle(fontSize: 12, color: Colors.grey),
        ),
      DropdownButtonFormField<String>(
        initialValue: _deviceOptions.any((d) => d.name == _coreParams.device)
            ? _coreParams.device
            : null,
        hint: const Text("选择输出设备（-o）"),
        isExpanded: true,
        dropdownColor: SonoraColors.surface,
        style: const TextStyle(fontSize: 12, color: SonoraColors.text),
        items: _deviceOptions
            .map(
              (d) => DropdownMenuItem<String>(
                value: d.name,
                child: Text(
                  d.name,
                  style: const TextStyle(fontSize: 12, color: SonoraColors.text),
                ),
              ),
            )
            .toList(),
        onChanged: _deviceOptions.isEmpty
            ? null
            : (v) {
                if (v == null) return;
                setState(
                  () => _coreParams = _coreParams.copyWith(
                    device: v,
                    deviceName: v,
                    profile: "custom",
                  ),
                );
              },
      ),
      _helpText("device"),
      _field("设备显示名称（重命名）", _deviceNameCtrl, onChanged: (_) => markCustom()),
      _helpText("deviceName"),
      const Divider(),
      const Text("参数配置", style: TextStyle(fontWeight: FontWeight.bold)),
      Wrap(
        spacing: 8,
        children: coreProfiles.entries
            .map(
              (e) => FilterChip(
                label: Text(
                  e.value,
                  style: TextStyle(
                    fontSize: 12,
                    color: _coreParams.profile == e.key
                        ? SonoraColors.background
                        : SonoraColors.text,
                  ),
                ),
                selected: _coreParams.profile == e.key,
                selectedColor: SonoraColors.primary,
                checkmarkColor: SonoraColors.background,
                backgroundColor: SonoraColors.surface2,
                side: const BorderSide(color: SonoraColors.line),
                onSelected: (_) => _applyCoreProfile(e.key),
              ),
            )
            .toList(),
      ),
      const SizedBox(height: 8),
      _field("播放器名称（-n）", _playerNameCtrl, onChanged: (_) => markCustom()),
      _helpText("playerName"),
      _field("目标延迟毫秒（-a 第一段）", _latencyCtrl, onChanged: (_) => markCustom()),
      _helpText("latencyMs"),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text("允许 macOS 重采样（-a 第二段）"),
        value: _coreParams.allowResample,
        onChanged: (v) => setState(
          () => _coreParams = _coreParams.copyWith(
            allowResample: v,
            profile: "custom",
          ),
        ),
      ),
      _helpText("allowResample"),
      _field("支持采样率（-r）", _ratesCtrl, onChanged: (_) => markCustom()),
      _helpText("rates"),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text("DSD over PCM 直通（-D）"),
        value: _coreParams.dop,
        onChanged: (v) => setState(
          () => _coreParams = _coreParams.copyWith(dop: v, profile: "custom"),
        ),
      ),
      _helpText("dop"),
      Row(
        children: <Widget>[
          Expanded(
            child: _field(
              "流缓冲 KB",
              _streamBufCtrl,
              onChanged: (_) => markCustom(),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _field(
              "输出缓冲 KB",
              _outBufCtrl,
              onChanged: (_) => markCustom(),
            ),
          ),
        ],
      ),
      _helpText("buffers"),
      _field("播放器型号（-M，可留空）", _modelCtrl, onChanged: (_) => markCustom()),
      _helpText("modelName"),
      _field("额外参数", _extraCtrl, onChanged: (_) => markCustom()),
      _helpText("extraArgs"),
    ];
  }

  String _groupingLabel(LibraryGrouping g) {
    switch (g) {
      case LibraryGrouping.all:
        return "全部";
      case LibraryGrouping.artist:
        return "艺术家";
      case LibraryGrouping.genre:
        return "流派";
      case LibraryGrouping.year:
        return "年份";
    }
  }

  bool get _hasGroupValue =>
      _groupArtist != null || _groupGenre != null || _groupYear != null;

  Widget _libraryGroupingBar() {
    return Wrap(
      spacing: 8,
      children: LibraryGrouping.values.map((g) {
        return ChoiceChip(
          label: Text(_groupingLabel(g)),
          selected: _libraryGrouping == g,
          onSelected: (_) {
            setState(() {
              _libraryGrouping = g;
              _groupArtist = null;
              _groupGenre = null;
              _groupYear = null;
              _letterFilter = "";
              _detailAlbum = null;
            });
          },
        );
      }).toList(),
    );
  }

  String get _groupValueText {
    if (_groupArtist != null) return _groupArtist!;
    if (_groupGenre != null) return _groupGenre!;
    if (_groupYear != null) return "$_groupYear";
    return "";
  }

  Widget _libraryBreadcrumb() {
    return Row(
      children: <Widget>[
        Text(
          "曲库 › ${_groupingLabel(_libraryGrouping)} › $_groupValueText",
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        const Spacer(),
        TextButton(
          onPressed: () {
            setState(() {
              _groupArtist = null;
              _groupGenre = null;
              _groupYear = null;
            });
          },
          child: const Text("返回索引"),
        ),
      ],
    );
  }

  /// Index entries come from the server for OpenSubsonic, and from the
  /// already-loaded catalogue for LMS (its server-side filters are unreliable).
  List<Widget> _libraryIndexWidgets() {
    final source = _activeLibrary == "lms" ? _lmsAlbums : _albums;
    List<Widget> letterHeader(Set<String> available) => <Widget>[
          _letterBar(available),
          if (_letterFilter.isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => setState(() => _letterFilter = ""),
                child: const Text("清除首字母"),
              ),
            ),
        ];
    if (_libraryGrouping == LibraryGrouping.artist) {
      // Album artist is the primary identity on both tracks; the server
      // getArtists index can disagree with the album tags on Navidrome.
      final artists = groupAlbumsByArtist(source);
      final available = artists.map((a) => _initialOf(a.name)).toSet();
      final shown = _letterFilter.isEmpty
          ? artists
          : artists.where((a) => _initialOf(a.name) == _letterFilter).toList();
      return <Widget>[
        ...letterHeader(available),
        ...shown.map((a) {
          return ListTile(
            leading: _artistAvatar(a.name),
            title: Text(a.name.isEmpty ? "未知艺人" : a.name),
            subtitle: a.albumCount > 0 ? Text("${a.albumCount} 张专辑") : null,
            onTap: () => setState(() {
              _groupArtist = a.name;
              _letterFilter = "";
            }),
          );
        }),
      ];
    }
    if (_libraryGrouping == LibraryGrouping.genre) {
      final genres = _activeLibrary == "lms"
          ? groupAlbumsByGenre(source)
          : (_genreIndex.isNotEmpty
              ? _genreIndex
              : groupAlbumsByGenre(source));
      final available = genres.map((g) => _initialOf(g.name)).toSet();
      final shown = _letterFilter.isEmpty
          ? genres
          : genres.where((g) => _initialOf(g.name) == _letterFilter).toList();
      return <Widget>[
        ...letterHeader(available),
        ...shown.map((g) {
          return ListTile(
            leading: const CircleAvatar(child: Icon(Icons.category)),
            title: Text(g.name.isEmpty ? "未知流派" : g.name),
            subtitle: Text(
              [
                if (g.albumCount > 0) "${g.albumCount} 张专辑",
                if (g.songCount > 0) "${g.songCount} 首",
              ].join(" · "),
            ),
            onTap: () => setState(() {
              _groupGenre = g.name;
              _letterFilter = "";
            }),
          );
        }),
      ];
    }
    final years = groupAlbumsByYear(source).keys.toList()..sort();
    return years.map((y) {
      return ListTile(
        leading: const CircleAvatar(child: Icon(Icons.calendar_today)),
        title: Text("$y"),
        subtitle: Text("${groupAlbumsByYear(source)[y]?.length ?? 0} 张专辑"),
        onTap: () => setState(() {
          _groupYear = y;
          _letterFilter = "";
        }),
      );
    }).toList();
  }

  String _initialOf(String name) => initialLetter(name);

  String _albumInitial(AlbumInfo album) => _initialOf(album.name);

  /// Letters with no matching entry are dimmed and inert; letters that do
  /// have entries stay bright so the index is scannable at a glance.
  Widget _letterBar(Set<String> available) {
    const letters = <String>[
      "#", "A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M",
      "N", "O", "P", "Q", "R", "S", "T", "U", "V", "W", "X", "Y", "Z",
    ];
    return SonoraGlassPanel(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      radius: 10,
      child: SizedBox(
        height: 26,
        child: ListView.builder(
          scrollDirection: Axis.horizontal,
          itemCount: letters.length,
          itemBuilder: (context, i) {
            final letter = letters[i];
            final active = letter == _letterFilter;
            final present = available.contains(letter);
            return SizedBox(
              width: 24,
              child: TextButton(
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                  backgroundColor:
                      active ? SonoraColors.primary : Colors.transparent,
                ),
                onPressed: present
                    ? () => setState(
                          () => _letterFilter = active ? "" : letter,
                        )
                    : null,
                child: Text(
                  letter,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: present ? FontWeight.w600 : FontWeight.normal,
                    color: active
                        ? SonoraColors.background
                        : (present
                            ? SonoraColors.text
                            : const Color(0x3A7D7466)),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  List<AlbumInfo> _filteredAlbums(List<AlbumInfo> source) {
    var out = <AlbumInfo>[];
    switch (_libraryGrouping) {
      case LibraryGrouping.all:
        out = List<AlbumInfo>.from(source);
      case LibraryGrouping.artist:
        out = source.where((a) => a.artist == _groupArtist).toList();
      case LibraryGrouping.genre:
        out = source.where((a) => a.genre == _groupGenre).toList();
      case LibraryGrouping.year:
        out = source.where((a) => a.year == _groupYear).toList();
    }
    if (_letterFilter.isNotEmpty) {
      out = out.where((a) => _albumInitial(a) == _letterFilter).toList();
    }
    switch (_librarySort) {
      case "artist":
        out.sort((a, b) => a.artist.compareTo(b.artist));
      case "year":
        out.sort((a, b) => b.year.compareTo(a.year));
      case "recent":
        out.sort((a, b) => b.id.compareTo(a.id));
      default:
        out.sort((a, b) => a.name.compareTo(b.name));
    }
    return out;
  }

  Widget _libraryToolbar() {
    final available =
        (_activeLibrary == "lms" ? _lmsAlbums : _albums)
            .map((a) => _albumInitial(a))
            .toSet();
    return SonoraGlassPanel(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Text(
                "视图",
                style: TextStyle(fontSize: 11, color: SonoraColors.text3),
              ),
              IconButton(
                icon: Icon(
                  Icons.grid_view,
                  size: 18,
                  color: _libraryView == "grid"
                      ? SonoraColors.primary
                      : SonoraColors.text3,
                ),
                tooltip: "大图标",
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                onPressed: () {
                  setState(() => _libraryView = "grid");
                  _settings.libraryView = "grid";
                  unawaited(_saveSettings());
                },
              ),
              IconButton(
                icon: Icon(
                  Icons.list,
                  size: 18,
                  color: _libraryView == "list"
                      ? SonoraColors.primary
                      : SonoraColors.text3,
                ),
                tooltip: "列表",
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                onPressed: () {
                  setState(() => _libraryView = "list");
                  _settings.libraryView = "list";
                  unawaited(_saveSettings());
                },
              ),
              const SizedBox(width: 12),
              const Text(
                "排序",
                style: TextStyle(fontSize: 11, color: SonoraColors.text3),
              ),
              const SizedBox(width: 4),
              DropdownButton<String>(
                value: _librarySort,
                dropdownColor: SonoraColors.surface,
                style: const TextStyle(color: SonoraColors.text, fontSize: 12),
                items: const <DropdownMenuItem<String>>[
                  DropdownMenuItem(value: "name", child: Text("名称")),
                  DropdownMenuItem(value: "artist", child: Text("艺人")),
                  DropdownMenuItem(value: "year", child: Text("年份")),
                  DropdownMenuItem(value: "recent", child: Text("最近加入")),
                ],
                onChanged: (v) {
                  if (v != null) {
                    setState(() => _librarySort = v);
                    _settings.librarySort = v;
                    unawaited(_saveSettings());
                  }
                },
              ),
              const Spacer(),
              if (_letterFilter.isNotEmpty)
                TextButton(
                  onPressed: () => setState(() => _letterFilter = ""),
                  child: const Text("清除首字母"),
                ),
            ],
          ),
          const SizedBox(height: 4),
          _letterBar(available),
        ],
      ),
    );
  }

  /// Fetch tracks for one album on the active library.
  Future<List<SongInfo>> _albumTracks(AlbumInfo album) async {
    if (_activeLibrary == "lms") {
      final target = _target;
      if (target == null) return const <SongInfo>[];
      return fetchLmsTracks(target, album: album.name, onError: _log);
    }
    final target = _navidromeTarget();
    if (target == null) return const <SongInfo>[];
    return fetchNavidromeAlbum(target, album.id, onError: _log);
  }

  /// Fetch tracks for a whole artist/genre/year group. LMS filters one cached
  /// full-track response locally; OpenSubsonic reads a bounded set of albums
  /// so a 30-album genre does not issue 30 requests at once.
  Future<List<SongInfo>> _groupTracks(List<AlbumInfo> albums) async {
    if (albums.isEmpty) return const <SongInfo>[];
    if (_activeLibrary == "lms") {
      final target = _target;
      if (target == null) return const <SongInfo>[];
      final all = await fetchLmsTracks(target, onError: _log);
      return all.where((s) {
        switch (_libraryGrouping) {
          case LibraryGrouping.artist:
            return s.artist == _groupArtist;
          case LibraryGrouping.genre:
            return s.genre == _groupGenre;
          case LibraryGrouping.year:
            return s.year == _groupYear;
          case LibraryGrouping.all:
            return true;
        }
      }).toList();
    }
    final target = _navidromeTarget();
    if (target == null) return const <SongInfo>[];
    final chosen = albums.take(12).toList();
    final pages = await Future.wait(
      chosen.map((a) => fetchNavidromeAlbum(target, a.id, onError: _log)),
    );
    return pages.expand((p) => p).toList();
  }

  Future<void> _toggleExpansion(
    String key,
    Future<List<SongInfo>> Function() loader,
  ) async {
    if (_expandedKey == key) {
      setState(() {
        _expandedKey = null;
        _expandedTracks = const <SongInfo>[];
      });
      return;
    }
    if (mounted) setState(() => _loadingTracks = true);
    final songs = await loader();
    if (!mounted) return;
    setState(() {
      _expandedKey = key;
      _expandedTracks = songs;
      _loadingTracks = false;
      _songs = songs;
      _source = _activeLibrary == "lms" ? "lms" : "navidrome";
    });
  }

  Future<void> _openAlbum(AlbumInfo album) async {
    final key = "album:${album.id}";
    setState(() {
      _detailAlbum = album;
      _expandedKey = null;
      _expandedTracks = const <SongInfo>[];
      _loadingTracks = true;
    });
    final songs = await _albumTracks(album);
    if (!mounted) return;
    setState(() {
      _expandedKey = key;
      _expandedTracks = songs;
      _loadingTracks = false;
      _songs = songs;
      _source = _activeLibrary == "lms" ? "lms" : "navidrome";
    });
    if (_activeLibrary == "navidrome") {
      final target = _navidromeTarget();
      if (target == null) return;
      final note = await fetchNavidromeAlbumNote(target, album.id, onError: _log);
      final bio = await fetchNavidromeArtistBio(
        target,
        album.artistId,
        onError: _log,
      );
      if (!mounted) return;
      setState(() {
        _albumNote = note;
        _artistBio = bio;
      });
    }
  }

  void _closeAlbumDetail() {
    setState(() {
      _detailAlbum = null;
      _expandedKey = null;
      _expandedTracks = const <SongInfo>[];
      _albumNote = "";
      _artistBio = "";
    });
  }

  Future<void> _toggleGroup(List<AlbumInfo> albums) {
    final key =
        "group:${_groupingLabel(_libraryGrouping)}:$_groupValueText";
    return _toggleExpansion(key, () => _groupTracks(albums));
  }

  Widget _trackListHeader() {
    return Padding(
      padding: const EdgeInsets.only(left: 56, bottom: 4),
      child: Text("曲目 ${_expandedTracks.length} 首 · 点击直接播放"),
    );
  }

  Widget _expandedTrackList(
    String key, {
    bool includeHeader = true,
  }) {
    if (_expandedKey != key) return const SizedBox.shrink();
    if (_loadingTracks) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: LinearProgressIndicator(),
      );
    }
    if (_expandedTracks.isEmpty) {
      return const Padding(
        padding: EdgeInsets.only(left: 56, bottom: 8),
        child: Text("没有可展开的曲目", style: TextStyle(color: Colors.grey)),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (includeHeader) _trackListHeader(),
        ..._expandedTracks.asMap().entries.map(
          (e) => _songTile(
            context,
            e.value,
            active: e.value.id == _status.trackId,
            leading: Text(
              e.value.trackText.isEmpty ? "♪" : e.value.trackText,
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
            subtitle: e.value.metaText.isEmpty
                ? null
                : Text(e.value.metaText, style: const TextStyle(fontSize: 11)),
            trailing: const Icon(Icons.play_arrow, size: 18),
            // Load the whole album queue with play_index, never a single
            // track: a single load collapses LMS's server queue to one item.
            onTap: () => unawaited(
              _playSongList(_expandedTracks, startIndex: e.key),
            ),
          ),
        ),
        const Divider(),
      ],
    );
  }

  ImageProvider? _albumCoverProvider(AlbumInfo album, int size) {
    if (_activeLibrary == "lms") {
      final cid = album.coverId;
      final target = _target;
      if (cid.isNotEmpty && target != null) {
        return LmsCoverImage(target: target, coverId: cid, size: size);
      }
      return null;
    }
    return album.coverUrl.isEmpty ? null : NetworkImage(album.coverUrl);
  }

  Widget _detailCover(AlbumInfo album) {
    final provider = _albumCoverProvider(album, 180);
    return Container(
      width: 72,
      height: 72,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: SonoraColors.surface2,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0x33FFFFFF)),
      ),
      child: provider == null
          ? const Icon(Icons.album, color: SonoraColors.text3, size: 30)
          : Image(
              image: provider,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const Icon(
                Icons.album,
                color: SonoraColors.text3,
                size: 30,
              ),
            ),
    );
  }

  /// Everything above the track list on the album detail page.
  List<Widget> _albumDetailHeaderWidgets() {
    final album = _detailAlbum!;
    return <Widget>[
      Row(
        children: <Widget>[
          TextButton.icon(
            onPressed: _closeAlbumDetail,
            icon: const Icon(Icons.arrow_back, size: 16),
            label: const Text("返回曲库", style: TextStyle(fontSize: 12)),
          ),
          const Spacer(),
          const Text(
            "专辑详情",
            style: TextStyle(fontSize: 11, color: SonoraColors.text3),
          ),
        ],
      ),
      const SizedBox(height: 6),
      SonoraGlassPanel(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _detailCover(album),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    album.name,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                      color: SonoraColors.text,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    album.artist.isEmpty ? "未知艺人" : album.artist,
                    style: const TextStyle(
                      fontSize: 12,
                      color: SonoraColors.text2,
                    ),
                  ),
                  if (album.metaText.isNotEmpty)
                    Text(
                      album.metaText,
                      style: const TextStyle(
                        fontSize: 11,
                        color: SonoraColors.text3,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      if (_albumNote.isNotEmpty) ...<Widget>[
        const SizedBox(height: 8),
        _infoCard("专辑简介", _albumNote),
      ],
      if (_artistBio.isNotEmpty) ...<Widget>[
        const SizedBox(height: 8),
        _infoCard("艺人简介", _artistBio),
      ],
      const SizedBox(height: 4),
      _scrapeButton("albumDetail", label: "刮削专辑/艺人资料"),
      const SizedBox(height: 10),
    ];
  }

  List<Widget> _albumDetailWidgets() {
    final album = _detailAlbum!;
    return <Widget>[
      ..._albumDetailHeaderWidgets(),
      if (_loadingTracks) const LinearProgressIndicator(),
      _expandedTrackList("album:${album.id}"),
    ];
  }

  List<Widget> _albumCards(List<AlbumInfo> albums) {
    if (_libraryView == "grid") {
      return <Widget>[
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 170,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            childAspectRatio: 0.80,
          ),
          itemCount: albums.length,
          itemBuilder: (context, i) {
            final a = albums[i];
            final selected = _detailAlbum?.id == a.id;
            final provider = _albumCoverProvider(a, 240);
            return InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => unawaited(_openAlbum(a)),
              child: SonoraGlassPanel(
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: Container(
                        width: double.infinity,
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          color: SonoraColors.surface2,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: selected
                                ? SonoraColors.primary
                                : const Color(0x22FFFFFF),
                          ),
                        ),
                        child: provider == null
                            ? const Icon(
                                Icons.album,
                                color: SonoraColors.text3,
                                size: 34,
                              )
                            : Image(
                                image: provider,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => const Icon(
                                  Icons.album,
                                  color: SonoraColors.text3,
                                  size: 34,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      a.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: SonoraColors.text,
                      ),
                    ),
                    Text(
                      a.artist.isEmpty ? "未知艺人" : a.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: SonoraColors.text3,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ];
    }
    return albums.map((a) {
      return ListTile(
        leading: _albumCover(a),
        title: Text(a.name),
        subtitle: Text(
          [
            a.artist.isEmpty ? "未知艺人" : a.artist,
            if (a.metaText.isNotEmpty) a.metaText,
          ].join(" · "),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => unawaited(_openAlbum(a)),
      );
    }).toList();
  }

  double _progressValue() {
    final d = _status.duration;
    if (_seeking) {
      return _seekValue.clamp(0.0, d <= 0 ? 1.0 : d.toDouble());
    }
    if (d <= 0) return 0;
    final pos = _status.position;
    return pos > d ? d.toDouble() : pos.toDouble();
  }

  ImageProvider? _coverProvider(int size) {
    if (_source == "navidrome") {
      final url = _currentSong?.coverUrl ?? _status.artworkUrl;
      if (url.isNotEmpty) return NetworkImage(url);
    } else {
      final cid = _status.coverId;
      final target = _target;
      if (cid.isNotEmpty && target != null) {
        return LmsCoverImage(target: target, coverId: cid, size: size);
      }
    }
    return null;
  }

  Widget _playbackCover({double side = 220}) {
    final provider = _coverProvider(side.toInt() * 2);
    return Container(
      width: side,
      height: side,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: SonoraColors.surface2,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0x55FFFFFF)),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x99000000),
            blurRadius: 48,
            offset: Offset(0, 22),
          ),
          BoxShadow(color: Color(0x33E3A45A), blurRadius: 28),
        ],
      ),
      child: provider == null
          ? Icon(Icons.album, size: side * 0.42, color: SonoraColors.text3)
          : Image(
              image: provider,
              fit: BoxFit.cover,
              width: side,
              height: side,
              errorBuilder: (_, __, ___) => Icon(
                Icons.album,
                size: side * 0.42,
                color: SonoraColors.text3,
              ),
            ),
    );
  }

  Widget _progressSlider() {
    // SoLoud decodes FLAC natively: seeking is accurate on both the local copy
    // and the pull-buffer HTTP stream, so the slider is always draggable.
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        activeTrackColor: SonoraColors.primary,
        inactiveTrackColor: SonoraColors.line,
        thumbColor: const Color(0xB3EBC780),
        thumbShape: const RoundSliderThumbShape(
          enabledThumbRadius: 5,
          elevation: 0,
          pressedElevation: 0,
        ),
        trackHeight: 3,
        overlayColor: const Color(0x22E3A45A),
        valueIndicatorColor: SonoraColors.primaryDark,
      ),
      child: Slider(
        value: _progressValue(),
        max: _status.duration == 0 ? 1 : _status.duration.toDouble(),
        onChanged: (v) {
          setState(() {
            _seeking = true;
            _seekValue = v;
          });
        },
        onChangeEnd: (v) {
          setState(() {
            _seeking = false;
            _seekValue = v;
          });
          unawaited(_seek(v.round()));
        },
      ),
    );
  }

  Widget _transportRow({bool compact = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        SonoraRoundButton(
          icon: Icons.skip_previous,
          tooltip: "上一首",
          onPressed: () => unawaited(_skip(-1)),
          size: compact ? 42 : 48,
        ),
        const SizedBox(width: 18),
        SonoraRoundButton(
          icon: _status.isPlaying ? Icons.pause : Icons.play_arrow,
          tooltip: _status.isPlaying ? "暂停" : "播放",
          onPressed: () => unawaited(_togglePlay()),
          prominent: true,
          size: compact ? 58 : 66,
        ),
        const SizedBox(width: 18),
        SonoraRoundButton(
          icon: Icons.skip_next,
          tooltip: "下一首",
          onPressed: () => unawaited(_skip(1)),
          size: compact ? 42 : 48,
        ),
      ],
    );
  }

  Widget _bigScreenCompactTransport() {
    return SonoraRoundButton(
      icon: _status.isPlaying ? Icons.pause : Icons.play_arrow,
      tooltip: _status.isPlaying ? "暂停" : "播放",
      onPressed: () => unawaited(_togglePlay()),
      prominent: true,
      size: 46,
    );
  }

  Widget _albumCover(AlbumInfo album) {
    if (_activeLibrary == "lms") {
      final cid = album.coverId;
      final target = _target;
      if (cid.isNotEmpty && target != null) {
        return CircleAvatar(
          backgroundColor: SonoraColors.surface2,
          backgroundImage: LmsCoverImage(target: target, coverId: cid),
          child: null,
        );
      }
      return const CircleAvatar(child: Icon(Icons.album));
    }
    return CircleAvatar(
      backgroundColor: Colors.grey.shade200,
      backgroundImage:
          album.coverUrl.isEmpty ? null : NetworkImage(album.coverUrl),
      child: album.coverUrl.isEmpty ? const Icon(Icons.album) : null,
    );
  }

  List<Widget> _lmsLibraryWidgets() {
    if (_detailAlbum != null) return _albumDetailWidgets();
    final showIndex = _libraryGrouping != LibraryGrouping.all && !_hasGroupValue;
    if (showIndex) {
      return <Widget>[
        _libraryGroupingBar(),
        const SizedBox(height: 8),
        Text("${_groupingLabel(_libraryGrouping)}索引 · $_currentServerName"),
        const Divider(),
        ..._libraryIndexWidgets(),
      ];
    }
    final albums = _filteredAlbums(_lmsAlbums);
    return <Widget>[
      _libraryToolbar(),
      Row(
        children: <Widget>[
          Text("LMS 专辑 ${albums.length} / ${_lmsAlbums.length} 张"),
          const Spacer(),
          ElevatedButton.icon(
            onPressed: _busy ? null : () => unawaited(_loadLmsAlbums()),
            icon: const Icon(Icons.refresh),
            label: const Text("加载专辑"),
          ),
        ],
      ),
      _libraryGroupingBar(),
      if (_hasGroupValue) ...<Widget>[
        _libraryBreadcrumb(),
        ListTile(
          leading: const CircleAvatar(child: Icon(Icons.playlist_play)),
          title: Text("展开「$_groupValueText」全部曲目"),
          subtitle: const Text("按当前分组汇总曲目，点击直接播放"),
          trailing: Icon(
            _expandedKey.toString().startsWith("group:")
                ? Icons.expand_less
                : Icons.expand_more,
          ),
          onTap: () => unawaited(_toggleGroup(albums)),
        ),
        _expandedTrackList(
          "group:${_groupingLabel(_libraryGrouping)}:$_groupValueText",
        ),
      ],
      ..._albumCards(albums),
    ];
  }

  List<Widget> _navLibraryWidgets() {
    if (_detailAlbum != null) return _albumDetailWidgets();
    final showIndex = _libraryGrouping != LibraryGrouping.all && !_hasGroupValue;
    if (showIndex) {
      return <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: _field("搜索歌曲 / 专辑", _navSearch)),
            const SizedBox(width: 8),
            ElevatedButton.icon(
              onPressed: _busy ? null : () => unawaited(_searchNavidrome()),
              icon: const Icon(Icons.search),
              label: const Text("搜索"),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _libraryGroupingBar(),
        const SizedBox(height: 8),
        Text("${_groupingLabel(_libraryGrouping)}索引 · $_currentServerName"),
        const Divider(),
        ..._libraryIndexWidgets(),
      ];
    }
    final albums = _filteredAlbums(_albums);
    return <Widget>[
      _libraryToolbar(),
      Row(
        children: <Widget>[
          Expanded(child: _field("搜索歌曲 / 专辑", _navSearch)),
          const SizedBox(width: 8),
          ElevatedButton.icon(
            onPressed: _busy ? null : () => unawaited(_searchNavidrome()),
            icon: const Icon(Icons.search),
            label: const Text("搜索"),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Row(
        children: <Widget>[
          ElevatedButton.icon(
            onPressed: _busy ? null : () => unawaited(_loadAlbums()),
            icon: const Icon(Icons.library_music_outlined),
            label: const Text("加载专辑"),
          ),
          const SizedBox(width: 8),
          _libraryGroupingBar(),
        ],
      ),
      if (_hasGroupValue) ...<Widget>[
        _libraryBreadcrumb(),
        ListTile(
          leading: const CircleAvatar(child: Icon(Icons.playlist_play)),
          title: Text("展开「$_groupValueText」全部曲目"),
          subtitle: const Text("汇总当前分组的曲目，点击直接播放"),
          trailing: Icon(
            _expandedKey.toString().startsWith("group:")
                ? Icons.expand_less
                : Icons.expand_more,
          ),
          onTap: () => unawaited(_toggleGroup(albums)),
        ),
        _expandedTrackList(
          "group:${_groupingLabel(_libraryGrouping)}:$_groupValueText",
        ),
      ],
      const Divider(),
      Text("专辑 ${albums.length} / ${_albums.length} 张 · $_currentServerName"),
      if (_albumNote.isNotEmpty) _infoCard("专辑简介", _albumNote),
      if (_artistBio.isNotEmpty) _infoCard("艺人简介", _artistBio),
      ..._albumCards(albums),
    ];
  }

  Widget _helpText(String key) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        coreParamHelp[key] ?? "",
        style: const TextStyle(fontSize: 12, color: SonoraColors.text2),
      ),
    );
  }

  void _loadActiveServerIntoControllers() {
    final key = _selectedServerKey;
    OpenSubsonicServer? s;
    if (key != "lms") {
      for (final item in _settings.servers) {
        if (item.id == key) {
          s = item;
          break;
        }
      }
      s ??= _activeServer;
    }
    final creds = s?.credsPath ?? "";
    _navName.text = s?.name ?? "我的音乐服务器";
    _navHost.text = s?.host ?? "";
    _navExternalHost.text = s?.externalHost ?? "";
    _navUser.text = s?.user ?? "";
    _navPass.text = s?.password ?? "";
    _navCreds.text = creds.isEmpty && (s?.user ?? "").isEmpty
        ? defaultNavCredsPath
        : creds;
  }

  void _syncActiveServerFromControllers() {
    final key = _selectedServerKey;
    if (key == "lms" || key.isEmpty) return;
    final name = _navName.text.trim().isEmpty
        ? "我的音乐服务器"
        : _navName.text.trim();
    final host = _navHost.text.trim();
    final user = _navUser.text.trim();
    final password = _navPass.text;
    var credsPath = _navCreds.text.trim();
    if (credsPath.isEmpty && user.isEmpty && password.isEmpty) {
      credsPath = defaultNavCredsPath;
      _navCreds.text = credsPath;
    }
    final index = _settings.servers.indexWhere((item) => item.id == key);
    if (index >= 0) {
      final s = _settings.servers[index];
      // Defensive guard: a controller that was never loaded must not erase
      // an existing server address during an unrelated settings save.
      final controllersEmpty = host.isEmpty &&
          _navExternalHost.text.trim().isEmpty &&
          user.isEmpty &&
          password.isEmpty;
      if (controllersEmpty && s.host.isNotEmpty) return;
      if (s.host != host || s.externalHost != _navExternalHost.text.trim()) {
        _navResolvedHost = "";
        _navResolvedServerId = "";
        _navLastProbe = null;
      }
      _settings.servers[index] = s.copyWith(
        name: name,
        host: host,
        externalHost: _navExternalHost.text.trim(),
        user: user,
        password: password,
        credsPath: credsPath,
      );
    }
  }

  Future<String?> _pickServerType() async {
    if (!mounted) return null;
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: SonoraColors.surface,
        title: Text("添加服务器", style: SonoraType.displayOf(17)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const Text(
              "选择服务器类型",
              style: TextStyle(fontSize: 12, color: SonoraColors.text3),
            ),
            const SizedBox(height: 10),
            Card(
              child: ListTile(
                leading: const Icon(Icons.dns_outlined),
                title: Text(
                  serverTypeTitles[SonoraServerType.lms] ?? "LMS 音乐服务器",
                ),
                subtitle: const Text(
                  "Lyrion / Logitech Media Server · squeezelite 播放",
                  style: TextStyle(fontSize: 11),
                ),
                onTap: () => Navigator.of(context).pop(SonoraServerType.lms),
              ),
            ),
            Card(
              child: ListTile(
                leading: const Icon(Icons.cloud_outlined),
                title: Text(
                  serverTypeTitles[SonoraServerType.subsonic] ??
                      "Subsonic REST 服务器",
                ),
                subtitle: const Text(
                  "Navidrome / OpenSubsonic REST · 应用内播放",
                  style: TextStyle(fontSize: 11),
                ),
                onTap: () =>
                    Navigator.of(context).pop(SonoraServerType.subsonic),
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text("取消"),
          ),
        ],
      ),
    );
  }

  TextField _draftField(
    String label,
    TextEditingController controller, {
    bool obscure = false,
  }) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      decoration: InputDecoration(labelText: label, isDense: true),
    );
  }

  Future<String> _testServerDraft({
    required String type,
    required TextEditingController name,
    required TextEditingController host,
    required TextEditingController port,
    required TextEditingController slim,
    required TextEditingController user,
    required TextEditingController pass,
    required TextEditingController creds,
    required TextEditingController external,
  }) async {
    if (type == SonoraServerType.lms) {
      final target = LmsTarget(
        host: host.text.trim(),
        port: int.tryParse(port.text.trim()) ?? 9000,
        slimPort: int.tryParse(slim.text.trim()) ?? 3483,
        user: user.text.trim().isEmpty ? null : user.text.trim(),
        pass: pass.text.isEmpty ? null : pass.text,
      );
      final info = await probeLms(target, onError: (_) {});
      if (info.reachable) {
        return "连接成功 · ${info.version.isEmpty ? "版本未知" : info.version}";
      }
      return "连接失败 · ${info.error ?? "请检查地址与端口"}";
    }

    var u = user.text.trim();
    var pw = pass.text;
    if ((u.isEmpty || pw.isEmpty) && creds.text.trim().isNotEmpty) {
      final c = readCreds(creds.text.trim());
      u = c["user"] ?? c["lms_user"] ?? "";
      pw = c["password"] ?? c["pass"] ?? "";
    }
    if (u.isEmpty || pw.isEmpty) return "凭证不完整，请填写账号密码或凭证路径";
    final address = host.text.trim().isNotEmpty
        ? host.text.trim()
        : external.text.trim();
    if (address.isEmpty) return "请先填写服务器地址";
    final info = await probeNavidrome(
      NavidromeTarget(
        host: address,
        auth: SubsonicAuth(
          user: u,
          password: pw,
          salt: DateTime.now().microsecondsSinceEpoch.toString(),
        ),
      ),
      onError: (_) {},
    );
    if (info.reachable) {
      return "连接成功 · ${info.version.isEmpty ? "版本未知" : info.version}";
    }
    return "连接失败 · ${info.error ?? "请检查地址与账号"}";
  }

  void _applyLmsToControllers(LmsServer server) {
    _lmsNameCtrl.text = server.name;
    _host.text = server.host;
    _port.text = server.port;
    _slim.text = server.slimPort;
    _user.text = server.user;
    _pass.text = server.password;
    _lmsCreds.text = server.credsPath;
  }

  void _syncActiveLmsFromControllers() {
    var index = _settings.lmsServers.indexWhere(
      (s) => s.id == _settings.activeLmsId,
    );
    if (index < 0) {
      _settings.lmsServers.add(
        LmsServer(
          id: _settings.activeLmsId,
          name: _lmsNameCtrl.text.trim(),
          host: _host.text.trim(),
        ),
      );
      index = _settings.lmsServers.length - 1;
    }
    final old = _settings.lmsServers[index];
    final host = _host.text.trim();
    // Never erase an existing address from an unloaded controller.
    if (host.isEmpty && old.host.isNotEmpty) return;
    final name = _lmsNameCtrl.text.trim().isEmpty
        ? "我的 LMS 服务器"
        : _lmsNameCtrl.text.trim();
    _settings.lmsServers[index] = old.copyWith(
      name: name,
      host: host,
      port: _port.text.trim(),
      slimPort: _slim.text.trim(),
      user: _user.text.trim(),
      password: _pass.text,
      credsPath: _lmsCreds.text.trim(),
    );
  }

  Future<void> _showServerEditor({String? editKey}) async {
    String? type;
    String? editingId;
    if (editKey != null) {
      final cut = editKey.indexOf(":");
      if (cut > 0) {
        type = editKey.substring(0, cut);
        editingId = editKey.substring(cut + 1);
      }
    } else {
      type = await _pickServerType();
    }
    if (type != SonoraServerType.lms &&
        type != SonoraServerType.subsonic) {
      return;
    }
    if (!mounted) return;

    final lms = type == SonoraServerType.lms && editingId != null
        ? _settings.lmsServers.firstWhere(
            (s) => s.id == editingId,
            orElse: () => _settings.lmsServers.first,
          )
        : null;
    final sub = type == SonoraServerType.subsonic && editingId != null
        ? _settings.servers.firstWhere(
            (s) => s.id == editingId,
            orElse: () => _settings.servers.first,
          )
        : null;

    final nameCtrl = TextEditingController(
      text: lms?.name ?? sub?.name ?? "我的音乐服务器",
    );
    final hostCtrl = TextEditingController(
      text: type == SonoraServerType.lms
          ? (lms?.host ?? "192.168.199.2")
          : (sub?.host ?? ""),
    );
    final portCtrl = TextEditingController(
      text: lms?.port ?? "9000",
    );
    final slimCtrl = TextEditingController(
      text: lms?.slimPort ?? "3483",
    );
    final userCtrl = TextEditingController(
      text: type == SonoraServerType.lms ? (lms?.user ?? "") : (sub?.user ?? ""),
    );
    final passCtrl = TextEditingController(
      text: type == SonoraServerType.lms
          ? (lms?.password ?? "")
          : (sub?.password ?? ""),
    );
    final credsCtrl = TextEditingController(
      text: type == SonoraServerType.lms
          ? (lms?.credsPath ?? "")
          : (sub?.credsPath ?? ""),
    );
    final externalCtrl = TextEditingController(text: sub?.externalHost ?? "");
    final status = ValueNotifier<String>("");
    final testing = ValueNotifier<bool>(false);

    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: SonoraColors.surface,
        title: Text(
          "${editingId == null ? "添加" : "修改"}${serverTypeTitles[type] ?? "服务器"}",
          style: SonoraType.displayOf(17),
        ),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _draftField("服务器名称", nameCtrl),
                const SizedBox(height: 8),
                if (type == SonoraServerType.lms) ...<Widget>[
                  _draftField("主机（IP 或域名）", hostCtrl),
                  const SizedBox(height: 8),
                  _draftField("JSON-RPC 端口", portCtrl),
                  const SizedBox(height: 8),
                  _draftField("slimproto 端口", slimCtrl),
                  const SizedBox(height: 8),
                ] else ...<Widget>[
                  _draftField("内网地址（IP:端口）", hostCtrl),
                  const SizedBox(height: 8),
                  _draftField("外网地址（域名，可选）", externalCtrl),
                  const SizedBox(height: 8),
                ],
                _draftField("账号", userCtrl),
                const SizedBox(height: 8),
                _draftField("密码", passCtrl, obscure: true),
                const SizedBox(height: 8),
                _draftField(
                  type == SonoraServerType.lms
                      ? "旧配置路径（只读导入，可选）"
                      : "凭证路径（账号密码为空时读取）",
                  credsCtrl,
                ),
                const SizedBox(height: 10),
                ValueListenableBuilder<String>(
                  valueListenable: status,
                  builder: (context, text, _) => Text(
                    text,
                    style: TextStyle(
                      fontSize: 12,
                      color: text.startsWith("连接成功")
                          ? Colors.green.shade700
                          : SonoraColors.text3,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text("取消"),
          ),
          ValueListenableBuilder<bool>(
            valueListenable: testing,
            builder: (context, busy, _) => TextButton(
              onPressed: busy
                  ? null
                  : () async {
                      testing.value = true;
                      status.value = "正在测试连接…";
                      final text = await _testServerDraft(
                        type: type!,
                        name: nameCtrl,
                        host: hostCtrl,
                        port: portCtrl,
                        slim: slimCtrl,
                        user: userCtrl,
                        pass: passCtrl,
                        creds: credsCtrl,
                        external: externalCtrl,
                      );
                      testing.value = false;
                      status.value = text;
                      _log("测试 $type 服务器：$text");
                    },
              child: const Text("测试连接"),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text("保存"),
          ),
        ],
      ),
    );
    if (saved != true || !mounted) return;

    _syncActiveServerFromControllers();
    _syncActiveLmsFromControllers();
    final id = editingId ?? DateTime.now().microsecondsSinceEpoch.toString();
    if (type == SonoraServerType.lms) {
      final draft = LmsServer(
        id: id,
        name: nameCtrl.text.trim().isEmpty ? "我的 LMS 服务器" : nameCtrl.text.trim(),
        host: hostCtrl.text.trim(),
        port: portCtrl.text.trim(),
        slimPort: slimCtrl.text.trim(),
        user: userCtrl.text.trim(),
        password: passCtrl.text,
        credsPath: credsCtrl.text.trim(),
      );
      final i = _settings.lmsServers.indexWhere((s) => s.id == id);
      setState(() {
        if (i >= 0) {
          _settings.lmsServers[i] = draft;
        } else {
          _settings.lmsServers.add(draft);
        }
        _settings.activeLmsId = id;
        _selectedServerKey = "lms";
        _applyLmsToControllers(draft);
      });
      await _saveSettings();
      _settingsRevision.value++;
      if (_activeLibrary == "lms") {
        await _connect();
        await _loadLmsAlbums(force: true);
      } else {
        await _switchLibrary("lms");
      }
      _log("${editingId == null ? "添加" : "修改"} LMS 服务器：${draft.name}");
    } else {

    final draft = OpenSubsonicServer(
      id: id,
      name: nameCtrl.text.trim().isEmpty ? "我的音乐服务器" : nameCtrl.text.trim(),
      host: hostCtrl.text.trim(),
      externalHost: externalCtrl.text.trim(),
      user: userCtrl.text.trim(),
      password: passCtrl.text,
      credsPath: credsCtrl.text.trim(),
    );
    final i = _settings.servers.indexWhere((s) => s.id == id);
    setState(() {
      if (i >= 0) {
        _settings.servers[i] = draft;
      } else {
        _settings.servers.add(draft);
      }
      _settings.activeServerId = id;
      _selectedServerKey = id;
    });
    _navResolvedHost = "";
    _navResolvedServerId = "";
    _navLastProbe = null;
    _loadActiveServerIntoControllers();
    await _saveSettings();
    await _switchServer(id);
    _settingsRevision.value++;
    _log("${editingId == null ? "添加" : "修改"} Subsonic REST 服务器：${draft.name}");
    }

    for (final c in <TextEditingController>[
      nameCtrl,
      hostCtrl,
      portCtrl,
      slimCtrl,
      userCtrl,
      passCtrl,
      credsCtrl,
      externalCtrl,
    ]) {
      c.dispose();
    }
    status.dispose();
    testing.dispose();
  }

  Future<void> _switchLmsServer(String id) async {
    _syncActiveLmsFromControllers();
    final wanted = _settings.lmsServers.firstWhere(
      (s) => s.id == id,
      orElse: () => _settings.lmsServers.first,
    );
    if (mounted) {
      setState(() {
        _settings.activeLmsId = wanted.id;
        _selectedServerKey = "lms";
      });
    } else {
      _settings.activeLmsId = wanted.id;
      _selectedServerKey = "lms";
    }
    _applyLmsToControllers(wanted);
    await _saveSettings();
    _settingsRevision.value++;
    if (_activeLibrary == "lms") {
      await _stopCore();
      await _connect();
      await _loadLmsAlbums(force: true);
    } else {
      await _switchLibrary("lms");
    }
    _log("已切换到 LMS 服务器：${wanted.name}");
  }

  Future<void> _deleteLmsServer(String id) async {
    if (_settings.lmsServers.length <= 1) {
      _log("至少保留一台 LMS 服务器");
      return;
    }
    _syncActiveLmsFromControllers();
    final removed = _settings.lmsServers.firstWhere(
      (s) => s.id == id,
      orElse: () => _settings.lmsServers.first,
    );
    setState(() {
      _settings.lmsServers.removeWhere((s) => s.id == id);
      if (_settings.activeLmsId == id) {
        _settings.activeLmsId = _settings.lmsServers.first.id;
      }
      _selectedServerKey = "lms";
    });
    _applyLmsToControllers(_settings.activeLms ?? _settings.lmsServers.first);
    await _saveSettings();
    if (_activeLibrary == "lms") {
      await _stopCore();
      await _connect();
      await _loadLmsAlbums(force: true);
    }
    _settingsRevision.value++;
    _log("已删除 LMS 服务器：${removed.name}");
  }

  Future<void> _deleteServer(String id) async {
    if (_settings.servers.length <= 1) {
      _log("至少保留一台服务器");
      return;
    }
    _syncActiveServerFromControllers();
    final removed = _settings.servers.firstWhere(
      (s) => s.id == id,
      orElse: () => _settings.servers.first,
    );
    if (mounted) {
      setState(() {
        _settings.servers.removeWhere((s) => s.id == id);
        if (_settings.activeServerId == id) {
          _settings.activeServerId = _settings.servers.first.id;
        }
        if (_selectedServerKey == id) {
          _selectedServerKey = _settings.servers.first.id;
        }
      });
    } else {
      _settings.servers.removeWhere((s) => s.id == id);
      if (_settings.activeServerId == id) {
        _settings.activeServerId = _settings.servers.first.id;
      }
      if (_selectedServerKey == id) {
        _selectedServerKey = _settings.servers.first.id;
      }
    }
    _loadActiveServerIntoControllers();
    await _saveSettings();
    if (_activeLibrary == "navidrome") await _loadAlbums();
    _log("已删除服务器：${removed.name}");
  }

  Future<void> _saveSettings() async {
    _coreParams = _collectParamsFromFields();
    _syncActiveServerFromControllers();
    _syncActiveLmsFromControllers();
    _settings
      ..lmsName = _lmsNameCtrl.text.trim().isEmpty
          ? "我的 LMS 服务器"
          : _lmsNameCtrl.text.trim()
      ..lmsHost = _host.text.trim()
      ..lmsPort = _port.text.trim()
      ..slimPort = _slim.text.trim()
      ..lmsUser = _user.text.trim()
      ..lmsPassword = _pass.text
      ..lmsCredsPath = _lmsCreds.text.trim()
      ..activeLibrary = _activeLibrary
      ..appZipUrl = _appZipUrl.text.trim()
      ..appSumsUrl = _appSumsUrl.text.trim()
      ..coreParams = _coreParams;
    try {
      if (!sonoraHeadless) await _settingsStore.save(_settings);
      _log(
        "配置已保存（上次输出设备：${_coreParams.device.isEmpty ? '默认' : _coreParams.device}）",
      );
    } catch (e) {
      _log("配置保存失败 ${e.toString().split("\n").first}");
    }
  }

  Future<void> _scanOutputDevices() async {
    var core = CoreRunner.userCorePath();
    if (!File(core).existsSync()) {
      final bundled = CoreRunner.bundledCorePath();
      if (bundled != null && File(bundled).existsSync()) core = bundled;
    }
    if (!File(core).existsSync()) {
      _log("找不到核心二进制，无法扫描输出设备");
      return;
    }
    try {
      final r = await Process.run(core, [
        "-l",
      ]).timeout(const Duration(seconds: 8));
      final devices = parseOutputDevices("${r.stdout}\n${r.stderr}");
      if (!mounted) return;
      setState(() {
        _deviceOptions = devices;
        if (devices.isNotEmpty &&
            !devices.any(
              (d) => d.id == _coreParams.device || d.name == _coreParams.device,
            )) {
          _coreParams = _coreParams.copyWith(
            device: devices.first.name,
            deviceName: devices.first.name,
            profile: "custom",
          );
        }
      });
      _log("扫描到 ${devices.length} 个输出设备");
    } catch (e) {
      _log("设备扫描失败 ${e.toString().split("\n").first}");
    }
  }

  void _applyCoreProfile(String profile) {
    final p = paramsForProfile(profile, base: _collectParamsFromFields());
    setState(() => _coreParams = p);
    _syncParamControllers();
    _log("已套用音质预设：${coreProfiles[profile] ?? profile}");
  }

  Future<void> _switchServer(String id) async {
    final requested = _settings.servers.firstWhere(
      (s) => s.id == id,
      orElse: () => _settings.servers.first,
    );
    if (!mounted) return;
    // Settings is a pushed route: refresh both the parent tree and its own
    // notifier so the switch is visible before any network work begins.
    setState(() {
      _busy = true;
      _navResolvedHost = "";
      _navResolvedServerId = "";
      _navLastProbe = null;
      _navConnected = false;
      _navStatusText = "正在切换到 ${requested.name}…";
    });
    _settingsRevision.value++;
    try {
      _syncActiveServerFromControllers();
      final server = _settings.servers.firstWhere(
        (s) => s.id == id,
        orElse: () => _settings.servers.first,
      );
      void apply() {
        _settings.activeServerId = server.id;
        _selectedServerKey = server.id;
        _activeLibrary = "navidrome";
        _source = "navidrome";
        _audioInfo = _currentSong?.audio;
        _albums = const <AlbumInfo>[];
        _songs = const <SongInfo>[];
        _albumNote = "";
        _artistBio = "";
        _lyrics = const <LyricLine>[];
        _lastLyricScrollIndex = -1;
        _trackInfo = const <String, String>{};
        _artistImages = <String, String>{};
        _artistCoverUrls = <String, String>{};
        _libraryGrouping = LibraryGrouping.all;
        _groupArtist = null;
        _groupGenre = null;
        _groupYear = null;
        _letterFilter = "";
      }

      setState(apply);
      _loadActiveServerIntoControllers();
      await _stopCore();
      await _saveSettings();
      _settingsRevision.value++;
      await _loadAlbums(force: true);
      if (mounted) _settingsRevision.value++;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _switchLibrary(String id) async {
    if (id != "lms" && id != "navidrome") return;
    if (id == _activeLibrary) {
      _log("已经在 ${id == "lms" ? "LMS" : "OpenSubsonic"} 曲库");
      return;
    }
    if (!mounted) return;

    // Make the switch visible immediately. Network probing, core startup and
    // catalogue enrichment run in the background so the settings page never
    // appears frozen while the source changes.
    setState(() {
      _activeLibrary = id;
      _source = id;
      _busy = false;
      _selectedServerKey = id == "lms" ? "lms" : _settings.activeServerId;
      _navResolvedHost = "";
      _navResolvedServerId = "";
      _navLastProbe = null;
      _navConnected = false;
      if (id == "lms") {
        _audioInfo = const AudioInfo();
        _lastAudioTrackId = "";
        _navStatusText = "正在切换到 LMS…";
      } else {
        _audioInfo = _currentSong?.audio;
        _navStatusText = "正在切换到 $_currentServerName…";
      }
    });
    _settingsRevision.value++;

    // Stop the previous source, but never let a stalled audio backend block
    // the library switch.
    if (id == "lms") {
      await (_audio?.stop() ?? Future<void>.value()).timeout(
        const Duration(seconds: 2),
        onTimeout: () => _log("停止 OpenSubsonic 播放超时，继续切换"),
      );
    } else {
      await _stopCore();
    }
    if (!mounted) return;

    _log(id == "lms"
        ? "切换到 LMS 曲库，后台开启引擎并加载曲库"
        : "切换到 OpenSubsonic 曲库（$_currentServerName），后台加载曲库");
    unawaited(() async {
      try {
        if (id == "lms") {
          await _connect();
          await _loadLmsAlbums();
        } else {
          await _loadAlbums();
        }
      } catch (e) {
        _log("切换曲库后台加载失败 ${e.toString().split('\n').first}");
      } finally {
        if (mounted) _settingsRevision.value++;
      }
    }());
    await _saveSettings();
  }

  Future<void> _loadLmsAlbums({bool force = false}) async {
    final target = _target;
    if (target == null) {
      _log("请先连接 LMS 再加载曲库");
      return;
    }
    final key =
        "lms:albums:${target.host}:${target.port}:${sonoraSkipCoverEnrichment ? 0 : 1}";
    final cached = metadataCache.read<List<dynamic>>(key);
    void applyCache() {
      if (cached == null || !mounted) return;
      setState(() {
        _lmsAlbums = cached
            .whereType<Map<String, dynamic>>()
            .map(AlbumInfo.fromJson)
            .toList();
      });
    }
    if (!force && cached != null && metadataCache.isFresh(key)) {
      applyCache();
      _log("LMS 专辑 ${_lmsAlbums.length} 张（缓存）");
      return;
    }
    applyCache();
    if (mounted) setState(() => _busy = true);
    try {
      var albums = await fetchLmsAlbums(target, onError: _log);
      albums = await enrichLmsAlbums(
        target,
        albums,
        includeCovers: !sonoraSkipCoverEnrichment,
        onError: _log,
      );
      if (!mounted) return;
      setState(() {
        _lmsAlbums = albums;
      });
      if (albums.isNotEmpty) {
        metadataCache.write(key, albums.map((a) => a.toJson()).toList());
      }
      _log("LMS 专辑 ${albums.length} 张");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _playLmsSong(SongInfo song) async {
    final target = _target;
    final playerId = _playerId;
    if (target == null || playerId == null) {
      _log("没有可用的 LMS 播放器，请先连接并等待核心注册");
      return;
    }
    final ok = await playLmsTrack(target, playerId, song.id, onError: _log);
    _lastAudioTrackId = "";
    _log(ok ? "LMS 播放：${song.title}" : "LMS 播放失败：${song.title}");
    unawaited(_refreshStatus());
  }

  /// Called once at startup for the persisted active library.
  Future<void> _autoRestoreLibrary() async {
    if (_activeLibrary == "lms") {
      await _connect();
      await _loadLmsAlbums();
    } else {
      await _loadAlbums();
    }
  }

  Future<void> _connect() async {
    setState(() => _busy = true);
    try {
      await _audio?.stop();
      if (!mounted) return;
      setState(() => _source = "lms");
      if (_lmsCreds.text.trim().isNotEmpty && _user.text.isEmpty) {
        _importLmsCreds();
      }
      final target = LmsTarget(
        host: _host.text.trim(),
        port: int.tryParse(_port.text.trim()) ?? 9000,
        slimPort: int.tryParse(_slim.text.trim()) ?? 3483,
        user: _user.text.trim().isEmpty ? null : _user.text.trim(),
        pass: _pass.text.isEmpty ? null : _pass.text,
      );
      _target = target;
      _log("连接 LMS ${target.baseUrl}");
      if (Platform.environment["SONORA_AUTO_CONNECT"] == "1") {
        try {
          final s = await Socket.connect(
            target.host,
            target.port,
            timeout: const Duration(seconds: 5),
          );
          _log("raw socket ok ${s.remoteAddress.address}");
          s.destroy();
        } catch (e) {
          _log("raw socket err $e");
        }
      }
      final info = await probeLms(target, onError: (m) => _log("LMS $m"));
      if (!mounted) return;
      setState(() => _lmsVersion = info.version.isEmpty ? "-" : info.version);
      if (!info.reachable) {
        _log("LMS 不可达：${info.error ?? '未知错误'}");
        return;
      }
      _log("LMS 已连接，版本 ${info.version}");
      // Core startup waits up to 15s for the player to register with LMS.
      // Keep it off the switch path so UI stays responsive.
      unawaited(() async {
        try {
          await _startCore(target);
        } catch (e) {
          _log("后台启动核心失败 ${e.toString().split('\n').first}");
        }
      }());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startCore(LmsTarget target) async {
    if (_runner != null) {
      _log("核心已在运行，跳过重复启动");
      return;
    }
    final playerName = _coreParams.playerName;
    final runner = CoreRunner(
      lmsHost: target.host,
      lmsPort: target.port,
      slimPort: target.slimPort,
      playerName: playerName,
      params: _coreParams,
      onLog: _log,
    );
    _runner = runner;
    setState(() => _coreStatus = "启动中...");
    try {
      final p = await runner.start();
      if (!mounted) return;
      setState(() => _coreStatus = "已启动 pid=${p.pid}");
      _log(
        "核心已自动拉起 pid=${p.pid}（设备 ${_coreParams.device.isEmpty ? '默认' : _coreParams.device}）",
      );
      await _saveSettings();

      final before = await lmsPlayerCount(
        target,
        onError: (m) => _log("播放器 $m"),
      );
      if (!mounted) return;
      setState(() => _playerCount = before);
      _log("播放器 count=$before（可能含离线残留）");

      final online = await waitForOnlinePlayers(
        target,
        timeout: const Duration(seconds: 15),
        onError: (m) => _log("播放器 $m"),
      );
      if (!mounted) return;
      setState(() => _playerCount = online.length);
      _log("在线播放器 ${online.length} 个");
      if (online.isEmpty) {
        _log("未检测到在线播放器注册");
        return;
      }

      final ours = online.where((p) => p.name == playerName).toList();
      final chosen = ours.isNotEmpty ? ours.first : online.first;
      _playerId = chosen.id;
      _log("播放器：${chosen.name} (${chosen.id})");
      // The saved preference is authoritative for this player. A repeat value
      // left on the server by a previous session or the web UI must not
      // silently turn every multi-track playlist into repeat-one. Push our
      // mode so the highlighted button and the server always agree.
      unawaited(_setPlayMode(_playMode));
      _timer?.cancel();
      _timer = Timer.periodic(
        const Duration(seconds: 2),
        (_) => unawaited(_refreshStatus()),
      );
      await _refreshStatus();
      unawaited(_refreshSyncState());
    } catch (e) {
      if (mounted) setState(() => _coreStatus = "失败");
      _log("核心启动失败 ${e.toString().split('\n').first}");
    }
  }

  Future<void> _stopCore() async {
    _timer?.cancel();
    _timer = null;
    final runner = _runner;
    if (runner == null) return;
    await runner.stop();
    _runner = null;
    _playerId = null;
    if (mounted) setState(() => _coreStatus = "已停止");
    _log("核心已停止");
  }

  PlaybackStatus _navStatus({
    required int position,
    int? duration,
    required bool playing,
  }) {
    final song = _currentSong;
    // The decoded stream duration is authoritative: server tags can be
    // shorter than the real audio and made the slider reach 100% too early.
    // The epoch guard rejects a stale decoded value right after a switch.
    final songDuration = song?.duration ?? 0;
    final total = NavidromeQueue.duration(
      decoded: duration,
      tag: songDuration,
      decodedBelongsToTrack: _navDurationEpoch == _navLoadEpoch,
    );
    return PlaybackStatus(
      mode: playing ? "play" : "pause",
      title: song?.title ?? "",
      artist: song?.artist ?? "",
      album: song?.album ?? "",
      duration: total,
      position: position,
      volume: _volume,
      artworkUrl: song?.coverUrl ?? "",
      coverId: song?.coverId ?? "",
      trackId: song?.id ?? "",
    );
  }

  void _subscribeAudio() {
    if (_audioSubscribed || _audio == null) return;
    _audioSubscribed = true;
    _positionSub = _audio!.positionStream.listen((p) {
      if (!mounted || _activeLibrary != "navidrome") return;
      // The engine ticks five times a second. Rebuilding the whole page at
      // that rate wastes frames; the UI only needs whole-second progress.
      if (p.inSeconds == _status.position) return;
      setState(() {
        _status = _navStatus(
          position: p.inSeconds,
          duration: _audio?.duration?.inSeconds,
          playing: _audio?.isPlaying ?? false,
        );
      });
      // Never finish on a reported position: only the engine's completion
      // event means the audio really ended.
    });
    _durationSub = _audio!.durationStream.listen((d) {
      if (!mounted || _activeLibrary != "navidrome" || d == null) return;
      if (d.inSeconds > 0) _navDurationEpoch = _navLoadEpoch;
      setState(() {
        _status = _navStatus(
          position: _audio?.position.inSeconds ?? 0,
          duration: d.inSeconds,
          playing: _audio?.isPlaying ?? false,
        );
      });
    });
    _stateSub = _audio!.stateStream.listen((s) {
      if (!mounted || _activeLibrary != "navidrome") return;
      setState(() {
        _status = _navStatus(
          position: _audio?.position.inSeconds ?? 0,
          duration: _audio?.duration?.inSeconds,
          playing: s.playing,
        );
      });
      if (s.processingState == ProcessingState.completed &&
          !_autoAdvancing &&
          _songs.isNotEmpty) {
        unawaited(_advanceAfterCompletion());
      }
    });
  }

  /// Move to the next track after the engine reports the current one finished.
  Future<void> _advanceAfterCompletion() async {
    if (_autoAdvancing || _songs.isEmpty || _activeLibrary != "navidrome") {
      return;
    }
    // Repeat-one is handled by SoLoud and never reports completion.
    if (_playMode == PlayMode.loopOne) return;
    final current = _songs.indexOf(_currentSong ?? _songs.first);
    final next = NavidromeQueue.nextIndex(
      current: current,
      length: _songs.length,
      mode: _playMode,
    );
    if (next < 0) {
      _log("顺序播放结束：队列已播完");
      // Update the UI alone would leave the engine playing behind a paused
      // slider. Stop the audio too.
      await _audio?.pause();
      if (mounted) {
        setState(() {
          _status = _status.copyWith(
            mode: "pause",
            position: _status.duration,
          );
        });
      }
      return;
    }
    _autoAdvancing = true;
    _log("当前曲目结束，自动播放下一首");
    await _playNavidromeSong(_songs[next]);
    _autoAdvancing = false;
  }

  Future<void> _playNavidromeSong(SongInfo song) async {
    await _ensureNavHost();
    final target = _navidromeTarget();
    if (target == null) return;
    await _stopCore();
    _audio ??= NavidromeAudio(
      onLog: _log,
      cache: _audioCache,
      onCacheReady: () {
        if (!mounted) return;
        // The current copy is usable: now it is safe to warm the next tracks.
        unawaited(_prefetchUpcoming());
        // Switching from the HTTP stream to the local file changes the decoded
        // duration. Adopt it here so the slider ends at the real audio end.
        final decoded = _audio?.duration?.inSeconds ?? 0;
        if (decoded > 0) _navDurationEpoch = _navLoadEpoch;
        setState(() {
          if (decoded > 0) {
            _status = _navStatus(
              position: _audio?.position.inSeconds ?? _status.position,
              duration: decoded,
              playing: _audio?.isPlaying ?? _status.isPlaying,
            );
          }
        });
      },
    );
    if (!mounted) return;
    setState(() {
      _source = "navidrome";
      _navLoadEpoch++;
      _currentCacheKey = "${_settings.activeServerId}:${song.id}";
      _currentSong = song;
      _audioInfo = song.audio;
      _status = _navStatus(position: 0, playing: true);
    });
    _subscribeAudio();
    // Apply the mode only after _source switches to navidrome, so the engine
    // path is used even for the first track after an LMS session.
    unawaited(_setPlayMode(_playMode));
    _log("OpenSubsonic 播放：${song.title}");
    // Start metadata lookups now, but never await them before playback: the
    // first note must not wait for lyrics / album-note HTTP round trips.
    final album = _albums.where((a) => a.name == song.album).toList();
    final metaFuture = Future.wait(<Future<dynamic>>[
      fetchNavidromeLyrics(target, song.id, onError: _log),
      if (album.isNotEmpty)
        fetchNavidromeAlbumNote(target, album.first.id, onError: _log)
      else
        Future<String>.value(""),
      if (album.isNotEmpty)
        fetchNavidromeArtistBio(target, album.first.artistId, onError: _log)
      else
        Future<String>.value(""),
    ]);
    try {
      await _audio!.playSong(
        host: target.host,
        auth: target.auth,
        song: song,
        cacheKey: _currentCacheKey,
      );
      // The engine can report a decoded duration before the stream listener
      // has the current load epoch. Adopt it explicitly for the slider.
      final decoded = _audio!.duration?.inSeconds ?? 0;
      if (decoded > 0) {
        _navDurationEpoch = _navLoadEpoch;
        if (mounted) {
          setState(() {
            _status = _navStatus(
              position: _audio!.position.inSeconds,
              duration: decoded,
              playing: _audio!.isPlaying,
            );
          });
        }
      }
      await _audio!.setVolume(_volume / 100.0);
    } catch (e) {
      _log("OpenSubsonic 播放失败 ${e.toString().split('\n').first}");
    }
    final meta = await metaFuture;
    if (!mounted) return;
    final localLyric = lyricCache.read(
      lyricCacheKey(song.title, song.artist, song.album),
    );
    final info = <String, String>{};
    final note = meta[1] as String? ?? "";
    final bio = meta[2] as String? ?? "";
    if (note.isNotEmpty) info["专辑介绍"] = note;
    if (bio.isNotEmpty) info["艺人介绍"] = bio;
    setState(() {
      _lyrics = localLyric != null
          ? parseLrc(localLyric["raw"] ?? "")
          : (meta[0] as List<LyricLine>? ?? const <LyricLine>[]);
      _lastLyricScrollIndex = -1;
      _lyricSource = localLyric != null
          ? "本地歌词 · ${localLyric["source"] ?? "已下载"}"
          : "OpenSubsonic 服务端";
      _lyricRawText = localLyric?["raw"] ?? "";
      _lyricCacheKey = lyricCacheKey(song.title, song.artist, song.album);
      _trackInfo = info;
    });
  }

  /// Warm the next few tracks after the current one has its local copy.
  ///
  /// Waiting for the current cache avoids competing for LAN bandwidth while
  /// the playing track is still downloading. Capacity is checked first so
  /// prefetch never pushes the cache past its configured limit.
  Future<void> _prefetchUpcoming() async {
    if (!_settings.prefetchEnabled || _source != "navidrome" || _prefetching) {
      return;
    }
    final target = _navidromeTarget();
    if (target == null) return;
    final count = _settings.prefetchCount.clamp(0, 5);
    if (count == 0) return;
    final index = _songs.indexWhere((s) => s.id == _currentSong?.id);
    if (index < 0) return;
    final upcoming = _songs.skip(index + 1).take(count).toList();
    if (upcoming.isEmpty) return;

    final stats = await _audioCache.stats();
    final maxBytes = _settings.cacheMaxMb * 1024 * 1024;
    if (!cacheHasRoom(
      totalBytes: stats.totalBytes,
      maxBytes: maxBytes,
      neededBytes: estimatedTrackBytes * upcoming.length,
    )) {
      _log("缓存余量不足，跳过预缓存 ${upcoming.length} 首");
      return;
    }

    _prefetching = true;
    try {
      await _audio?.ensureLocalReady();
      for (final song in upcoming) {
        if (!mounted || _source != "navidrome") break;
        final key = "${_settings.activeServerId}:${song.id}";
        if (_audioCache.existingPath(key) != null) continue;
        final url = NavidromeAudio.streamUrl(
          host: target.host,
          auth: target.auth,
          songId: song.id,
        );
        final path = await _audioCache.prefetch(
          url: url,
          key: key,
          keepPath: _audio?.localPath,
        );
        if (path != null) _log("已预缓存下一首：${song.title}");
      }
    } finally {
      _prefetching = false;
    }
  }

  void _setFocusMode(bool enabled) {
    if (_focusMode.value == enabled) return;
    _focusMode.value = enabled;
    _scheduleFullscreenRefresh();
    unawaited(SonoraKeyboardBridge.setEscapeSuppressed(enabled));
  }

  void _handleEscape() {
    if (!mounted) return;
    if (_focusMode.value) {
      _setFocusMode(false);
      return;
    }
    final navigator = Navigator.of(context);
    if (navigator.canPop()) navigator.pop();
  }

  void _handleVolumeDelta(int delta) {
    if (!mounted) return;
    final next = (_volume + delta).clamp(0, 100);
    if (next == _volume) return;
    if (next > 0) _volumeBeforeMute = next;
    setState(() => _volume = next);
    unawaited(_setVolume(next));
  }

  void _handleMute() {
    if (!mounted) return;
    if (_volume > 0) {
      _volumeBeforeMute = _volume;
      setState(() => _volume = 0);
      unawaited(_setVolume(0));
      return;
    }
    final restored = _volumeBeforeMute > 0 ? _volumeBeforeMute : 100;
    setState(() => _volume = restored);
    unawaited(_setVolume(restored));
  }

  Future<void> _togglePlay() async {
    if (_activeLibrary == "navidrome") {
      final a = _audio;
      if (a == null) return;
      if (a.isPlaying) {
        await a.pause();
      } else {
        await a.resume();
      }
      if (!mounted) return;
      setState(() {
        _status = _navStatus(
          position: a.position.inSeconds,
          duration: a.duration?.inSeconds,
          playing: a.isPlaying,
        );
      });
      return;
    }
    await _command(
      _status.isPlaying ? ["pause"] : ["play"],
      _status.isPlaying ? "暂停" : "播放",
    );
  }

  Future<void> _seek(int seconds) async {
    if (_activeLibrary == "navidrome") {
      final a = _audio;
      if (a == null) return;
      // SoLoud seeks accurately on both the local FLAC and the pull-buffer
      // stream; no cache wait and no HTTP-stream fallback needed.
      await a.seek(Duration(seconds: seconds));
      _navDurationEpoch = _navLoadEpoch;
      _log(
        "Navidrome seek 目标 ${seconds}s，引擎实际 "
        "${a.position.inSeconds}s / ${a.duration?.inSeconds ?? -1}s，"
        "${a.usingLocalFile ? "本地文件" : "网络流"}",
      );
      if (mounted) {
        setState(() {
          _status = _navStatus(
            position: a.position.inSeconds,
            duration: a.duration?.inSeconds,
            playing: a.isPlaying,
          );
        });
      }
      return;
    }
    if (mounted) {
      setState(() => _status = _status.copyWith(position: seconds));
    }
    await _command(lmsSeekCommand(seconds), "跳转");
  }

  Future<void> _setVolume(int value) async {
    if (_activeLibrary == "navidrome") {
      await _audio?.setVolume(value / 100.0);
      return;
    }
    await _command([
      "mixer",
      "volume",
      sliderToLms(value).toString(),
    ], "音量 $value");
  }

  Future<void> _skip(int delta) async {
    if (_activeLibrary == "navidrome") {
      await _skipNavidrome(delta);
      return;
    }
    // Rebuild the LMS queue with an explicit play_index. A plain `playlist
    // jump` stops working as soon as any single-track play has collapsed the
    // server queue to one item; reloading makes manual skip deterministic.
    if (_songs.length > 1) {
      final current = _songs.indexOf(_currentSong ?? _songs.first);
      final next = NavidromeQueue.nextIndex(
        current: current,
        length: _songs.length,
        mode: _playMode,
      );
      final ids = _songs
          .map((s) => s.id)
          .where((id) => id.isNotEmpty)
          .toList(growable: false);
      if (next >= 0 && ids.isNotEmpty) {
        if (mounted) setState(() => _currentSong = _songs[next]);
        await _command(
          lmsLoadTracksCommand(ids, playIndex: next),
          delta > 0 ? "下一首" : "上一首",
        );
        return;
      }
    }
    await _command([
      "playlist",
      "jump",
      delta > 0 ? "+1" : "-1",
    ], delta > 0 ? "下一首" : "上一首");
  }

  Future<void> _skipNavidrome(int delta) async {
    if (_songs.isEmpty) return;
    final i = _songs.indexOf(_currentSong ?? _songs.first);
    final next = (i + delta) % _songs.length;
    await _playNavidromeSong(_songs[next]);
  }

  /// Headless end-to-end check for the reported "LMS play does nothing" bug:
  /// startup auto-restore must connect, register a player, load albums and
  /// issue a play command on the first track of the first album.
  Future<void> _verifyLmsAutoPlay() async {
    sonoraHeadless = true;
    // Headless verification always exercises the LMS track, regardless of the
    // library persisted on this machine. It never writes settings.
    _activeLibrary = "lms";
    _source = "lms";
    // Cover enrichment issues ~60 songinfo requests; skip it in this check so
    // the play path can be verified quickly.
    sonoraSkipCoverEnrichment = true;
    await _autoRestoreLibrary();
    if (_target == null || _playerId == null) {
      _log("LMS 验证失败：未连接或无播放器");
      return;
    }
    if (_lmsAlbums.isEmpty) {
      _log("LMS 验证失败：专辑为空");
      return;
    }
    final songs = await _albumTracks(_lmsAlbums.first);
    if (songs.isEmpty) {
      _log("LMS 验证失败：首张专辑无曲目");
      return;
    }
    await _playLmsSong(songs.first);
    await Future.delayed(const Duration(seconds: 3));
    await _refreshStatus();
    final coverId = await lmsTrackCoverId(
      _target!,
      _status.trackId,
      onError: (m) => _log("封面 $m"),
    );
    _log("LMS 验证封面 coverId=$coverId");
    await _refreshTrackInfo(_status.trackId);
    _log(
      "LMS 验证歌词 行数=${_lyrics.length} 来源=${_lyricSource.isEmpty ? "无" : _lyricSource}",
    );
    final seekTo = _status.duration > 30 ? 30 : 0;
    if (seekTo > 0) {
      await _seek(seekTo);
      await Future.delayed(const Duration(seconds: 2));
      await _refreshStatus();
      _log("LMS 验证跳转 position=${_status.position} / ${_status.duration}");
    }
    _log(
      "LMS 验证完成：播放器 $_playerId，播放 ${songs.first.title}，"
      "当前状态 ${_status.mode} / ${_status.title}，封面 ${_status.coverId}",
    );
  }

  Future<void> _autoPlayNavidrome() async {
    await _loadAlbums();
    if (_albums.isEmpty) {
      _log("自动播放失败：没有专辑");
      return;
    }
    final target = _navidromeTarget();
    if (target == null) return;
    final songs = await fetchNavidromeAlbum(
      target,
      _albums.first.id,
      onError: (m) => _log("专辑详情 $m"),
    );
    if (songs.isEmpty) {
      _log("自动播放失败：没有歌曲");
      return;
    }
    await _playNavidromeSong(songs.first);
    await Future.delayed(const Duration(seconds: 3));
    final d = _audio?.duration;
    if (d != null && d.inSeconds > 2) {
      final targetSec = d.inSeconds ~/ 2;
      await _audio!.seek(Duration(seconds: targetSec));
      _log("自动播放 seek 到 ${targetSec}s / ${d.inSeconds}s");
      await Future.delayed(const Duration(seconds: 1));
      _log("自动播放 seek 后位置 ${_audio?.position.inSeconds}s");
    } else {
      _log("自动播放无有效 duration，跳过 seek");
    }
  }

  Future<void> _refreshLmsAudioInfo(String trackId) async {
    final target = _target;
    if (target == null || trackId.isEmpty) return;
    final info = await fetchLmsTrackAudioInfo(
      target,
      trackId,
      onError: (m) => _log("音质信息 $m"),
    );
    if (!mounted) return;
    setState(() => _audioInfo = info);
  }

  Future<void> _refreshLmsCover(String trackId) async {
    final target = _target;
    if (target == null || trackId.isEmpty) return;
    final cid = await lmsTrackCoverId(
      target,
      trackId,
      onError: (m) => _log("封面 $m"),
    );
    if (!mounted || cid.isEmpty || _status.trackId != trackId) return;
    setState(() => _status = _status.copyWith(coverId: cid));
  }

  /// Refresh online players and sync-group membership for the current player.
  Future<void> _refreshSyncState() async {
    final target = _target;
    final myId = _playerId;
    if (target == null || myId == null || myId.isEmpty) {
      if (mounted) {
        setState(() {
          _onlinePlayers = <PlayerInfo>[];
          _syncGroups = <SyncGroup>[];
          _mySyncPeers = <String>{};
        });
      }
      return;
    }
    final players = await fetchLmsPlayers(target, onError: (m) => _log("同步播放器 $m"));
    final groups = await fetchLmsSyncGroups(target, onError: (m) => _log("同步组 $m"));
    if (!mounted) return;
    setState(() {
      _onlinePlayers = players;
      _syncGroups = groups;
      _mySyncPeers = syncPeers(groups, myId).toSet();
    });
    _syncRevision.value++;
  }

  /// Add or remove one player from my sync group.
  Future<void> _toggleSyncPeer(PlayerInfo peer) async {
    final target = _target;
    final myId = _playerId;
    if (target == null || myId == null || myId.isEmpty || _syncBusy) return;
    if (peer.id == myId) return;
    setState(() => _syncBusy = true);
    try {
      final already = _mySyncPeers.contains(peer.id);
      final ok = already
          ? await lmsSyncRemove(target, peer.id, onError: (m) => _log("取消同步 $m"))
          : await lmsSyncAdd(target, myId, peer.id, onError: (m) => _log("加入同步 $m"));
      _log("${already ? "取消同步" : "加入同步"} ${peer.name}：${ok ? "成功" : "失败"}");
      await _refreshSyncState();
    } finally {
      if (mounted) setState(() => _syncBusy = false);
    }
  }

  /// Remove every peer from my sync group (one click, stop multi-room).
  Future<void> _unsyncAllPeers() async {
    final target = _target;
    if (target == null || _syncBusy || _mySyncPeers.isEmpty) return;
    setState(() => _syncBusy = true);
    try {
      for (final id in _mySyncPeers.toList()) {
        await lmsSyncRemove(target, id, onError: (m) => _log("取消同步 $m"));
      }
      _log("已解散同步组（${_mySyncPeers.length} 个播放器）");
      await _refreshSyncState();
    } finally {
      if (mounted) setState(() => _syncBusy = false);
    }
  }

  /// Generate (but do not yet export) a bit-perfect audit from live state.
  void _runAudioDiagnostic() {
    final diag = buildAudioDiagnostic(
      params: _coreParams,
      audio: _audioInfo ?? const AudioInfo(),
      coreLogs: _logs.value.where(
        (l) => l.contains("[core:out]") || l.contains("[core:err]"),
      ).toList(),
      playerName: _coreParams.playerName,
      isLms: _source != "navidrome",
    );
    setState(() => _audioDiagnostic = diag);
    // The diagnostic screen is a separate route listening on this notifier;
    // a plain setState here would not rebuild it.
    _settingsRevision.value++;
    _log("音频诊断完成：可信度 ${diag.score}/100");
  }

  /// Write the diagnostic report to a file the user can hand to a DAW/FFT tool.
  Future<void> _exportAudioDiagnostic() async {
    final diag = _audioDiagnostic;
    if (diag == null) return;
    try {
      final base = Platform.environment["HOME"] ?? ".";
      final dir = Directory("$base/Library/Application Support/Sonora/Diagnostics");
      if (!dir.existsSync()) await dir.create(recursive: true);
      final stamp = DateTime.now().toIso8601String().replaceAll(RegExp(r"[:.]"), "-");
      final file = File("${dir.path}/sonora-audio-$stamp.txt");
      await file.writeAsString(diag.reportText);
      _log("诊断报告已导出：${file.path}");
    } catch (e) {
      _log("诊断报告导出失败 ${e.toString().split("\n").first}");
    }
  }

  Future<void> _refreshStatus() async {
    // LMS state lives on the squeezelite player; Navidrome status is pushed by
    // the audio engine, so polling an LMS target there is pure waste.
    if (_activeLibrary != "lms") return;
    final target = _target;
    final id = _playerId;
    if (target == null || id == null || id.isEmpty) return;
    final s = await fetchLmsStatus(target, id, onError: (m) => _log("状态 $m"));
    if (!mounted) return;
    // LMS status does not carry artwork_track_id. Keep the cover id already
    // resolved from songinfo while the same track is playing, otherwise the
    // 2-second poll would clear it and the art would flash back to the icon.
    final coverId = s.coverId.isNotEmpty
        ? s.coverId
        : (s.trackId == _status.trackId ? _status.coverId : "");
    final next = s.copyWith(coverId: coverId);
    if (next.mode == _status.mode &&
        next.title == _status.title &&
        next.artist == _status.artist &&
        next.album == _status.album &&
        next.duration == _status.duration &&
        next.position == _status.position &&
        next.trackId == _status.trackId &&
        next.coverId == _status.coverId &&
        _volume == s.volume) {
      return;
    }
    setState(() {
      _status = next;
      _volume = s.volume;
    });
    if (s.trackId.isNotEmpty && s.trackId != _lastAudioTrackId) {
      _lastAudioTrackId = s.trackId;
      unawaited(_refreshLmsAudioInfo(s.trackId));
      unawaited(_refreshLmsCover(s.trackId));
      unawaited(_refreshTrackInfo(s.trackId));
    }
  }

  Future<void> _command(List<String> cmd, String label) async {
    final target = _target;
    final id = _playerId;
    if (target == null || id == null || id.isEmpty) {
      _log("请先连接并启动核心");
      return;
    }
    _log("控制：$label");
    await sendLmsCommand(target, id, cmd, onError: (m) => _log("控制 $m"));
    unawaited(_refreshStatus());
  }

  SubsonicAuth? _navAuth(OpenSubsonicServer server) {
    var credsPath = server.credsPath.trim();
    if (credsPath.isEmpty) credsPath = _navCreds.text.trim();
    if (credsPath.isEmpty) {
      credsPath = defaultNavCredsPath;
      _navCreds.text = credsPath;
    }
    var user = server.user.trim();
    var pass = server.password;
    if (user.isEmpty && pass.isEmpty) {
      user = _navUser.text.trim();
      pass = _navPass.text;
    }
    if (user.isEmpty || pass.isEmpty) {
      final c = readCreds(credsPath);
      user = c["user"] ?? c["lms_user"] ?? "";
      pass = c["password"] ?? c["pass"] ?? "";
    }
    if (user.isEmpty || pass.isEmpty) {
      _navStatusText = "未连接 · 凭证不完整";
      _navConnected = false;
      _log("OpenSubsonic 服务器 $_currentServerName 凭证不完整：$credsPath");
      return null;
    }
    return SubsonicAuth(
      user: user,
      password: pass,
      salt: DateTime.now().microsecondsSinceEpoch.toString(),
      client: "Sonora",
    );
  }

  String _navEffectiveHost(OpenSubsonicServer? server) {
    if (server == null) return _navHost.text.trim();
    if (_navResolvedServerId == server.id && _navResolvedHost.isNotEmpty) {
      return _navResolvedHost;
    }
    final lan = server.host.trim();
    return lan.isNotEmpty ? lan : server.externalHost.trim();
  }

  NavidromeTarget? _navTargetForHost(OpenSubsonicServer server, String host) {
    final auth = _navAuth(server);
    if (auth == null) return null;
    return NavidromeTarget(host: host, auth: auth);
  }

  NavidromeTarget? _navidromeTarget() {
    final server = _activeServer;
    if (server == null) return null;
    return _navTargetForHost(server, _navEffectiveHost(server));
  }

  /// Prefer the LAN address; fall back to the WAN domain when ping fails.
  /// The chosen host is cached per server so polling does not re-probe.
  Future<void> _ensureNavHost() async {
    final server = _activeServer;
    if (server == null) return;
    if (_navResolvedServerId == server.id && _navResolvedHost.isNotEmpty) return;
    final wan = server.externalHost.trim();
    final hosts = <String>[
      if (server.host.trim().isNotEmpty) server.host.trim(),
      if (wan.isNotEmpty && wan != server.host.trim()) wan,
    ];
    if (hosts.isEmpty) return;
    for (final host in hosts) {
      final target = _navTargetForHost(server, host);
      if (target == null) return;
      final info = await probeNavidrome(
        target,
        timeout: const Duration(seconds: 3),
        onError: (_) {},
      );
      _navLastProbe = info;
      if (info.reachable) {
        _navResolvedHost = host;
        _navResolvedServerId = server.id;
        _log("$_currentServerName 使用地址 $host");
        return;
      }
    }
    _navResolvedHost = hosts.first;
    _navResolvedServerId = server.id;
    _log("$_currentServerName 内外网均不可达，暂用 ${hosts.first}");
  }

  Future<void> _loadAlbums({bool force = false}) async {
    if (_activeLibrary == "navidrome") await _ensureNavHost();
    final target = _navidromeTarget();
    if (target == null) return;
    final sid = _settings.activeServerId;
    final albumKey = "nav:$sid:albums";
    final artistKey = "nav:$sid:artists";
    final genreKey = "nav:$sid:genres";
    final cachedAlbums = metadataCache.read<List<dynamic>>(albumKey);
    final cachedArtists = metadataCache.read<List<dynamic>>(artistKey);
    final cachedGenres = metadataCache.read<List<dynamic>>(genreKey);

    void applyCache() {
      if (cachedAlbums == null || !mounted) return;
      setState(() {
        _albums = cachedAlbums
            .whereType<Map<String, dynamic>>()
            .map(AlbumInfo.fromJson)
            .toList();
        if (cachedArtists != null) {
          _artistIndex = cachedArtists
              .whereType<Map<String, dynamic>>()
              .map(ArtistInfo.fromJson)
              .toList();
        }
        if (cachedGenres != null) {
          _genreIndex = cachedGenres
              .whereType<Map<String, dynamic>>()
              .map(GenreInfo.fromJson)
              .toList();
        }
        _libraryGrouping = LibraryGrouping.all;
        _groupArtist = null;
        _groupGenre = null;
        _groupYear = null;
        _letterFilter = "";
        _songs = const <SongInfo>[];
        _navConnected = true;
        _navStatusText = "已缓存 · ${_albums.length} 张专辑";
      });
    }

    if (!force && cachedAlbums != null && metadataCache.isFresh(albumKey)) {
      applyCache();
      return;
    }
    applyCache();
    if (mounted) setState(() => _busy = true);
    try {
      final info = _navLastProbe ??
          await probeNavidrome(
            target,
            timeout: const Duration(seconds: 8),
            onError: (m) => _log("OpenSubsonic $m"),
          );
      _navLastProbe = info;
      _log(
        "OpenSubsonic 服务器 $_currentServerName "
        "${info.version.isEmpty ? "未知版本" : info.version} "
        "${info.reachable ? "ok" : "失败"}",
      );
      final results = await Future.wait(<Future<dynamic>>[
        fetchNavidromeAlbums(target, onError: (m) => _log("曲库 $m")),
        fetchNavidromeArtists(target, onError: (m) => _log("艺术家索引 $m")),
        fetchNavidromeGenres(target, onError: (m) => _log("流派索引 $m")),
      ]);
      final albums = results[0] as List<AlbumInfo>;
      final artists = results[1] as List<ArtistInfo>;
      final genres = results[2] as List<GenreInfo>;
      if (!mounted) return;
      setState(() {
        _albums = albums;
        _artistIndex = artists;
        _genreIndex = genres;
        _libraryGrouping = LibraryGrouping.all;
        _groupArtist = null;
        _groupGenre = null;
        _groupYear = null;
        _letterFilter = "";
        _songs = const <SongInfo>[];
        _navConnected = info.reachable;
        _navStatusText = info.reachable
            ? "已连接 · ${info.version.isEmpty ? "未知版本" : info.version} · ${albums.length} 张专辑"
            : "未连接 · ${info.statusText}";
      });
      if (info.reachable && albums.isNotEmpty) {
        metadataCache.write(
          albumKey,
          albums.map((a) => a.toJson()).toList(),
        );
        metadataCache.write(
          artistKey,
          artists.map((a) => a.toJson()).toList(),
        );
        metadataCache.write(
          genreKey,
          genres.map((g) => g.toJson()).toList(),
        );
      }
      _log("$_currentServerName 专辑 ${albums.length} 张");
      unawaited(_loadArtistImages());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _searchNavidrome() async {
    final target = _navidromeTarget();
    if (target == null) return;
    final query = _navSearch.text.trim();
    if (query.isEmpty) {
      await _loadAlbums();
      return;
    }
    if (mounted) setState(() => _busy = true);
    final r = await searchNavidrome(target, query, onError: _log);
    if (!mounted) return;
    setState(() {
      _albums = r.albums;
      _songs = r.songs;
      _albumNote = "";
      _artistBio = "";
      _lyrics = const <LyricLine>[];
      _lastLyricScrollIndex = -1;
      _busy = false;
    });
    _log(
      "$_currentServerName 搜索 $query：专辑 ${r.albums.length} / 歌曲 ${r.songs.length}",
    );
  }

  int _currentLyricIndex() {
    if (_lyrics.isEmpty) return -1;
    final ms = _status.position * 1000 - _lyricOffsetMs;
    var found = -1;
    for (var i = 0; i < _lyrics.length; i++) {
      if (_lyrics[i].timeMs <= ms) {
        found = i;
      } else {
        break;
      }
    }
    return found;
  }

  Widget _infoCard(String title, String body) {
    return SonoraGlassPanel(
      padding: const EdgeInsets.all(12),
      radius: 12,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title,
            style: const TextStyle(
              fontSize: 12,
              letterSpacing: 2,
              fontWeight: FontWeight.w700,
              color: SonoraColors.primary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            body,
            style: const TextStyle(
              fontSize: 12,
              height: 1.6,
              color: SonoraColors.text2,
            ),
          ),
        ],
      ),
    );
  }

  Widget _field(
    String label,
    TextEditingController controller, {
    bool obscure = false,
    void Function(String)? onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: TextField(
        controller: controller,
        obscureText: obscure,
        onChanged: onChanged,
        style: const TextStyle(fontSize: 13, color: SonoraColors.text),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(fontSize: 12, color: SonoraColors.text2),
          floatingLabelStyle:
              const TextStyle(fontSize: 11, color: SonoraColors.primary),
          border: const OutlineInputBorder(),
          focusedBorder: const OutlineInputBorder(
            borderSide: BorderSide(color: SonoraColors.primary),
          ),
          isDense: true,
        ),
      ),
    );
  }

  Widget _qualityCard() {
    final isLms = _source != "navidrome";
    final modeText = isLms
        ? (_coreParams.allowResample
              ? "允许 macOS 重采样（-a ${_coreParams.latencyMs}:1）"
              : "完美码率直通（-a ${_coreParams.latencyMs}:0）")
        : "客户端流解码（不经 squeezelite）";
    final audio = _audioInfo;
    final device = isLms
        ? (_coreParams.deviceName.isNotEmpty
              ? _coreParams.deviceName
              : _coreParams.device)
        : "SoLoud · $_currentServerName";
    Widget row(String label, String value) => Row(
          children: <Widget>[
            SizedBox(
              width: 54,
              child: Text(
                "$label：",
                style: const TextStyle(fontSize: 11, color: SonoraColors.text3),
              ),
            ),
            Expanded(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, color: SonoraColors.text2),
              ),
            ),
          ],
        );
    return SonoraGlassPanel(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      radius: 10,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Row(
            children: <Widget>[
              Icon(Icons.high_quality_outlined,
                  size: 12, color: SonoraColors.primary),
              SizedBox(width: 5),
              Text(
                "当前播放效果",
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: SonoraColors.text2,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          row("输出模式", modeText),
          row("音质", audio == null ? "-" : audio.summary),
          row("无损", audio == null ? "-" : (audio.lossless ? "是" : "否 / 未知")),
          row("输出", device.isEmpty ? "-" : device),
        ],
      ),
    );
  }

  /// Pick a track that is already in the visible queue.
  ///
  /// On LMS the queue lives on the server. Calling the ordinary single-track
  /// play here would replace that queue with one item, so next/previous would
  /// silently stop working. Reload the full queue with `play_index` instead.
  Future<void> _playQueueSong(SongInfo song) async {
    final index = _songs.indexWhere((s) => s.id == song.id);
    if (index < 0) {
      await _playSong(song);
      return;
    }
    await _playSongList(_songs, startIndex: index);
  }

  Future<void> _playSong(SongInfo song) async {
    if (_activeLibrary == "navidrome") {
      await _playNavidromeSong(song);
    } else {
      await _playLmsSong(song);
    }
  }

  Future<void> _queueSong(SongInfo song) async {
    if (_activeLibrary == "navidrome") {
      if (!mounted) return;
      setState(() => _songs = <SongInfo>[..._songs, song]);
      _log("已加入播放队列：${song.title}");
      return;
    }
    await _command(lmsQueueCommand(song.id), "加入队列");
  }

  Widget _playlistsScreen() {
    final isLms = _activeLibrary == "lms";
    return PlaylistScaffold(
      sourceLabel: isLms ? _settings.lmsName : _currentServerName,
      loadPlaylists: () async {
        if (isLms) {
          final target = _target;
          return target == null
              ? const <PlaylistInfo>[]
              : fetchLmsPlaylists(target, onError: _log);
        }
        final target = _navidromeTarget();
        return target == null
            ? const <PlaylistInfo>[]
            : fetchNavidromePlaylists(target, onError: _log);
      },
      loadTracks: (pl) async {
        if (isLms) {
          final target = _target;
          return target == null
              ? const <PlaylistEntry>[]
              : fetchLmsPlaylistTracks(target, pl.id, onError: _log);
        }
        final target = _navidromeTarget();
        return target == null
            ? const <PlaylistEntry>[]
            : fetchNavidromePlaylistTracks(target, pl.id, onError: _log);
      },
      createPlaylist: (name) async {
        if (isLms) {
          final target = _target;
          return target == null
              ? ""
              : createLmsPlaylist(target, name, onError: _log);
        }
        final target = _navidromeTarget();
        return target == null
            ? ""
            : createNavidromePlaylist(target, name, onError: _log);
      },
      renamePlaylist: (pl, name) async {
        if (isLms) {
          final target = _target;
          if (target == null) return false;
          return renameLmsPlaylist(target, pl.id, name, onError: _log);
        }
        final target = _navidromeTarget();
        if (target == null) return false;
        return renameNavidromePlaylist(target, pl.id, name, onError: _log);
      },
      deletePlaylist: (pl) async {
        if (isLms) {
          final target = _target;
          if (target == null) return false;
          return deleteLmsPlaylist(target, pl.id, onError: _log);
        }
        final target = _navidromeTarget();
        if (target == null) return false;
        return deleteNavidromePlaylist(target, pl.id, onError: _log);
      },
      removeTrack: (pl, entry) async {
        if (isLms) {
          final target = _target;
          if (target == null) return false;
          return removeLmsPlaylistTrack(
            target,
            pl.id,
            entry.index,
            onError: _log,
          );
        }
        final target = _navidromeTarget();
        if (target == null) return false;
        return removeNavidromePlaylistTrack(
          target,
          pl.id,
          entry.index,
          onError: _log,
        );
      },
      playAll: (songs) => _playPlaylistSongs(songs),
      playFrom: (songs, index) async {
        final playable = songs.where((s) => s.id.isNotEmpty).toList();
        if (playable.isEmpty) return;
        await _playSongList(
          playable,
          startIndex: index < 0
              ? 0
              : (index >= playable.length ? playable.length - 1 : index),
        );
      },
      onLog: _log,
    );
  }

  Future<void> _playPlaylistSongs(List<SongInfo> songs) async {
    final playable = songs.where((s) => s.id.isNotEmpty).toList();
    if (playable.isEmpty) return;
    await _playSongList(playable);
    _log("已播放歌单 ${playable.length} 首");
  }

  /// Queue-panel dropdown: pick one of the saved playlists on the active
  /// server and replace the current queue with its tracks.
  Future<void> _playQueuePlaylistMenu(TapDownDetails details) async {
    final isLms = _activeLibrary == "lms";
    final lmsTarget = _target;
    final navTarget = _navidromeTarget();
    final playlists = isLms
        ? (lmsTarget == null
            ? const <PlaylistInfo>[]
            : await fetchLmsPlaylists(lmsTarget, onError: _log))
        : (navTarget == null
            ? const <PlaylistInfo>[]
            : await fetchNavidromePlaylists(navTarget, onError: _log));
    if (!mounted) return;
    if (playlists.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("当前服务器没有自建歌单"),
          duration: Duration(milliseconds: 1600),
        ),
      );
      return;
    }
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromSize(
        Rect.fromLTWH(details.globalPosition.dx, details.globalPosition.dy, 0, 0),
        MediaQuery.of(context).size,
      ),
      color: SonoraColors.surface,
      items: <PopupMenuEntry<String>>[
        ...playlists.map(
          (pl) => PopupMenuItem<String>(
            value: pl.id,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: Row(
                children: <Widget>[
                  const Icon(
                    Icons.playlist_play,
                    size: 16,
                    color: SonoraColors.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      pl.name,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: SonoraColors.text),
                    ),
                  ),
                  if (pl.songCount > 0)
                    Text(
                      "${pl.songCount}",
                      style: const TextStyle(
                        fontSize: 11,
                        color: SonoraColors.text3,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
    if (choice == null || !mounted) return;
    PlaylistInfo? picked;
    for (final pl in playlists) {
      if (pl.id == choice) picked = pl;
    }
    if (picked == null) return;
    final entries = isLms
        ? (lmsTarget == null
            ? const <PlaylistEntry>[]
            : await fetchLmsPlaylistTracks(lmsTarget, picked.id, onError: _log))
        : (navTarget == null
            ? const <PlaylistEntry>[]
            : await fetchNavidromePlaylistTracks(
                navTarget,
                picked.id,
                onError: _log,
              ));
    if (!mounted) return;
    final songs = entries.map((e) => e.song).toList(growable: false);
    if (songs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text("歌单「${picked.name}」没有可播放的曲目"),
          duration: const Duration(milliseconds: 1600),
        ),
      );
      return;
    }
    setState(() {
      _queuePanelTab = "queue";
      _queuePanelOpen = true;
      _showFavoritesOnly = false;
    });
    // Selecting/switching a playlist only fills the queue. Playback starts
    // when the user actually taps a track.
    if (mounted) {
      setState(() => _songs = List<SongInfo>.from(songs));
    }
    _log("已将自建歌单载入队列：${picked.name}（${songs.length} 首），点曲目开始播放");
  }

  Future<void> _showPlaylistPicker(
    SongInfo song,
    TapDownDetails details,
  ) async {
    final isLms = _activeLibrary == "lms";
    final lmsTarget = _target;
    final navTarget = _navidromeTarget();
    final playlists = isLms
        ? (lmsTarget == null
            ? const <PlaylistInfo>[]
            : await fetchLmsPlaylists(lmsTarget, onError: _log))
        : (navTarget == null
            ? const <PlaylistInfo>[]
            : await fetchNavidromePlaylists(navTarget, onError: _log));
    if (!mounted) return;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromSize(
        Rect.fromLTWH(details.globalPosition.dx, details.globalPosition.dy, 0, 0),
        MediaQuery.of(context).size,
      ),
      items: <PopupMenuEntry<String>>[
        ...playlists.map(
          (p) => PopupMenuItem<String>(value: p.id, child: Text(p.name)),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem<String>(value: "__new__", child: Text("新建歌单…")),
      ],
    );
    if (choice == null) return;
    String playlistId = choice;
    if (choice == "__new__") {
      if (!mounted) return;
      final controller = TextEditingController();
      final name = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: SonoraColors.surface,
          title: const Text(
            "新建歌单",
            style: TextStyle(color: SonoraColors.text),
          ),
          content: TextField(
            controller: controller,
            autofocus: true,
            style: const TextStyle(color: SonoraColors.text),
            decoration: const InputDecoration(
              labelText: "歌单名称",
              labelStyle: TextStyle(color: SonoraColors.text3),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("取消"),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, controller.text.trim()),
              child: const Text("创建"),
            ),
          ],
        ),
      );
      if (name == null || name.isEmpty) return;
      playlistId = isLms
          ? await createLmsPlaylist(lmsTarget!, name, onError: _log)
          : await createNavidromePlaylist(navTarget!, name, onError: _log);
      if (playlistId.isEmpty) {
        _log("新建歌单失败");
        return;
      }
    }
    final ok = isLms
        ? await addLmsPlaylistTrack(lmsTarget!, playlistId, song, onError: _log)
        : await addNavidromeSongToPlaylist(
            navTarget!,
            playlistId,
            song.id,
            onError: _log,
          );
    _log(ok ? "已加入歌单：${song.title}" : "加入歌单失败");
  }

  Future<void> _showSongMenu(
    BuildContext context,
    SongInfo song,
    TapDownDetails details,
  ) async {
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromSize(
        Rect.fromLTWH(details.globalPosition.dx, details.globalPosition.dy, 0, 0),
        MediaQuery.of(context).size,
      ),
      items: <PopupMenuEntry<String>>[
        PopupMenuItem<String>(value: "play", child: Text("立即播放")),
        PopupMenuItem<String>(value: "queue", child: Text("添加到播放队列")),
        PopupMenuItem<String>(value: "playlist", child: Text("添加到歌单…")),
        PopupMenuItem<String>(value: "info", child: Text("查看曲目资料")),
        PopupMenuItem<String>(
          value: "fav",
          child: Text(_isFavorite(song) ? "取消收藏" : "收藏到我的收藏"),
        ),
      ],
    );
    if (choice == null) return;
    switch (choice) {
      case "play":
        await _playSong(song);
      case "queue":
        await _queueSong(song);
      case "playlist":
        await _showPlaylistPicker(song, details);
      case "info":
        await _showSongInfo(song);
      case "fav":
        await _toggleFavorite(song);
    }
  }

  Future<void> _showSongInfo(SongInfo song) async {
    final info = <String, String>{};
    if (_source == "navidrome") {
      final album = _albums.where((a) => a.name == song.album).toList();
      if (album.isNotEmpty) {
        final target = _navidromeTarget();
        if (target != null) {
          final note = await fetchNavidromeAlbumNote(
            target,
            album.first.id,
            onError: _log,
          );
          final bio = await fetchNavidromeArtistBio(
            target,
            album.first.artistId,
            onError: _log,
          );
          if (note.isNotEmpty) info["专辑介绍"] = note;
          if (bio.isNotEmpty) info["艺人介绍"] = bio;
        }
      }
    } else {
      final target = _target;
      if (target != null) {
        info.addAll(
          await fetchLmsTrackInfo(target, song.id, onError: _log),
        );
      }
    }
    if (!mounted) return;
    setState(() {
      _trackInfo = info;
      _openPlayerPage();
    });
  }

  Widget _songTile(
    BuildContext context,
    SongInfo song, {
    required bool active,
    required Widget leading,
    Widget? subtitle,
    required Widget trailing,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onSecondaryTapDown: (d) => unawaited(_showSongMenu(context, song, d)),
      child: Material(
        color: Colors.transparent,
        child: ListTile(
        dense: true,
        selected: active,
        selectedTileColor: const Color(0x26E3A45A),
        leading: leading,
        title: Text(song.title),
        subtitle: subtitle ?? Text(song.artist.isEmpty ? "未知艺人" : song.artist),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            IconButton(
              icon: Icon(
                _isFavorite(song) ? Icons.favorite : Icons.favorite_border,
                size: 17,
                color: _isFavorite(song)
                    ? SonoraColors.gold
                    : SonoraColors.text3,
              ),
              tooltip: _isFavorite(song) ? "取消收藏" : "收藏到我的收藏",
              padding: EdgeInsets.zero,
              constraints:
                  const BoxConstraints.tightFor(width: 30, height: 30),
              onPressed: () => unawaited(_toggleFavorite(song)),
            ),
            trailing,
          ],
        ),
        onTap: onTap,
        ),
      ),
    );
  }

  Future<void> _setPlayMode(PlayMode mode) async {
    if (!mounted) return;
    setState(() => _playMode = mode);
    _settings.playMode = mode.name;
    unawaited(_saveSettings());
    if (_activeLibrary == "navidrome" && _source == "navidrome") {
      final a = _audio;
      if (a != null) {
        // One URL at a time: LoopMode.all/shuffle would just repeat that URL.
        // Only repeat-one is delegated to the engine; every other mode is
        // applied in the completion handler against our own song queue.
        await a.setShuffleModeEnabled(false);
        await a.setLoopMode(
          mode == PlayMode.loopOne ? LoopMode.one : LoopMode.off,
        );
      }
    } else {
      final repeat = lmsRepeatForPlayMode(mode);
      final shuffle = lmsShuffleForPlayMode(mode);
      final target = _target;
      final id = _playerId;
      if (target != null && id != null) {
        for (final cmd in lmsModeCommands(repeat, shuffle)) {
          await sendLmsCommand(target, id, cmd, onError: _log);
        }
      }
    }
    _log("播放模式：${mode.label}");
  }

  Widget _scrapeButton(String scope, {String label = "联网补全"}) {
    return TextButton.icon(
      icon: _scraping
          ? const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.cloud_download_outlined, size: 14),
      label: Text(
        _scraping ? "正在刮削…" : label,
        style: const TextStyle(fontSize: 11),
      ),
      onPressed: _scraping ? null : () => unawaited(_scrapeNow(scope)),
    );
  }

  Future<void> _scrapeNow(String scope) async {
    if (_scraping) return;
    String artist = _status.artist.isNotEmpty
        ? _status.artist
        : (_currentSong?.artist ?? "");
    String album = _status.album.isNotEmpty
        ? _status.album
        : (_currentSong?.album ?? "");
    String title = _status.title.isNotEmpty
        ? _status.title
        : (_currentSong?.title ?? "");
    if (scope == "albumDetail") {
      final detail = _detailAlbum;
      if (detail != null) {
        artist = detail.artist;
        album = detail.name;
        title = "";
      }
    }
    if (artist.isEmpty && album.isEmpty && title.isEmpty) {
      _log("刮削失败：缺少歌手、专辑或曲目信息");
      return;
    }
    if (!mounted) return;
    setState(() => _scraping = true);
    try {
      final data = await scrapeMetadata(
        artist: artist,
        album: album,
        title: scope == "artist" ? "" : title,
      );
      if (!mounted) return;
      var changed = false;
      setState(() {
        if (data.artistBio.isNotEmpty) {
          if ((_trackInfo["艺人介绍"] ?? "").isEmpty) {
            _trackInfo = <String, String>{
              ..._trackInfo,
              "艺人介绍": data.artistBio,
            };
            changed = true;
          }
          if (_artistBio.isEmpty) {
            _artistBio = data.artistBio;
            changed = true;
          }
        }
        if (data.albumNote.isNotEmpty && _albumNote.isEmpty) {
          _albumNote = data.albumNote;
          changed = true;
        }
        if (data.trackNote.isNotEmpty &&
            (_trackInfo["曲目资料"] ?? "").isEmpty) {
          _trackInfo = <String, String>{
            ..._trackInfo,
            "曲目资料": data.trackNote,
          };
          changed = true;
        }
        if (data.artistImageUrl.isNotEmpty && artist.isNotEmpty) {
          _artistImages.putIfAbsent(artist, () => data.artistImageUrl);
          changed = true;
        }
      });
      _log("资料刮削：${data.source.isEmpty ? "无结果" : data.source}");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              changed
                  ? "已从 ${data.source.isEmpty ? "网络" : data.source} 补全资料"
                  : "没有发现可补全的新资料",
            ),
            duration: const Duration(milliseconds: 1600),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _scraping = false);
    }
  }

  Future<void> _refreshTrackInfo(String trackId) async {
    final target = _target;
    if (target == null || trackId.isEmpty) return;
    final info = await fetchLmsTrackInfo(target, trackId, onError: _log);
    final localLyric = lyricCache.read(
      lyricCacheKey(_status.title, _status.artist, _status.album),
    );
    final result = await fetchResolvedLyrics(
      target,
      trackId,
      title: _status.title,
      artist: _status.artist,
      album: _status.album,
      duration: _status.duration,
      online: false,
      onError: _log,
    );
    final bios = await fetchLmsBios(
      target,
      artist: _status.artist,
      album: _status.album,
      onError: _log,
    );
    if (!mounted || _status.trackId != trackId) return;
    setState(() {
      _trackInfo = <String, String>{...info, ...bios};
      _lyrics = localLyric != null
          ? parseLrc(localLyric["raw"] ?? "")
          : result.lines;
      _lastLyricScrollIndex = -1;
      _lyricSource = localLyric != null
          ? "本地歌词 · ${localLyric["source"] ?? "已下载"}"
          : result.source;
      _lyricRawText = localLyric?["raw"] ?? "";
      _lyricCacheKey = lyricCacheKey(_status.title, _status.artist, _status.album);
    });
  }

  static const _modeIcons = <PlayMode, IconData>{
    PlayMode.sequential: Icons.arrow_forward,
    PlayMode.loopAll: Icons.repeat,
    PlayMode.loopOne: Icons.repeat_one,
    PlayMode.shuffle: Icons.shuffle,
  };

  Widget _playModeBar({bool compact = false}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: PlayMode.values.map((mode) {
        final active = mode == _playMode;
        final button = IconButton(
          icon: Icon(
            _modeIcons[mode],
            size: compact ? 20 : 22,
            color: active ? SonoraColors.primary : SonoraColors.text3,
          ),
          tooltip: mode.label,
          onPressed: () async {
            await _setPlayMode(mode);
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text("播放模式：${mode.label}"),
                duration: const Duration(milliseconds: 1400),
                behavior: SnackBarBehavior.floating,
              ),
            );
          },
        );
        return Container(
          decoration: BoxDecoration(
            color: active ? const Color(0x33E3A45A) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: button,
        );
      }).toList(),
    );
  }

  static const _infoLabels = <String, String>{
    "artist": "艺人",
    "album": "专辑",
    "albumartist": "专辑艺人",
    "trackartist": "曲目艺人",
    "genre": "曲风",
    "genres": "曲风",
    "year": "年份",
    "tracknum": "曲目号",
    "disc": "光盘",
    "url": "文件路径",
    "addedTime": "加入时间",
    "playcount": "播放次数",
    "type": "格式",
    "专辑介绍": "专辑介绍",
    "艺人介绍": "艺人介绍",
  };

  Widget _trackInfoCard() {
    if (_trackInfo.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Text(
          "服务器未提供更多资料",
          style: TextStyle(fontSize: 12, color: SonoraColors.text3),
        ),
      );
    }
    return SizedBox(
      height: 230,
      child: ListView(
        children: _trackInfo.entries.map((e) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SizedBox(
                  width: 68,
                  child: Text(
                    _infoLabels[e.key] ?? e.key,
                    style: TextStyle(
                      fontSize: 11,
                      color: SonoraColors.text3,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    e.value,
                    style: TextStyle(
                      fontSize: 11,
                      color: SonoraColors.text,
                    ),
                  ),
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _fullscreenBody() {
    final panels = <BigScreenPanel>[];
    // The queue is the panel users reach for first; keep it at the front.
    if (_showQueue) {
      panels.add(
        BigScreenPanel(
          label: "播放列表",
          child: _songListPanel(_songs, onTap: _playQueueSong),
        ),
      );
    }
    if (_showArtistInfo) {
      panels.add(BigScreenPanel(label: "艺人", child: _artistPanelBody()));
    }
    if (_showAlbumInfo) {
      panels.add(BigScreenPanel(label: "专辑", child: _albumPanelBody()));
    }
    if (_showTrackInfo) {
      panels.add(
        BigScreenPanel(
          label: "曲目资料",
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _qualityCard(),
                if (_trackInfo.isNotEmpty) const SizedBox(height: 6),
                _trackInfoCard(),
              ],
            ),
          ),
        ),
      );
    }
    final audio = _audioInfo;
    final quality = <String>[];
    if (audio != null && audio.hasData) {
      if (audio.format.isNotEmpty) quality.add(audio.format.toUpperCase());
      if (audio.sampleRate > 0) quality.add(audio.sampleRateText);
      if (audio.bitDepth > 0) quality.add("${audio.bitDepth}bit");
      if (audio.lossless) quality.add("无损");
    }
    return BigScreenScaffold(
      cover: _coverProvider(900),
      title: _status.title.isEmpty ? "未播放" : _status.title,
      artist: _status.artist,
      album: _status.album,
      quality: quality.join(" · "),
      lyrics: _lyrics
          .map((line) => BigScreenLyric(text: line.text, timeMs: line.timeMs))
          .toList(growable: false),
      activeLyricIndex: _currentLyricIndex(),
      lyricsVisible: _showLyrics,
      lyricTools: _lyricTools(),
      lyricController: _bigScreenLyricScroll,
      playing: _status.isPlaying,
      transport: _transportRow(compact: true),
      compactTransport: _bigScreenCompactTransport(),
      immersiveTransport: _transportRow(compact: true),
      progress: _progressSlider(),
      positionText: formatDuration(
        _seeking ? _seekValue.round() : _status.position,
      ),
      durationText: formatDuration(_status.duration),
      volumeControls: Row(
        children: <Widget>[
          const Icon(Icons.volume_down, size: 15, color: SonoraColors.text3),
          Expanded(
            child: Slider(
              value: _volume.toDouble(),
              min: 0,
              max: 100,
              onChanged: (v) => setState(() => _volume = v.round()),
              onChangeEnd: (v) => unawaited(_setVolume(v.round())),
            ),
          ),
        ],
      ),
      modeBar: _playModeBar(compact: true),
      toggles: <BigScreenToggle>[
        BigScreenToggle(
          icon: Icons.queue_music,
          tooltip: "播放列表",
          active: _showQueue,
          onTap: () => setState(() => _showQueue = !_showQueue),
        ),
        BigScreenToggle(
          icon: Icons.lyrics,
          tooltip: "歌词",
          active: _showLyrics,
          onTap: () => setState(() => _showLyrics = !_showLyrics),
        ),
        BigScreenToggle(
          icon: Icons.person_outline,
          tooltip: "歌手信息",
          active: _showArtistInfo,
          onTap: () => setState(() => _showArtistInfo = !_showArtistInfo),
        ),
        BigScreenToggle(
          icon: Icons.album,
          tooltip: "专辑信息",
          active: _showAlbumInfo,
          onTap: () => setState(() => _showAlbumInfo = !_showAlbumInfo),
        ),
        BigScreenToggle(
          icon: Icons.info_outline,
          tooltip: "曲目资料",
          active: _showTrackInfo,
          onTap: () => setState(() => _showTrackInfo = !_showTrackInfo),
        ),
      ],
      panels: panels,
      focusMode: _focusMode,
      onFocusModeChanged: _setFocusMode,
      onExit: () {
        _setFocusMode(false);
        Navigator.of(context).pop();
      },
    );
  }

  Future<void> _enterFullscreen() async {
    _setFocusMode(false);
    try {
      await _windowChannel.invokeMethod(
        "setFullScreen",
        <String, dynamic>{"enabled": true},
      );
    } catch (e) {
      _log("进入全屏失败 $e");
    }
    if (!mounted) return;
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        fullscreenDialog: true,
        builder: (_) => Scaffold(
          backgroundColor: SonoraColors.background,
          body: ValueListenableBuilder<int>(
            valueListenable: _playerRevision,
            builder: (context, _, __) => _fullscreenBody(),
          ),
        ),
      ),
    );
    if (!mounted) return;
    try {
      await _windowChannel.invokeMethod(
        "setFullScreen",
        <String, dynamic>{"enabled": false},
      );
    } catch (_) {}
  }

  Widget _miniCover(double size) {
    if (_source == "navidrome") {
      final url = _currentSong?.coverUrl ?? _status.artworkUrl;
      if (url.isNotEmpty) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.network(
            url,
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) =>
                Icon(Icons.album, size: size * 0.55),
          ),
        );
      }
    } else {
      final cid = _status.coverId;
      final target = _target;
      if (cid.isNotEmpty && target != null) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image(
            image: LmsCoverImage(target: target, coverId: cid, size: size.toInt()),
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) =>
                Icon(Icons.album, size: size * 0.55),
          ),
        );
      }
    }
    return Icon(Icons.album, size: size * 0.55);
  }

  Widget _songListPanel(
    List<SongInfo> songs, {
    Future<void> Function(SongInfo)? onTap,
  }) {
    if (songs.isEmpty) {
      return const Center(
        child: Text(
          "暂无歌曲",
          style: TextStyle(fontSize: 12, color: SonoraColors.text3),
        ),
      );
    }
    return ListView.builder(
      itemCount: songs.length,
      itemBuilder: (context, i) {
        final song = songs[i];
        return _songTile(
          context,
          song,
          active: song.id == _status.trackId,
          leading: Text(
            song.trackText.isEmpty ? "${i + 1}" : song.trackText,
            style: const TextStyle(fontSize: 11, color: SonoraColors.text3),
          ),
          subtitle: Text(
            song.metaText.isEmpty ? song.artist : song.metaText,
            style: const TextStyle(fontSize: 11),
          ),
          trailing: Text(
            formatDuration(song.duration),
            style: const TextStyle(fontSize: 11, color: SonoraColors.text3),
          ),
          onTap: () {
            final handler = onTap;
            if (handler != null) {
              unawaited(handler(song));
            } else {
              unawaited(_playSong(song));
            }
          },
        );
      },
    );
  }

  /// The queue/favorites panel body shared by the mini-player popover and
  /// the immersive player page. Keeps tabs, playlist dropdown, play-all and
  /// the current-track marker in one place so both surfaces stay in sync.
  Widget _queuePanelBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            TextButton(
              onPressed: () => setState(() => _queuePanelTab = "queue"),
              child: Text(
                "播放队列 ${_songs.length}",
                style: TextStyle(
                  fontSize: 11,
                  color: _queuePanelTab == "queue"
                      ? SonoraColors.primary
                      : SonoraColors.text3,
                ),
              ),
            ),
            TextButton(
              onPressed: () => setState(() => _queuePanelTab = "favorites"),
              child: Text(
                "我的收藏 ${_visibleFavorites.length}",
                style: TextStyle(
                  fontSize: 11,
                  color: _queuePanelTab == "favorites"
                      ? SonoraColors.primary
                      : SonoraColors.text3,
                ),
              ),
            ),
            GestureDetector(
              onTapDown: (d) => unawaited(_playQueuePlaylistMenu(d)),
              child: Tooltip(
                message: "从自建歌单播放",
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: const <Widget>[
                      Icon(
                        Icons.playlist_play,
                        size: 15,
                        color: SonoraColors.primary,
                      ),
                      Icon(
                        Icons.arrow_drop_down,
                        size: 14,
                        color: SonoraColors.primary,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const Spacer(),
          ],
        ),
        const Divider(color: SonoraColors.line, height: 1),
        const SizedBox(height: 4),
        Expanded(
          child: Column(
            children: <Widget>[
              if (_queuePanelTab == "favorites")
                Row(
                  children: <Widget>[
                    Text(
                      "收藏曲目 ${_visibleFavorites.length}",
                      style: const TextStyle(
                        fontSize: 11,
                        color: SonoraColors.text3,
                      ),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: _visibleFavorites.isEmpty
                          ? null
                          : () => unawaited(_playAllFavorites()),
                      icon: const Icon(Icons.play_arrow, size: 14),
                      label: const Text("播放全部", style: TextStyle(fontSize: 11)),
                    ),
                  ],
                ),
              Expanded(
                child: _queuePanelTab == "queue"
                    ? _songListPanel(_songs, onTap: _playQueueSong)
                    : _songListPanel(
                        _visibleFavorites,
                        onTap: _playFavoritesFrom,
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _queuePanel() {
    return SonoraGlassPanel(
      padding: const EdgeInsets.all(10),
      radius: 14,
      child: SizedBox(
        width: 340,
        height: 280,
        child: Stack(
          children: <Widget>[
            Positioned.fill(child: _queuePanelBody()),
            Positioned(
              right: 0,
              top: 0,
              child: IconButton(
                icon: const Icon(Icons.close, size: 16),
                tooltip: "关闭列表",
                padding: EdgeInsets.zero,
                constraints:
                    const BoxConstraints.tightFor(width: 26, height: 26),
                onPressed: () => setState(() => _queuePanelOpen = false),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _favoriteSongsWidgets() {
    final songs = _visibleFavorites;
    return <Widget>[
      Row(
        children: <Widget>[
          const Text(
            "我的收藏",
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: SonoraColors.text,
            ),
          ),
          const Spacer(),
          ElevatedButton.icon(
            onPressed: () => unawaited(_playAllFavorites()),
            icon: const Icon(Icons.play_arrow, size: 16),
            label: Text("播放全部 (${songs.length})"),
          ),
        ],
      ),
      const SizedBox(height: 8),
      SonoraGlassPanel(
        child: SizedBox(
          height: 420,
          child: songs.isEmpty
              ? const Center(
                  child: Text(
                    "点击曲目右侧红心即可收藏",
                    style: TextStyle(fontSize: 12, color: SonoraColors.text3),
                  ),
                )
              : _songListPanel(songs, onTap: _playFavoritesFrom),
        ),
      ),
    ];
  }

  Widget _bottomPlayerBar() {
    final audio = _audioInfo;
    final fmt = audio == null ? "-" : audio.summary;
    return Container(
      height: 74,
      decoration: const BoxDecoration(
        color: SonoraColors.surface,
        border: Border(top: BorderSide(color: SonoraColors.line)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final cover = GestureDetector(
            onTap: _openPlayerPage,
            child: Tooltip(
              message: "打开播放器",
              child: Padding(
                padding: const EdgeInsets.all(7),
                child: _miniCover(48),
              ),
            ),
          );
          final info = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Text(
                _status.title.isEmpty ? "未播放" : _status.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: SonoraColors.text),
              ),
              Text(
                _status.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  color: SonoraColors.text3,
                ),
              ),
            ],
          );
          if (constraints.maxWidth < 980) {
            return Row(
              children: <Widget>[
                cover,
                Expanded(child: info),
                IconButton(
                  icon: Icon(
                    _status.isPlaying ? Icons.pause : Icons.play_arrow,
                    color: SonoraColors.primary,
                  ),
                  tooltip: _status.isPlaying ? "暂停" : "播放",
                  onPressed: () => unawaited(_togglePlay()),
                ),
                IconButton(
                  icon: const Icon(Icons.queue_music),
                  tooltip: "播放队列",
                  onPressed: () =>
                      setState(() => _queuePanelOpen = !_queuePanelOpen),
                ),
              ],
            );
          }
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: 88,
                  child: Text(
                    fmt,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      color: SonoraColors.text3,
                    ),
                  ),
                ),
                cover,
                SizedBox(width: 140, child: info),
                const SizedBox(width: 6),
                _playModeBar(compact: true),
                const SizedBox(width: 4),
                _transportRow(compact: true),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      _progressSlider(),
                      Row(
                        children: <Widget>[
                          Text(
                            formatDuration(_status.position),
                            style: const TextStyle(
                              fontSize: 11,
                              color: SonoraColors.text3,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            formatDuration(_status.duration),
                            style: const TextStyle(
                              fontSize: 11,
                              color: SonoraColors.text3,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 178,
                  child: Row(
                    children: <Widget>[
                      IconButton(
                        icon: Icon(
                          Icons.queue_music,
                          color: _queuePanelOpen
                              ? SonoraColors.primary
                              : SonoraColors.text2,
                          size: 18,
                        ),
                        tooltip: "播放队列",
                        padding: EdgeInsets.zero,
                        constraints:
                            const BoxConstraints.tightFor(width: 30, height: 30),
                        onPressed: () =>
                            setState(() => _queuePanelOpen = !_queuePanelOpen),
                      ),
                      IconButton(
                        icon: const Icon(Icons.lyrics_outlined, size: 18),
                        tooltip: "打开播放器查看歌词",
                        padding: EdgeInsets.zero,
                        constraints:
                            const BoxConstraints.tightFor(width: 30, height: 30),
                        onPressed: _openPlayerPage,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Slider(
                          value: _volume.toDouble(),
                          min: 0,
                          max: 100,
                          onChanged: (v) => setState(() => _volume = v.round()),
                          onChangeEnd: (v) => unawaited(_setVolume(v.round())),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _panelShell(String title, Widget body) {
    return SonoraGlassPanel(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: SonoraColors.text,
            ),
          ),
          const SizedBox(height: 6),
          const Divider(color: SonoraColors.line, height: 1),
          const SizedBox(height: 6),
          Expanded(child: body),
        ],
      ),
    );
  }

  Widget _lyricTools() {
    final seconds = _lyricOffsetMs / 1000.0;
    final compactButton = ButtonStyle(
      minimumSize: WidgetStateProperty.all<Size>(const Size(0, 0)),
      padding: WidgetStateProperty.all<EdgeInsetsGeometry>(
        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      ),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: WidgetStateProperty.all<TextStyle>(
        const TextStyle(fontSize: 11),
      ),
    );
    return Wrap(
      spacing: 4,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        Text(
          "来源：${_lyricSource.isEmpty ? "音乐服务器" : _lyricSource}",
          style: const TextStyle(fontSize: 11, color: SonoraColors.text3),
        ),
        TextButton.icon(
          onPressed: () => unawaited(_openLyricPicker()),
          icon: const Icon(Icons.swap_horiz, size: 14),
          label: const Text("更换歌词", style: TextStyle(fontSize: 11)),
          style: ButtonStyle(
            minimumSize: WidgetStateProperty.all<Size>(const Size(0, 0)),
            padding: WidgetStateProperty.all<EdgeInsetsGeometry>(
              const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            ),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
        if (_lyricRawText.isNotEmpty && !_lyricSource.startsWith("本地歌词"))
          TextButton.icon(
            onPressed: () => unawaited(_downloadCurrentLyric()),
            icon: const Icon(Icons.download_outlined, size: 14),
            label: const Text("下载歌词", style: TextStyle(fontSize: 11)),
            style: ButtonStyle(
              minimumSize: WidgetStateProperty.all<Size>(const Size(0, 0)),
              padding: WidgetStateProperty.all<EdgeInsetsGeometry>(
                const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              ),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        Tooltip(
          message: "歌词提前 0.5 秒",
          child: OutlinedButton(
            onPressed: () => setState(() => _lyricOffsetMs -= 500),
            style: compactButton,
            child: const Text("-0.5s"),
          ),
        ),
        Tooltip(
          message: "歌词延后 0.5 秒",
          child: OutlinedButton(
            onPressed: () => setState(() => _lyricOffsetMs += 500),
            style: compactButton,
            child: const Text("+0.5s"),
          ),
        ),
        Text(
          "偏移 ${seconds >= 0 ? "+" : ""}${seconds.toStringAsFixed(1)}s",
          style: const TextStyle(fontSize: 11, color: SonoraColors.text2),
        ),
        if (_lyricOffsetMs != 0)
          TextButton(
            onPressed: () => setState(() => _lyricOffsetMs = 0),
            style: compactButton,
            child: const Text("重置", style: TextStyle(fontSize: 11)),
          ),
      ],
    );
  }

  Future<void> _openLyricPicker() async {
    final picked = await showDialog<_PickedLyric>(
      context: context,
      builder: (_) => _LyricPickerDialog(
        title: _status.title,
        artist: _status.artist,
        album: _status.album,
        durationMs: _status.duration * 1000,
        servers: _settings.lyricServers,
      ),
    );
    if (picked == null || !mounted) return;
    final lines = parseLrc(picked.raw);
    if (lines.isEmpty) {
      _log("更换歌词失败：${picked.source} 没有可用歌词行");
      return;
    }
    setState(() {
      _lyrics = lines;
      _lastLyricScrollIndex = -1;
      _lyricSource = picked.source;
      _lyricRawText = picked.raw;
      _lyricCacheKey =
          lyricCacheKey(_status.title, _status.artist, _status.album);
      _lyricOffsetMs = 0;
    });
    _log("更换歌词：${picked.source} ${lines.length} 行（点「下载歌词」可保存）");
  }

  /// Explicit, user-triggered persistence: online search results are never
  /// written to disk unless the listener asks for it.
  Future<void> _downloadCurrentLyric() async {
    if (_lyricRawText.trim().isEmpty || _lyricCacheKey.isEmpty) return;
    final source = _lyricSource.startsWith("本地歌词")
        ? "已下载歌词"
        : _lyricSource;
    lyricCache.write(_lyricCacheKey, _lyricRawText, source);
    final stats = lyricCache.stats();
    if (!mounted) return;
    setState(() {
      _lyricSource = "本地歌词 · $source";
    });
    _log("歌词已下载到本地：${_status.title}（${stats["entries"]} 首）");
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text("歌词已保存 · 共 ${stats["entries"]} 首"),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// Keeps the highlighted lyric around the vertical centre of the panel.
  /// Only called after a frame so the list controller is attached.
  void _scrollLyricToActive(int index) {
    final controller = _lyricScroll;
    if (!controller.hasClients || index < 0 || index >= _lyrics.length) return;
    final offset = lyricCenteredOffset(
      index,
      _playerLyricExtent,
      controller.position.viewportDimension,
      controller.position.maxScrollExtent,
    );
    if ((controller.offset - offset).abs() < 0.5) return;
    controller.jumpTo(offset);
  }

  Widget _lyricsPanelBody() {
    late final Widget body;
    if (!_showLyrics) {
      body = const Center(
        child: Text(
          "歌词面板已关闭",
          style: TextStyle(fontSize: 12, color: SonoraColors.text3),
        ),
      );
    } else if (_lyrics.isEmpty) {
      body = const Center(
        child: Text(
          "服务器未提供歌词，点「更换歌词」从网上搜索。",
          style: TextStyle(fontSize: 12, color: SonoraColors.text3),
        ),
      );
    } else {
      final activeIndex = _currentLyricIndex();
      if (activeIndex != _lastLyricScrollIndex) {
        _lastLyricScrollIndex = activeIndex;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _scrollLyricToActive(activeIndex);
        });
      }
      body = ListView.builder(
        controller: _lyricScroll,
        itemExtent: _playerLyricExtent,
        padding: const EdgeInsets.symmetric(vertical: 4),
        itemCount: _lyrics.length,
        itemBuilder: (context, i) {
          final active = i == activeIndex;
          return Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _lyrics[i].text,
              style: TextStyle(
                fontSize: active ? 15 : 12,
                height: 1.4,
                color: active ? SonoraColors.primary : SonoraColors.text2,
                fontWeight: active ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          );
        },
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _lyricTools(),
        const SizedBox(height: 6),
        Expanded(child: body),
      ],
    );
  }

  Widget _artistPanelBody() {
    final name = _status.artist.isEmpty
        ? (_currentSong?.artist ?? "")
        : _status.artist;
    final bio = _trackInfo["艺人介绍"] ?? _artistBio;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (name.isNotEmpty)
            Row(
              children: <Widget>[
                _artistAvatar(name),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    name,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: SonoraColors.text,
                    ),
                  ),
                ),
              ],
            ),
          const SizedBox(height: 10),
          Text(
            bio.isEmpty ? "暂无歌手介绍" : bio,
            style: const TextStyle(
              fontSize: 12,
              height: 1.6,
              color: SonoraColors.text2,
            ),
          ),
          if (bio.isEmpty) _scrapeButton("artist"),
        ],
      ),
    );
  }

  Widget _albumPanelBody() {
    final title = _status.album.isEmpty
        ? (_currentSong?.album ?? "")
        : _status.album;
    final note = _trackInfo["专辑介绍"] ?? _albumNote;
    final provider = _coverProvider(160);
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (provider != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image(
                image: provider,
                width: 110,
                height: 110,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            )
          else
            const Icon(Icons.album, size: 60, color: SonoraColors.text3),
          const SizedBox(height: 8),
          Text(
            title.isEmpty ? "未知专辑" : title,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: SonoraColors.text,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            note.isEmpty ? "暂无专辑介绍" : note,
            style: const TextStyle(
              fontSize: 12,
              height: 1.6,
              color: SonoraColors.text2,
            ),
          ),
          if (note.isEmpty) _scrapeButton("album"),
        ],
      ),
    );
  }

  Widget _immersivePanels() {
    final panels = <Widget>[];
    // Queue first: it is the panel users open most often while listening.
    if (_showQueue) panels.add(_panelShell("播放队列", _queuePanelBody()));
    if (_showLyrics) {
      panels.add(
        _panelShell("歌词", _lyricsPanelBody()),
      );
    }
    if (_showArtistInfo) panels.add(_panelShell("歌手信息", _artistPanelBody()));
    if (_showAlbumInfo) panels.add(_panelShell("专辑信息", _albumPanelBody()));
    if (panels.isEmpty) {
      return const Center(
        child: Text(
          "请播放歌曲并在此处查看歌词。",
          style: TextStyle(fontSize: 13, color: SonoraColors.text3),
        ),
      );
    }
    if (panels.length == 1) {
      // A single panel must not stretch across the whole remaining width.
      return LayoutBuilder(
        builder: (context, constraints) {
          final available = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : 420.0;
          final width = available < 280.0
              ? available
              : (available > 420.0 ? 420.0 : available);
          return Center(
            child: SizedBox(
              key: const Key("single-player-panel"),
              width: width,
              child: panels.first,
            ),
          );
        },
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 14.0;
        final available = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 1000.0;
        final raw = (available - gap * (panels.length - 1)) / panels.length;
        final width = raw.clamp(260.0, 560.0);
        final children = <Widget>[];
        for (var i = 0; i < panels.length; i++) {
          if (i > 0) children.add(const SizedBox(width: gap));
          children.add(SizedBox(width: width, child: panels[i]));
        }
        // Keep a readable minimum width per panel; scroll horizontally when
        // too many panels are open instead of squeezing them into an overflow.
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        );
      },
    );
  }

  Widget _smallToggle(
    IconData icon,
    String tip,
    bool active,
    VoidCallback onTap,
  ) {
    return IconButton(
      icon: Icon(
        icon,
        size: 18,
        color: active ? SonoraColors.primary : SonoraColors.text3,
      ),
      tooltip: tip,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 34, height: 34),
      onPressed: onTap,
    );
  }

  Widget _panelToggleRow() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _smallToggle(Icons.queue_music, "播放列表", _showQueue,
            () => setState(() => _showQueue = !_showQueue)),
        _smallToggle(Icons.lyrics, "歌词", _showLyrics,
            () => setState(() => _showLyrics = !_showLyrics)),
        _smallToggle(Icons.person_outline, "歌手信息", _showArtistInfo,
            () => setState(() => _showArtistInfo = !_showArtistInfo)),
        _smallToggle(Icons.album, "专辑信息", _showAlbumInfo,
            () => setState(() => _showAlbumInfo = !_showAlbumInfo)),
        _smallToggle(Icons.info_outline, "曲目资料", _showTrackInfo,
            () => setState(() => _showTrackInfo = !_showTrackInfo)),
      ],
    );
  }

  Widget _playerStage() {
    final media = MediaQuery.of(context).size;
    final leftWidth = (media.width * 0.36).clamp(320.0, 420.0);
    final openPanelCount = <bool>[
      _showLyrics,
      _showArtistInfo,
      _showAlbumInfo,
      _showQueue,
    ].where((v) => v).length;
    return Stack(
      children: <Widget>[
        SonoraBackdrop(cover: _coverProvider(600)),
        SafeArea(
          child: Column(
            children: <Widget>[
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Row(
                  children: <Widget>[
                    TextButton.icon(
                      onPressed: () => setState(() => _playerOpen = false),
                      icon: const Icon(Icons.arrow_back, size: 16),
                      label: const Text("返回曲库", style: TextStyle(fontSize: 12)),
                    ),
                    const Spacer(),
                    _playModeBar(compact: true),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.fullscreen, size: 19),
                      color: SonoraColors.primary,
                      tooltip: "大屏模式",
                      onPressed: () => unawaited(_enterFullscreen()),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Row(
                  mainAxisAlignment: openPanelCount == 0
                      ? MainAxisAlignment.center
                      : MainAxisAlignment.start,
                  children: <Widget>[
                    SizedBox(
                      width: openPanelCount == 0
                          ? (media.width * 0.4).clamp(320.0, 420.0)
                          : leftWidth,
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: <Widget>[
                            Center(child: _playbackCover(side: 240)),
                            const SizedBox(height: 12),
                            Text(
                              _status.title.isEmpty ? "未播放" : _status.title,
                              textAlign: TextAlign.center,
                              style: SonoraType.displayOf(24).copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _status.artist.isEmpty
                                  ? ""
                                  : "艺人 · ${_status.artist}",
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 13,
                                color: SonoraColors.text2,
                              ),
                            ),
                            Text(
                              _status.album.isEmpty ? "" : _status.album,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 12,
                                color: SonoraColors.text3,
                              ),
                            ),
                            const SizedBox(height: 10),
                            _progressSlider(),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 8),
                              child: Row(
                                children: <Widget>[
                                  Text(
                                    formatDuration(_status.position),
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: SonoraColors.text2,
                                    ),
                                  ),
                                  const Spacer(),
                                  Text(
                                    formatDuration(_status.duration),
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: SonoraColors.text2,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 4),
                            _transportRow(compact: true),
                            const SizedBox(height: 10),
                            Row(
                              children: <Widget>[
                                const Icon(Icons.volume_down,
                                    size: 16, color: SonoraColors.text3),
                                Expanded(
                                  child: Slider(
                                    value: _volume.toDouble(),
                                    min: 0,
                                    max: 100,
                                    onChanged: (v) =>
                                        setState(() => _volume = v.round()),
                                    onChangeEnd: (v) =>
                                        unawaited(_setVolume(v.round())),
                                  ),
                                ),
                              ],
                            ),
                            if (_showTrackInfo) ...<Widget>[
                              const SizedBox(height: 10),
                              _qualityCard(),
                              if (_trackInfo.isNotEmpty) _trackInfoCard(),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (openPanelCount > 0) ...<Widget>[
                      const SizedBox(width: 14),
                      Expanded(
                        child: _immersivePanels(),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        Positioned(
          right: 16,
          bottom: 12,
          child: _panelToggleRow(),
        ),
      ],
    );
  }

  Widget _logDrawer() {
    return Drawer(
      child: SafeArea(
        child: Column(
          children: <Widget>[
            ListTile(
              title: const Text("运行日志"),
              trailing: TextButton(
                onPressed: () => _logs.value = <String>[],
                child: const Text("清空"),
              ),
            ),
            Expanded(
              child: ValueListenableBuilder<List<String>>(
                valueListenable: _logs,
                builder: (context, entries, _) => ListView.builder(
                  itemCount: entries.length,
                  itemBuilder: (context, i) => Text(
                    entries[entries.length - 1 - i],
                    style: const TextStyle(
                      fontSize: 11,
                      fontFamily: "monospace",
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _settingsScreen({int initialTab = 0}) {
    return ValueListenableBuilder<int>(
      valueListenable: _settingsRevision,
      builder: (context, revision, _) =>
          _settingsScreenBody(initialTab: initialTab),
    );
  }

  Widget _settingsScreenBody({int initialTab = 0}) {
    return DefaultTabController(
      length: 4,
      initialIndex: initialTab < 0 ? 0 : (initialTab > 3 ? 3 : initialTab),
      child: Scaffold(
        key: _settingsScaffoldKey,
        appBar: AppBar(
          leadingWidth: 92,
          leading: sonoraBackLeading(),
          titleSpacing: 0,
          title: Text("设置", style: SonoraType.displayOf(17)),
          bottom: const TabBar(
            tabs: <Widget>[
              Tab(text: "服务器"),
              Tab(text: "缓存"),
              Tab(text: "关于"),
              Tab(text: "帮助"),
            ],
          ),
          actions: <Widget>[
            IconButton(
              icon: const Icon(Icons.article_outlined),
              tooltip: "日志",
              onPressed: () => _settingsScaffoldKey.currentState?.openEndDrawer(),
            ),
          ],
        ),
        endDrawer: _logDrawer(),
        body: TabBarView(
          children: <Widget>[
            SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: _serverSettingsWidgets(),
              ),
            ),
            SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: _cacheWidgets(),
              ),
            ),
            SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: _aboutWidgets(),
              ),
            ),
            SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: _helpWidgets(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Multi-room synchronized playback controls (LMS sync groups).
  Widget _multiroomSyncWidget() {
    return ValueListenableBuilder<int>(
      valueListenable: _syncRevision,
      builder: (context, revision, _) {
        final isLms = _activeLibrary == "lms";
        final others = _onlinePlayers.where((p) => p.id != _playerId).toList();
        return SonoraGlassPanel(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Icon(Icons.speaker_group_outlined,
                        size: 18, color: SonoraColors.primary),
                    const SizedBox(width: 8),
                    Text("多房间同步播放", style: SonoraType.displayOf(15)),
                    if (_syncGroups.isNotEmpty)
                      Text("${_syncGroups.length} 组",
                          style: const TextStyle(fontSize: 11, color: SonoraColors.text3)),
                    const Spacer(),
                    OutlinedButton.icon(
                      onPressed: (_busy || _syncBusy || !isLms)
                          ? null
                          : () => unawaited(_refreshSyncState()),
                      icon: const Icon(Icons.refresh, size: 14),
                      label: const Text("刷新"),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  !isLms
                      ? "同步播放仅适用于 LMS 模式。请先切到 LMS 曲库并连接。"
                      : (_playerId == null
                          ? "尚未连接 LMS 播放器，连接后即可选择同步。"
                          : "勾选其它播放器加入同步组，主播放器播放时全组同步出声。"),
                  style: const TextStyle(fontSize: 11, color: SonoraColors.text3),
                ),
                if (isLms && _playerId != null) ...<Widget>[
                  const SizedBox(height: 8),
                  if (others.isEmpty)
                    const Text("没有检测到其它在线播放器。",
                        style: TextStyle(fontSize: 12, color: SonoraColors.text2)),
                  ...others.map((peer) {
                    final synced = _mySyncPeers.contains(peer.id);
                    return CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: synced,
                      onChanged: _syncBusy
                          ? null
                          : (_) => unawaited(_toggleSyncPeer(peer)),
                      title: Text(peer.name,
                          style: const TextStyle(fontSize: 13)),
                      subtitle: Text(
                        synced ? "已同步" : (peer.connected ? "在线" : "离线"),
                        style: TextStyle(
                            fontSize: 11,
                            color: synced
                                ? SonoraColors.primary
                                : SonoraColors.text3),
                      ),
                      secondary: Icon(
                        synced ? Icons.link : Icons.link_off,
                        size: 18,
                        color: synced ? SonoraColors.primary : SonoraColors.text3,
                      ),
                    );
                  }),
                  if (_mySyncPeers.isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: _syncBusy ? null : () => unawaited(_unsyncAllPeers()),
                        icon: const Icon(Icons.link_off, size: 15),
                        label: const Text("解散同步组"),
                      ),
                    ),
                  if (_syncBusy) const LinearProgressIndicator(minHeight: 2),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _statusRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: <Widget>[
          SizedBox(width: 90, child: Text("$label：")),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }

  List<Widget> _serverSettingsWidgets() {
    return <Widget>[
      const Text(
        "音乐服务器",
        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
      ),
      const SizedBox(height: 8),
      ..._serverListWidgets(),
      const Divider(),
      ..._serverDetailWidgets(),
      if (_busy) const LinearProgressIndicator(),
      const Divider(),
      _statusRow("LMS 版本", _lmsVersion),
      _statusRow(
        "播放器数量",
        _playerCount < 0 ? "-" : "$_playerCount",
      ),
      const SizedBox(height: 6),
      _multiroomSyncWidget(),
      _statusRow("核心状态", _coreStatus),
      _statusRow("OpenSubsonic 状态", _navStatusText),
      _statusRow(
        "当前曲库",
        _activeLibrary == "lms" ? "LMS" : "OpenSubsonic · $_currentServerName",
      ),
      _statusRow(
        "输出设备",
        _coreParams.deviceName.isEmpty ? "默认" : _coreParams.deviceName,
      ),
      const SizedBox(height: 12),
      const Text(
        "服务器列表可切换/添加/修改/删除；选中一台后，下方显示它自己的配置。"
        "本地音质参数与输出设备只属于 LMS 服务器。",
        style: TextStyle(fontSize: 12, color: SonoraColors.text3),
      ),
      const Divider(),
      Row(
        children: <Widget>[
          const Text(
            "曲库元数据缓存",
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const Spacer(),
          OutlinedButton.icon(
            onPressed: _showCacheDialog,
            icon: const Icon(Icons.storage_outlined, size: 16),
            label: const Text("查看 / 清理"),
          ),
        ],
      ),
      const Text(
        "只存曲库元数据，不存封面与音频；7 天过期、8 MiB 上限、按最近使用回收。",
        style: TextStyle(fontSize: 11, color: SonoraColors.text3),
      ),
      const Divider(),
      Row(
        children: <Widget>[
          const Text(
            "歌词服务器（自定义）",
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const Spacer(),
          OutlinedButton.icon(
            onPressed: () => unawaited(_showLyricServerDialog()),
            icon: const Icon(Icons.add, size: 16),
            label: const Text("添加"),
          ),
        ],
      ),
      const Text(
        "默认只从音乐服务器读取歌词；歌词区点「更换歌词」时才搜索内置 QQ / 网易云 / 酷狗与下列自定义源。",
        style: TextStyle(fontSize: 11, color: SonoraColors.text3),
      ),
      ..._lyricServerWidgets(),
    ];
  }

  Future<void> _showCacheDialog() async {
    final stats = metadataCache.stats();
    final entries = stats["entries"] as int;
    final bytes = stats["bytes"] as int;
    final oldest = stats["oldestDays"] as int;
    if (!mounted) return;
    final clear = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: SonoraColors.surface,
        title: const Text(
          "曲库元数据缓存",
          style: TextStyle(color: SonoraColors.text),
        ),
        content: Text(
          "$entries 条 · ${(bytes / 1024).toStringAsFixed(1)} KiB · 最旧 $oldest 天\n"
          "过期与超出 8 MiB 的条目会在启动时自动清理。",
          style: const TextStyle(fontSize: 12, color: SonoraColors.text2),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text("关闭"),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text("立即清理"),
          ),
        ],
      ),
    );
    if (clear == true) {
      metadataCache.clear();
      _log("曲库元数据缓存已清理");
    }
  }

  String _readBuildNumber() {
    final exe = Platform.resolvedExecutable;
    final m = RegExp(r"(.*\.app)/Contents/MacOS/[^/]+$").firstMatch(exe);
    if (m != null) {
      try {
        final plist = File(
          "${m.group(1)}/Contents/Info.plist",
        ).readAsStringSync();
        final v = RegExp(
          r"<key>CFBundleVersion</key>\s*<string>([^<]+)</string>",
        ).firstMatch(plist)?.group(1);
        if (v != null && v.isNotEmpty) return v;
      } catch (_) {}
    }
    return "未知";
  }

  List<Widget> _helpWidgets() {
    final body = TextStyle(
      fontSize: 13,
      height: 1.6,
      color: SonoraColors.text2,
    );
    Widget section(String title, List<String> lines) => Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(title, style: SonoraType.section),
              const SizedBox(height: 8),
              ...lines.map(
                (line) => Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text("· $line", style: body),
                ),
              ),
            ],
          ),
        );
    final content = <Widget>[
      Text("使用手册", style: SonoraType.displayOf(20)),
      const SizedBox(height: 4),
      Text("从连接服务器到日常播放的简明指南。", style: body),
      const Divider(height: 28),
      section("一、连接音乐服务器", <String>[
        "设置 → 服务器 → 选择 LMS，填写主机、端口、网页端口与账号，或指定凭据文件。",
        "OpenSubsonic / Navidrome：点“添加服务器”，填写内网地址与账号；有外网地址时一并填写，App 会自动在内外网之间选择。",
        "同一页面可切换曲库；切换后收藏、歌单与队列会按当前服务器分别显示。",
      ]),
      section("二、浏览与播放", <String>[
        "曲库页支持网格/列表、艺术家/流派/年份/字母分组，点击封面进入专辑详情。",
        "专辑详情里点曲目直接播放整张专辑；底部控制栏提供播放/暂停、上一首/下一首与进度拖动。",
        "底部四个模式按钮依次为顺序播放、列表循环、单曲循环、随机播放；按钮高亮与服务器实际模式保持同步。",
      ]),
      section("三、收藏与自建歌单", <String>[
        "曲目右键菜单选择“收藏到我的收藏”，爱心图标可取消收藏。",
        "顶部爱心按钮进入收藏视图，可“播放全部”；收藏按服务器隔离，数量只统计当前服务器。",
        "右上角歌单图标进入自建歌单：新建、重命名、删除、加歌/移歌，点曲目从该曲开始播放整单。",
      ]),
      section("四、播放队列与歌单下拉", <String>[
        "右下角队列图标打开浮层，包含“播放队列”和“我的收藏”两个标签。",
        "标签后的列表下拉按钮可从当前服务器的自建歌单选择一张，整体替换队列并从第一首播放。",
        "浮层内可逐曲播放、收藏或移除；队列数量随当前曲库更新。",
      ]),
      section("五、资料刮削与信息面板", <String>[
        "播放页可打开歌词、艺人、专辑、队列、曲目信息等面板；服务器已有资料时优先使用服务器数据。",
        "服务器缺少歌手头像、艺人简介、专辑介绍或曲目资料时，点面板中的“联网补全”从豆瓣等公开来源刮削。",
        "刮削结果按曲目/专辑缓存，不会覆盖服务器已有字段；离线时按钮不可用，已有资料仍可正常显示。",
      ]),
      section("六、设置、升级与日志", <String>[
        "关于页显示版本、构建号、平台、支持的服务器与版权信息。",
        "升级页可下载并校验主体/核心，安装前自动备份；升级前请关闭正在播放的音乐。",
        "设置页右上角日志按钮可查看运行日志，排查连接、刮削与升级问题。",
      ]),
      section("七、常见问题", <String>[
        "曲库一直转圈：先在设置页确认服务器可达；若使用代理或 VPN，请确认内网地址没有被代理接管。",
        "歌单无法播放：确认歌单内曲目在服务器上有效；Sonora 会跳过没有可播放 ID 的条目。",
        "资料不完整：服务器未提供时可用联网补全；豆瓣等站点改版或限流时会自动回退到其他公开来源。",
      ]),
    ];
    return <Widget>[
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: content,
          ),
        ),
      ),
    ];
  }

  List<Widget> _cacheWidgets() {
    final textStyle = TextStyle(
      fontSize: 12,
      height: 1.65,
      color: SonoraColors.text2,
    );
    return <Widget>[
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 660),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text("音频缓存", style: SonoraType.displayOf(17)),
              const SizedBox(height: 6),
              Text(
                "Navidrome 曲目在后台边下边播并保存为本地文件，用于精确拖动进度条。"
                "缓存不影响起播；切歌时按容量与过期策略自动清理。",
                style: textStyle,
              ),
              const Divider(height: 26),
              FutureBuilder<CacheStats>(
                future: _audioCache.stats(),
                builder: (context, snap) => _statusRow(
                  "当前占用",
                  snap.hasData
                      ? "${snap.data!.totalMb.toStringAsFixed(1)} MB · "
                          "${snap.data!.fileCount} 个文件"
                      : "统计中…",
                ),
              ),
              _statusRow("容量上限", "${_settings.cacheMaxMb} MB"),
              _statusRow("过期周期", "${_settings.cacheTtlDays} 天"),
              _statusRow(
                "预缓存",
                _settings.prefetchEnabled
                    ? "开启 · 后续 ${_settings.prefetchCount} 首"
                    : "关闭",
              ),
              const SizedBox(height: 14),
              Text("容量上限", style: SonoraType.displayOf(14)),
              const SizedBox(height: 4),
              DropdownButton<int>(
                value: _settings.cacheMaxMb,
                items: const <int>[128, 256, 512, 1024, 2048]
                    .map(
                      (v) => DropdownMenuItem<int>(
                        value: v,
                        child: Text("$v MB"),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => _settings.cacheMaxMb = v);
                  unawaited(_applyCacheSettings());
                },
              ),
              const SizedBox(height: 14),
              Text("过期周期", style: SonoraType.displayOf(14)),
              const SizedBox(height: 4),
              DropdownButton<int>(
                value: _settings.cacheTtlDays,
                items: const <int>[1, 3, 7, 14, 30]
                    .map(
                      (v) => DropdownMenuItem<int>(
                        value: v,
                        child: Text("$v 天"),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => _settings.cacheTtlDays = v);
                  unawaited(_applyCacheSettings());
                },
              ),
              const SizedBox(height: 14),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text("自动预缓存后续曲目", style: SonoraType.displayOf(14)),
                subtitle: const Text(
                  "当前曲目缓存完成后，按容量余量提前下载接下来的几首",
                  style: TextStyle(fontSize: 11, color: SonoraColors.text3),
                ),
                value: _settings.prefetchEnabled,
                onChanged: (v) {
                  setState(() => _settings.prefetchEnabled = v);
                  unawaited(_saveSettings());
                },
              ),
              const SizedBox(height: 6),
              Text("预缓存数量", style: SonoraType.displayOf(14)),
              const SizedBox(height: 4),
              DropdownButton<int>(
                value: _settings.prefetchCount,
                items: const <int>[1, 2, 3, 5]
                    .map(
                      (v) => DropdownMenuItem<int>(
                        value: v,
                        child: Text("$v 首"),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => _settings.prefetchCount = v);
                  unawaited(_saveSettings());
                },
              ),
              const Divider(height: 26),
              Text("歌词缓存", style: SonoraType.displayOf(17)),
              const SizedBox(height: 6),
              const Text(
                "只在歌词区点「下载歌词」时保存；下次播放同一首歌直接使用，不再联网搜索。",
                style: TextStyle(fontSize: 11, color: SonoraColors.text3),
              ),
              const SizedBox(height: 8),
              _lyricCacheSection(textStyle),
              const SizedBox(height: 20),
              ElevatedButton.icon(
                onPressed: () => unawaited(_clearCacheNow()),
                icon: const Icon(Icons.delete_sweep_outlined),
                label: const Text("立即清理缓存"),
              ),
              const SizedBox(height: 14),
              Text(
                "管理策略：超过容量上限时按最近访问时间淘汰最旧文件（保留当前播放曲目）；"
                "超过过期天数未使用的文件在启动时自动清理；手动清理不会删除正在播放的缓存。"
                "预缓存会先等当前曲目缓存完成，再按顺序下载后续曲目；容量不足时自动跳过。",
                style: textStyle,
              ),
            ],
          ),
        ),
      ),
    ];
  }

  Widget _lyricCacheSection(TextStyle textStyle) {
    final stats = lyricCache.stats();
    final entries = stats["entries"] as int;
    final bytes = stats["bytes"] as int;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _statusRow(
          "当前占用",
          "$entries 首 · ${(bytes / 1024).toStringAsFixed(1)} KiB",
        ),
        _statusRow("容量上限", "${_settings.lyricCacheMaxMb} MB"),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Text("容量上限", style: SonoraType.displayOf(14)),
            const SizedBox(width: 12),
            DropdownButton<int>(
              value: _settings.lyricCacheMaxMb,
              items: const <int>[1, 2, 5, 10]
                  .map(
                    (v) => DropdownMenuItem<int>(
                      value: v,
                      child: Text("$v MB"),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                if (v == null) return;
                setState(() => _settings.lyricCacheMaxMb = v);
                unawaited(_applyCacheSettings());
              },
            ),
            const Spacer(),
            OutlinedButton.icon(
              onPressed: () => unawaited(_clearLyricCacheNow()),
              icon: const Icon(Icons.delete_outline, size: 16),
              label: const Text("清理歌词"),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          "超出上限时按最近使用顺序淘汰最旧歌词；手动清理不可恢复。",
          style: textStyle,
        ),
      ],
    );
  }

  Future<void> _clearLyricCacheNow() async {
    lyricCache.clear();
    if (!mounted) return;
    setState(() {});
    _log("已清理全部下载歌词");
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text("已清理全部下载歌词"),
        duration: Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _applyCacheSettings() async {
    _audioCache
      ..maxBytes = _settings.cacheMaxMb * 1024 * 1024
      ..ttl = Duration(days: _settings.cacheTtlDays);
    lyricCache.maxBytes = _settings.lyricCacheMaxMb * 1024 * 1024;
    lyricCache.prune();
    await _saveSettings();
    await _audioCache.expire(keepPath: _audio?.localPath);
    await _audioCache.trim(keepPath: _audio?.localPath);
    if (mounted) setState(() {});
  }

  Future<void> _clearCacheNow() async {
    final removed = await _audioCache.clear(keepPath: _audio?.localPath);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text("已清理 $removed 个缓存文件"),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Widget _audioDiagnosticScreen() {
    return ValueListenableBuilder<int>(
      valueListenable: _settingsRevision,
      builder: (context, revision, _) => Scaffold(
        appBar: AppBar(
          leading: sonoraBackLeading(),
          title: Text("音频链路诊断", style: SonoraType.displayOf(17)),
          actions: <Widget>[
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: "重新诊断",
              onPressed: _runAudioDiagnostic,
            ),
          ],
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    "USB DAC 原始数据流验证",
                    style: SonoraType.displayOf(20),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    "诊断依据：squeezelite 的 -a <延迟>:0 禁止 macOS 重采样，"
                    "-o 指定 USB DAC 绕过系统混音，并比对核心日志里锁定的采样率与曲目原始采样率。",
                    style: TextStyle(fontSize: 12, color: SonoraColors.text2, height: 1.6),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: <Widget>[
                      ElevatedButton.icon(
                        onPressed: _runAudioDiagnostic,
                        icon: const Icon(Icons.play_arrow),
                        label: const Text("运行诊断"),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        onPressed: _audioDiagnostic == null ? null : _exportAudioDiagnostic,
                        icon: const Icon(Icons.save_alt_outlined),
                        label: const Text("导出报告"),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (_audioDiagnostic == null)
                    const Text("点击「运行诊断」开始。",
                        style: TextStyle(fontSize: 13, color: SonoraColors.text3))
                  else ...<Widget>[
                    SonoraGlassPanel(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(_audioDiagnostic!.verdict,
                                style: SonoraType.displayOf(16).copyWith(
                                    color: _audioDiagnostic!.score >= 85
                                        ? SonoraColors.primary
                                        : SonoraColors.gold)),
                            const SizedBox(height: 4),
                            Text("可信度 ${_audioDiagnostic!.score} / 100",
                                style: const TextStyle(
                                    fontSize: 12, color: SonoraColors.text2)),
                            const SizedBox(height: 10),
                            LinearProgressIndicator(
                              value: _audioDiagnostic!.score / 100,
                              minHeight: 4,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    ..._audioDiagnostic!.checks.map((c) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Icon(
                                c.ok ? Icons.check_circle : Icons.warning_amber_rounded,
                                size: 18,
                                color: c.ok ? SonoraColors.primary : SonoraColors.gold,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text("${c.label} · ${c.mark}",
                                        style: const TextStyle(
                                            fontSize: 13, fontWeight: FontWeight.bold)),
                                    const SizedBox(height: 2),
                                    Text(c.detail,
                                        style: const TextStyle(
                                            fontSize: 12, color: SonoraColors.text2, height: 1.5)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        )),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      color: SonoraColors.surface2,
                      child: SelectableText(
                        _audioDiagnostic!.reportText,
                        style: const TextStyle(
                            fontSize: 11, fontFamily: "monospace", height: 1.5),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _aboutWidgets() {
    final aboutText = TextStyle(
      fontSize: 12,
      height: 1.65,
      color: SonoraColors.text2,
    );
    final content = <Widget>[
      const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Text("SONORA", style: SonoraType.wordmark),
      ),
      Text("听音室里的音乐播放器", style: SonoraType.displayOf(20)),
      const SizedBox(height: 4),
      Text(
        "一个专注于本地曲库与网络音乐服务器的桌面播放终端。",
        style: aboutText,
      ),
      const Divider(height: 28),
      _statusRow("版本", _appCurrent),
      _statusRow("构建", _readBuildNumber()),
      _statusRow("平台", "macOS · Flutter"),
      _statusRow("音乐服务器", "LMS / Navidrome（Subsonic）"),
      _statusRow("项目主页", "github.com/songboxiang/sonora"),
      const Divider(height: 28),
      Text("版权", style: SonoraType.displayOf(15)),
      const SizedBox(height: 6),
      Text("© 2026 Sonora. 保留所有权利。", style: aboutText),
      Text(
        "本软件按“原样”提供，不提供任何明示或暗示的保证。",
        style: aboutText,
      ),
      const SizedBox(height: 18),
      Text("致谢", style: SonoraType.displayOf(15)),
      const SizedBox(height: 6),
      Text(
        "感谢 LMS、Navidrome、squeezelite 与 Flutter 开源社区。",
        style: aboutText,
      ),
      const Divider(height: 28),
      Text("音频链路诊断", style: SonoraType.displayOf(15)),
      const SizedBox(height: 6),
      Text(
        "验证送到 USB DAC 的数据是否为绕过 macOS 重采样的原始格式（bit-perfect）。",
        style: aboutText,
      ),
      const SizedBox(height: 8),
      Builder(
        builder: (ctx) => ElevatedButton.icon(
          onPressed: () => Navigator.of(ctx).push(
            MaterialPageRoute<void>(builder: (_) => _audioDiagnosticScreen()),
          ),
          icon: const Icon(Icons.graphic_eq_outlined),
          label: const Text("打开音频诊断"),
        ),
      ),
      const Divider(height: 28),
      Text("升级与更新", style: SonoraType.displayOf(15)),
      const SizedBox(height: 6),
      ..._upgradeWidgets(),
    ];
    return <Widget>[
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 660),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: content,
          ),
        ),
      ),
    ];
  }

  List<Widget> _upgradeWidgets() {
    return <Widget>[
      const Text("主体（程序）", style: TextStyle(fontWeight: FontWeight.bold)),
      _statusRow("当前版本", _appCurrent),
      _statusRow("最新版本", _appLatest),
      if (_appNotes.isNotEmpty)
        Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.all(8),
          color: Colors.grey.shade200,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: _appNotes
                .map(
                  (n) => Text("· $n", style: const TextStyle(fontSize: 12)),
                )
                .toList(),
          ),
        ),
      _field("主体 zip 下载地址（留空则只检查版本）", _appZipUrl),
      _field("SHA256SUMS 地址（zip 同目录）", _appSumsUrl),
      ElevatedButton.icon(
        onPressed: _busy ? null : () => unawaited(_verifyAppDownload()),
        icon: const Icon(Icons.download_outlined),
        label: const Text("下载并校验主体"),
      ),
      if (_appVerify != null)
        _statusRow(
          "主体校验",
          "${_appVerify!.ok ? '通过' : '失败'} · ${_appVerify!.stage} · ${_appVerify!.detail}",
        ),
      const SizedBox(height: 6),
      ElevatedButton.icon(
        onPressed: (_busy || _appVerify?.ok != true)
            ? null
            : () => unawaited(_installApp()),
        icon: const Icon(Icons.swap_horiz),
        label: const Text("安装替换主体"),
      ),
      if (_appInstall != null)
        _statusRow(
          "主体替换",
          "${_appInstall!.ok ? '成功' : '失败'} · ${_appInstall!.stage} · ${_appInstall!.detail}",
        ),
      if (_appBackups.isNotEmpty) ...<Widget>[
        _backupSelector(_appBackups, _appBackupId, (v) {
          if (mounted) setState(() => _appBackupId = v);
        }),
        ElevatedButton.icon(
          onPressed: _busy ? null : () => unawaited(_rollbackApp()),
          icon: const Icon(Icons.undo),
          label: const Text("回滚主体"),
        ),
      ],
      const Divider(),
      const Text("Squeezelite 核心", style: TextStyle(fontWeight: FontWeight.bold)),
      _statusRow("当前版本", _coreCurrent),
      _statusRow("最新版本", _coreAsset?.displayVersion ?? "-"),
      _statusRow("来源", _coreAsset?.filename ?? "-"),
      ElevatedButton.icon(
        onPressed: _busy ? null : () => unawaited(_verifyCoreDownload()),
        icon: const Icon(Icons.download_outlined),
        label: const Text("下载并校验核心"),
      ),
      if (_coreVerify != null)
        _statusRow(
          "核心校验",
          "${_coreVerify!.ok ? '通过' : '失败'} · ${_coreVerify!.stage} · ${_coreVerify!.detail}",
        ),
      const SizedBox(height: 6),
      ElevatedButton.icon(
        onPressed: (_busy ||
                _coreVerify?.ok != true ||
                _coreVerify!.binaryPath.isEmpty)
            ? null
            : () => unawaited(_installCore()),
        icon: const Icon(Icons.swap_horiz),
        label: const Text("安装替换核心"),
      ),
      if (_coreInstall != null)
        _statusRow(
          "核心替换",
          "${_coreInstall!.ok ? '成功' : '失败'} · ${_coreInstall!.stage} · ${_coreInstall!.detail}",
        ),
      if (_coreBackups.isNotEmpty) ...<Widget>[
        _backupSelector(_coreBackups, _coreBackupId, (v) {
          if (mounted) setState(() => _coreBackupId = v);
        }),
        ElevatedButton.icon(
          onPressed: _busy ? null : () => unawaited(_rollbackCore()),
          icon: const Icon(Icons.undo),
          label: const Text("回滚核心"),
        ),
      ],
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        children: <Widget>[
          ElevatedButton.icon(
            onPressed: _busy ? null : () => unawaited(_checkUpdates()),
            icon: const Icon(Icons.refresh),
            label: const Text("重新检查版本"),
          ),
        ],
      ),
      if (_busy) const LinearProgressIndicator(),
      const SizedBox(height: 12),
      const Text(
        "替换前自动备份到 ~/Library/Application Support/Sonora/Backups；"
        "健康检查失败会尝试自动回滚，也可在上方手动选择备份回滚。"
        "主体替换需重启生效；核心替换会短暂停止核心并自动拉起。"
        "核心 md5 / 文件大小来自 SourceForge RSS，无需手动填写。",
        style: TextStyle(fontSize: 12),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return SonoraShortcuts(
      onTogglePlay: () => unawaited(_togglePlay()),
      onSkip: (delta) => unawaited(_skip(delta)),
      onEscape: _handleEscape,
      onVolumeDelta: _handleVolumeDelta,
      onMute: _handleMute,
      child: Scaffold(
      key: _scaffoldKey,
      appBar: AppBar(
        toolbarHeight: 46,
        automaticallyImplyLeading: false,
        centerTitle: false,
        titleSpacing: 0,
        title: const Padding(
          padding: EdgeInsets.only(left: 86),
          child: Text("SONORA", style: SonoraType.wordmark),
        ),
        actions: <Widget>[
          SizedBox(
            width: 34,
            child: IconButton(
              icon: const Icon(Icons.playlist_play, size: 18),
              tooltip: "自建歌单",
              padding: EdgeInsets.zero,
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => _playlistsScreen()),
                );
              },
            ),
          ),
          SizedBox(
            width: 34,
            child: IconButton(
              icon: const Icon(Icons.article_outlined, size: 17),
              tooltip: "日志",
              padding: EdgeInsets.zero,
              onPressed: () => _scaffoldKey.currentState?.openEndDrawer(),
            ),
          ),
          SizedBox(
            width: 34,
            child: PopupMenuButton<String>(
              icon: const Icon(Icons.settings_outlined, size: 17),
              tooltip: "设置",
              padding: EdgeInsets.zero,
              onSelected: (value) {
                const tabs = <String, int>{
                  "server": 0,
                  "cache": 1,
                  "about": 2,
                  "help": 3,
                };
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        _settingsScreen(initialTab: tabs[value] ?? 0),
                  ),
                );
              },
              itemBuilder: (context) => const <PopupMenuEntry<String>>[
                PopupMenuItem<String>(
                  value: "server",
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.dns_outlined, size: 17),
                      SizedBox(width: 10),
                      Text("服务器"),
                    ],
                  ),
                ),
                PopupMenuItem<String>(
                  value: "cache",
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.storage_outlined, size: 17),
                      SizedBox(width: 10),
                      Text("缓存"),
                    ],
                  ),
                ),
                PopupMenuItem<String>(
                  value: "about",
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.info_outline, size: 17),
                      SizedBox(width: 10),
                      Text("关于 · 检查更新"),
                    ],
                  ),
                ),
                PopupMenuItem<String>(
                  value: "help",
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.help_outline, size: 17),
                      SizedBox(width: 10),
                      Text("帮助"),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      endDrawer: _logDrawer(),
      body: _playerOpen
          ? _playerStage()
          : Stack(
              children: <Widget>[
                Column(
                  children: <Widget>[
                    Expanded(
                      // The album identity stays pinned; long descriptions
                      // scroll inside their own header area.
                      child: _detailAlbum != null && !_showFavoritesOnly
                          ? LayoutBuilder(
                              builder: (context, constraints) {
                                const trackHeaderHeight = 34.0;
                                final headerHeight =
                                    (constraints.maxHeight * 0.44).clamp(
                                  180.0,
                                  360.0,
                                );
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: <Widget>[
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        12, 8, 12, 0,
                                      ),
                                      child: _libraryStatusRow(),
                                    ),
                                    // Fit the header to its content; only
                                    // scroll internally when it grows tall.
                                    ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxHeight: headerHeight,
                                      ),
                                      child: SingleChildScrollView(
                                        padding: const EdgeInsets.fromLTRB(
                                          12, 6, 12, 0,
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children:
                                              _albumDetailHeaderWidgets(),
                                        ),
                                      ),
                                    ),
                                    SizedBox(
                                      height: trackHeaderHeight,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                        ),
                                        child: _trackListHeader(),
                                      ),
                                    ),
                                    if (_loadingTracks)
                                      const LinearProgressIndicator(),
                                    Expanded(
                                      child: SingleChildScrollView(
                                        padding: const EdgeInsets.fromLTRB(
                                          12, 0, 12, 12,
                                        ),
                                        child: _expandedTrackList(
                                          "album:${_detailAlbum!.id}",
                                          includeHeader: false,
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              },
                            )
                          : SingleChildScrollView(
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  _libraryStatusRow(),
                                  const SizedBox(height: 6),
                                  if (_showFavoritesOnly)
                                    ..._favoriteSongsWidgets(),
                                  if (!_showFavoritesOnly &&
                                      _activeLibrary == "lms")
                                    ..._lmsLibraryWidgets(),
                                  if (!_showFavoritesOnly &&
                                      _activeLibrary == "navidrome")
                                    ..._navLibraryWidgets(),
                                ],
                              ),
                            ),
                    ),
                    _bottomPlayerBar(),
                  ],
                ),
                if (_queuePanelOpen)
                  Positioned(
                    right: 12,
                    bottom: 82,
                    child: _queuePanel(),
                  ),
              ],
            ),
      ),
    );
  }

  /// Connection status row shared by the library and pinned album detail.
  Widget _libraryStatusRow() {
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            "连接状态：${_activeLibrary == "lms" ? "$_lmsVersion · $_coreStatus · $_settings.lmsName" : "$_navStatusText · $_currentServerName"}",
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: SonoraColors.text3),
          ),
        ),
        TextButton.icon(
          onPressed: () =>
              setState(() => _showFavoritesOnly = !_showFavoritesOnly),
          icon: Icon(
            _showFavoritesOnly ? Icons.favorite : Icons.favorite_border,
            size: 13,
            color: SonoraColors.gold,
          ),
          label: Text(
            "我的收藏 ${_visibleFavorites.length}",
            style: const TextStyle(fontSize: 11),
          ),
        ),
        if (_busy)
          const SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
      ],
    );
  }

  List<Widget> _lyricServerWidgets() {
    final out = <Widget>[];
    for (final server in _settings.lyricServers) {
      out.add(
        Card(
          child: ListTile(
            dense: true,
            leading: const Icon(Icons.lyrics_outlined),
            title: Text(server.name, style: const TextStyle(fontSize: 12)),
            subtitle: Text(
              "搜索：${server.searchUrl}\n歌词：${server.lyricUrl}",
              style: const TextStyle(fontSize: 11, color: SonoraColors.text3),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Wrap(
              spacing: 2,
              children: <Widget>[
                IconButton(
                  tooltip: "编辑歌词服务器",
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  onPressed: () => unawaited(_showLyricServerDialog(server)),
                ),
                IconButton(
                  tooltip: "删除歌词服务器",
                  icon: const Icon(Icons.delete_outline, size: 18),
                  onPressed: () => unawaited(_deleteLyricServer(server.id)),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return out;
  }

  Future<void> _deleteLyricServer(String id) async {
    if (!mounted) return;
    setState(() => _settings.lyricServers.removeWhere((s) => s.id == id));
    await _saveSettings();
    _settingsRevision.value++;
  }

  Future<void> _showLyricServerDialog([LyricServer? existing]) async {
    final name = TextEditingController(text: existing?.name ?? "");
    final search = TextEditingController(text: existing?.searchUrl ?? "");
    final lyric = TextEditingController(text: existing?.lyricUrl ?? "");
    final fieldStyle = const TextStyle(fontSize: 12, color: SonoraColors.text);
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: SonoraColors.surface,
        title: Text(
          existing == null ? "添加歌词服务器" : "编辑歌词服务器",
          style: const TextStyle(color: SonoraColors.text, fontSize: 15),
        ),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                "URL 模板支持 {query} / {id} / {accesskey}。搜索返回 songs 数组，"
                "歌词返回 lyric / lrc / content 或纯 LRC 文本。",
                style: TextStyle(fontSize: 11, color: SonoraColors.text3),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: name,
                style: fieldStyle,
                decoration: const InputDecoration(labelText: "名称", isDense: true),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: search,
                style: fieldStyle,
                decoration: const InputDecoration(
                  labelText: "搜索 URL 模板",
                  isDense: true,
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: lyric,
                style: fieldStyle,
                decoration: const InputDecoration(
                  labelText: "歌词 URL 模板",
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text("取消"),
          ),
          TextButton(
            onPressed: () {
              if (name.text.trim().isEmpty ||
                  search.text.trim().isEmpty ||
                  lyric.text.trim().isEmpty) {
                return;
              }
              Navigator.of(context).pop(true);
            },
            child: const Text("保存"),
          ),
        ],
      ),
    );
    final enteredName = name.text.trim();
    final enteredSearch = search.text.trim();
    final enteredLyric = lyric.text.trim();
    name.dispose();
    search.dispose();
    lyric.dispose();
    if (saved != true || !mounted) return;
    final item = LyricServer(
      id: existing?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      name: enteredName,
      searchUrl: enteredSearch,
      lyricUrl: enteredLyric,
    );
    setState(() {
      final i = _settings.lyricServers.indexWhere((s) => s.id == item.id);
      if (i >= 0) {
        _settings.lyricServers[i] = item;
      } else {
        _settings.lyricServers.add(item);
      }
    });
    await _saveSettings();
    _settingsRevision.value++;
  }
}

class _PickedLyric {
  final String raw;
  final String source;
  final String id;
  const _PickedLyric({
    required this.raw,
    required this.source,
    required this.id,
  });
}

/// Explicit online lyric picker: searches all built-in and user-defined
/// sources, then downloads the LRC for the result the user selects.
class _LyricPickerDialog extends StatefulWidget {
  final String title;
  final String artist;
  final String album;
  final int durationMs;
  final List<LyricServer> servers;

  const _LyricPickerDialog({
    required this.title,
    required this.artist,
    required this.album,
    required this.durationMs,
    required this.servers,
  });

  @override
  State<_LyricPickerDialog> createState() => _LyricPickerDialogState();
}

class _LyricPickerDialogState extends State<_LyricPickerDialog> {
  late final TextEditingController _keyword;
  List<LyricHit> _hits = <LyricHit>[];
  bool _loading = true;
  String _error = "";

  @override
  void initState() {
    super.initState();
    _keyword = TextEditingController(
      text: <String>[
        widget.title,
        widget.artist,
      ].where((value) => value.trim().isNotEmpty).join(" "),
    );
    unawaited(_search());
  }

  @override
  void dispose() {
    _keyword.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() {
      _loading = true;
      _error = "";
      _hits = <LyricHit>[];
    });
    final terms =
        _keyword.text.trim().split(RegExp(r"\s+")).where((s) => s.isNotEmpty).toList();
    final title = terms.isNotEmpty ? terms.first : widget.title;
    final artist = terms.length > 1 ? terms.sublist(1).join(" ") : widget.artist;
    try {
      final hits = await searchOnlineLyrics(
        title: title,
        artist: artist,
        album: widget.album,
        durationMs: widget.durationMs,
        servers: widget.servers,
      );
      if (!mounted) return;
      setState(() {
        _hits = hits;
        _loading = false;
        if (hits.isEmpty) {
          _error = "没有找到歌词，可换个关键词，或在设置里添加自定义歌词服务器。";
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = "搜索失败 ${e.toString().split('\n').first}";
      });
    }
  }

  Future<void> _choose(LyricHit hit) async {
    setState(() => _loading = true);
    try {
      final raw = await fetchOnlineLyricText(hit, servers: widget.servers);
      if (!mounted) return;
      if (raw.trim().isEmpty) {
        setState(() {
          _loading = false;
          _error = "该结果没有返回歌词内容";
        });
        return;
      }
      Navigator.of(context).pop(
        _PickedLyric(
          raw: raw,
          source: "${hit.provider} · ${hit.title}",
          id: hit.id,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = "获取歌词失败 ${e.toString().split('\n').first}";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: SonoraColors.surface,
      title: const Text(
        "更换歌词",
        style: TextStyle(color: SonoraColors.text, fontSize: 16),
      ),
      content: SizedBox(
        width: 560,
        height: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _keyword,
                    style: const TextStyle(
                      fontSize: 12,
                      color: SonoraColors.text,
                    ),
                    decoration: const InputDecoration(
                      labelText: "歌曲名 艺人",
                      isDense: true,
                    ),
                    onSubmitted: (_) => unawaited(_search()),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: "搜索歌词",
                  icon: const Icon(Icons.search, color: SonoraColors.primary),
                  onPressed: () => unawaited(_search()),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_loading) const LinearProgressIndicator(minHeight: 2),
            if (!_loading && _error.isNotEmpty)
              Text(
                _error,
                style: const TextStyle(fontSize: 11, color: SonoraColors.gold),
              ),
            const SizedBox(height: 6),
            Expanded(
              child: ListView.builder(
                itemCount: _hits.length,
                itemBuilder: (context, i) {
                  final hit = _hits[i];
                  return ListTile(
                    dense: true,
                    title: Text(
                      hit.title.isEmpty ? hit.label : hit.title,
                      style: const TextStyle(
                        fontSize: 12,
                        color: SonoraColors.text,
                      ),
                    ),
                    subtitle: Text(
                      "${hit.provider} · ${hit.label}",
                      style: const TextStyle(
                        fontSize: 11,
                        color: SonoraColors.text3,
                      ),
                    ),
                    onTap: () => unawaited(_choose(hit)),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text("取消"),
        ),
      ],
    );
  }
}
