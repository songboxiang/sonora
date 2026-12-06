import "dart:convert";
import "dart:io";

import "../audio/eq.dart";
import "l10n.dart";

/// 两条曲库轨道。navidrome 内部标识表示 OpenSubsonic 客户端流轨道。
enum LibraryTrack { lms, navidrome }

/// `squeezelite -l` 输出的一行设备。
class OutputDevice {
  const OutputDevice({required this.id, required this.name, this.raw = ""});

  /// 传给 -o 的编号/名称。
  final String id;

  /// 界面上显示的友好名称。
  final String name;
  final String raw;
}

/// 解析 `  0 - Apple Virtual Sound Device [Core Audio]` 这样的行。
List<OutputDevice> parseOutputDevices(String text) {
  final out = <OutputDevice>[];
  for (final line in text.split(RegExp(r"\r?\n"))) {
    final m = RegExp(r"^\s*(\d+)\s+-\s+(.+?)\s*$").firstMatch(line);
    if (m == null) continue;
    out.add(
      OutputDevice(id: m.group(1)!, name: m.group(2)!.trim(), raw: line.trim()),
    );
  }
  return out;
}

/// 一套 squeezelite 启动参数。所有字段都能在「修改配置」里编辑。
class CoreParams {
  const CoreParams({
    this.profile = "bitperfect",
    this.device = "",
    this.deviceName = "",
    this.playerName = "Sonora-UI",
    this.latencyMs = 10,
    this.allowResample = false,
    this.rates = "44100-384000",
    this.dop = false,
    this.streamBufferKb = 2048,
    this.outputBufferKb = 3445,
    this.modelName = "",
    this.extraArgs = "",
    this.visualization = false,
  });

  final String profile;
  final String device;
  final String deviceName;
  final String playerName;
  final int latencyMs;
  final bool allowResample;
  final String rates;
  final bool dop;
  final int streamBufferKb;
  final int outputBufferKb;
  final String modelName;
  final String extraArgs;

  /// Add squeezelite -v for LMS visualization export.
  final bool visualization;

  CoreParams copyWith({
    String? profile,
    String? device,
    String? deviceName,
    String? playerName,
    int? latencyMs,
    bool? allowResample,
    String? rates,
    bool? dop,
    int? streamBufferKb,
    int? outputBufferKb,
    String? modelName,
    String? extraArgs,
    bool? visualization,
  }) {
    return CoreParams(
      profile: profile ?? this.profile,
      device: device ?? this.device,
      deviceName: deviceName ?? this.deviceName,
      playerName: playerName ?? this.playerName,
      latencyMs: latencyMs ?? this.latencyMs,
      allowResample: allowResample ?? this.allowResample,
      rates: rates ?? this.rates,
      dop: dop ?? this.dop,
      streamBufferKb: streamBufferKb ?? this.streamBufferKb,
      outputBufferKb: outputBufferKb ?? this.outputBufferKb,
      modelName: modelName ?? this.modelName,
      extraArgs: extraArgs ?? this.extraArgs,
      visualization: visualization ?? this.visualization,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    "profile": profile,
    "device": device,
    "deviceName": deviceName,
    "playerName": playerName,
    "latencyMs": latencyMs,
    "allowResample": allowResample,
    "rates": rates,
    "dop": dop,
    "streamBufferKb": streamBufferKb,
    "outputBufferKb": outputBufferKb,
    "modelName": modelName,
    "extraArgs": extraArgs,
    "visualization": visualization,
  };

  static CoreParams fromJson(Map<String, dynamic> m) => CoreParams(
    profile: (m["profile"] ?? "bitperfect").toString(),
    device: (m["device"] ?? "").toString(),
    deviceName: (m["deviceName"] ?? "").toString(),
    playerName: (m["playerName"] ?? "Sonora-UI").toString(),
    latencyMs: int.tryParse((m["latencyMs"] ?? 10).toString()) ?? 10,
    allowResample:
        m["allowResample"] == true || m["allowResample"].toString() == "true",
    rates: (m["rates"] ?? "44100-384000").toString(),
    dop: m["dop"] == true || m["dop"].toString() == "true",
    streamBufferKb:
        int.tryParse((m["streamBufferKb"] ?? 2048).toString()) ?? 2048,
    outputBufferKb:
        int.tryParse((m["outputBufferKb"] ?? 3445).toString()) ?? 3445,
    modelName: (m["modelName"] ?? "").toString(),
    extraArgs: (m["extraArgs"] ?? "").toString(),
    visualization: m["visualization"] == true,
  );
}

const Map<String, String> coreProfiles = <String, String>{
  "bitperfect": "完美码率直通",
  "best": "最佳音质",
  "dsd": "DSD直通",
  "usb": "USB DAC 直连",
  "custom": "自定义",
};

/// 每个参数在 UI 上的帮助释意。
const Map<String, String> coreParamHelp = <String, String>{
  "device": "-o：输出到哪个设备。点「扫描」列出 CoreAudio 设备；选 USB DAC 可绕过系统混音。",
  "deviceName": "给设备起一个易记的名字，只是在本软件里显示，不会写回系统。",
  "playerName": "-n：LMS 里显示的播放器名称。改名后 LMS 会把它当成一个新播放器。",
  "latencyMs": "-a 第一段：目标延迟（毫秒）。越小响应越快，太小可能爆音；一般 10~30。",
  "allowResample": "独占输出（码率直通）：禁止 macOS 重采样（-a <延迟>:0），按曲目原始采样率直连 DAC。开启后仍走系统混音器，不等同于 Audirvana 式设备独占，其他应用仍可发声。",
  "rates": "-r：告诉 LMS 本机支持的采样率范围，如 44100-384000 或 44100,48000,96000,192000。",
  "dop": "-D：设备支持 DSD over PCM 时打开，可把 DSD 信号以 DoP 直通给 DAC。不支持的设备请关闭。",
  "buffers": "-b：流缓冲/输出缓冲（KB）。大缓冲更稳但延迟更高；默认 2048:3445。",
  "modelName": "-M：上报给 LMS 的播放器型号，仅用于显示与皮肤匹配，可留空。",
  "extraArgs": "其它原样追加给 squeezelite 的参数，例如 -c flac,pcm,dsd；不了解时留空。",
  "visualization": "-v：旁路导出 PCM 供本机频谱可视化，不影响音频输出与码率直通。",
};

/// P0：LMS 输出模式的一行摘要，设置页与音质卡片共用。
String lmsOutputModeLabel(CoreParams params) =>
    params.allowResample
        ? tr("允许 macOS 重采样（-a {0}:1）", [params.latencyMs])
        : tr("独占输出 · 码率直通（-a {0}:0）", [params.latencyMs]);

/// P0：能力边界。UI 与诊断报告必须如实告知，不夸大为设备独占。
String get lmsExclusiveBoundary => tr(
  "独占输出只让 squeezelite 禁止 macOS 重采样（-a <延迟>:0），按曲目原始采样率直连 DAC；系统混音器仍在，其他应用仍可发声，不等同于 Audirvana 式设备独占。",
);

/// 预设一键填入参数；用户改动任何一项后 profile 变为 custom。
CoreParams paramsForProfile(
  String profile, {
  CoreParams base = const CoreParams(),
}) {
  switch (profile) {
    case "best":
      return base.copyWith(
        profile: "best",
        latencyMs: 20,
        allowResample: false,
        rates: "44100-384000",
        dop: true,
        streamBufferKb: 4096,
        outputBufferKb: 8192,
      );
    case "dsd":
      return base.copyWith(
        profile: "dsd",
        latencyMs: 20,
        allowResample: false,
        rates: "44100-384000",
        dop: true,
        streamBufferKb: 4096,
        outputBufferKb: 8192,
        extraArgs: "-c flac,pcm,dsd",
      );
    case "usb":
      return base.copyWith(
        profile: "usb",
        latencyMs: 10,
        allowResample: false,
        rates: "44100-384000",
        dop: true,
        streamBufferKb: 2048,
        outputBufferKb: 4096,
      );
    case "bitperfect":
      return base.copyWith(
        profile: "bitperfect",
        latencyMs: 10,
        allowResample: false,
        rates: "44100-384000",
        dop: false,
        streamBufferKb: 2048,
        outputBufferKb: 3445,
      );
    default:
      return base.copyWith(profile: "custom");
  }
}

/// 由参数构造完整启动命令行。纯函数，便于单测。
List<String> buildCoreArgs({
  required CoreParams params,
  required String lmsHost,
  int slimPort = 3483,
  String mac = "",
  bool visualization = false,
}) {
  final args = <String>["-s", "$lmsHost:$slimPort", "-n", params.playerName];
  if (params.device.trim().isNotEmpty) {
    args.addAll(<String>["-o", params.device.trim()]);
  }
  final latency = params.latencyMs.clamp(1, 500);
  args.addAll(<String>["-a", "$latency:${params.allowResample ? 1 : 0}"]);
  if (params.rates.trim().isNotEmpty) {
    args.addAll(<String>["-r", params.rates.trim()]);
  }
  if (params.dop) args.add("-D");
  final sb = params.streamBufferKb.clamp(64, 65536);
  final ob = params.outputBufferKb.clamp(64, 65536);
  args.addAll(<String>["-b", "$sb:$ob"]);
  if (params.modelName.trim().isNotEmpty) {
    args.addAll(<String>["-M", params.modelName.trim()]);
  }
  if (params.extraArgs.trim().isNotEmpty) {
    args.addAll(
      params.extraArgs.trim().split(RegExp(r"\s+")).where((s) => s.isNotEmpty),
    );
  }
  if (mac.trim().isNotEmpty) args.addAll(<String>["-m", mac.trim()]);
  if (params.visualization || visualization) args.add("-v");
  return args;
}

/// 未显式填写凭证路径时的默认值。
const String defaultNavCredsPath = "";

/// 一台兼容 OpenSubsonic / Subsonic 的服务器配置。
class OpenSubsonicServer {
  const OpenSubsonicServer({
    required this.id,
    required this.name,
    this.host = "",
    this.externalHost = "",
    this.user = "",
    this.password = "",
    this.credsPath = "",
  });

  final String id;
  final String name;
  /// 内网地址（IP:端口），优先使用。
  final String host;

  /// 外网地址（域名:端口，可带 https://），内网不可达时回退。
  final String externalHost;
  final String user;
  final String password;
  final String credsPath;

  OpenSubsonicServer copyWith({
    String? id,
    String? name,
    String? host,
    String? externalHost,
    String? user,
    String? password,
    String? credsPath,
  }) {
    return OpenSubsonicServer(
      id: id ?? this.id,
      name: name ?? this.name,
      host: host ?? this.host,
      externalHost: externalHost ?? this.externalHost,
      user: user ?? this.user,
      password: password ?? this.password,
      credsPath: credsPath ?? this.credsPath,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    "id": id,
    "name": name,
    "host": host,
    "externalHost": externalHost,
    "user": user,
    "password": password,
    "credsPath": credsPath,
  };

  static OpenSubsonicServer fromJson(Map<String, dynamic> m) {
    final user = (m["user"] ?? "").toString();
    final password = (m["password"] ?? "").toString();
    var credsPath = (m["credsPath"] ?? "").toString();
    // 老配置里 credsPath 可能为空；没有内联账号密码时补默认路径，避免曲库静默为空。
    if (credsPath.isEmpty && (user.isEmpty || password.isEmpty)) {
      credsPath = defaultNavCredsPath;
    }
    return OpenSubsonicServer(
      id: (m["id"] ?? "").toString(),
      name: (m["name"] ?? "我的音乐服务器").toString(),
      host: (m["host"] ?? "").toString(),
      externalHost: (m["externalHost"] ?? m["backupHost"] ?? "").toString(),
      user: user,
      password: password,
      credsPath: credsPath,
    );
  }
}

/// Server type identifiers used both in settings storage and in the add-server dialog.
class SonoraServerType {
  static const String lms = "lms";
  static const String subsonic = "subsonic";
}

const Map<String, String> serverTypeTitles = <String, String>{
  SonoraServerType.lms: "LMS 音乐服务器",
  SonoraServerType.subsonic: "Subsonic REST 服务器",
};

const Map<String, String> serverTypeSubtitles = <String, String>{
  SonoraServerType.lms: "Lyrion / Logitech Media Server",
  SonoraServerType.subsonic: "Navidrome / OpenSubsonic REST",
};

/// One LMS server. The legacy top-level lms* fields are kept as a mirror of
/// the active entry so older code paths keep working unchanged.
class LmsServer {
  const LmsServer({
    required this.id,
    required this.name,
    this.host = "",
    this.port = "9000",
    this.slimPort = "3483",
    this.user = "",
    this.password = "",
    this.credsPath = "",
  });

  final String id;
  final String name;
  final String host;
  final String port;
  final String slimPort;
  final String user;
  final String password;
  final String credsPath;

  LmsServer copyWith({
    String? id,
    String? name,
    String? host,
    String? port,
    String? slimPort,
    String? user,
    String? password,
    String? credsPath,
  }) {
    return LmsServer(
      id: id ?? this.id,
      name: name ?? this.name,
      host: host ?? this.host,
      port: port ?? this.port,
      slimPort: slimPort ?? this.slimPort,
      user: user ?? this.user,
      password: password ?? this.password,
      credsPath: credsPath ?? this.credsPath,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    "id": id,
    "name": name,
    "host": host,
    "port": port,
    "slimPort": slimPort,
    "user": user,
    "password": password,
    "credsPath": credsPath,
  };

  static LmsServer fromJson(Map<String, dynamic> m) => LmsServer(
    id: (m["id"] ?? "").toString(),
    name: (m["name"] ?? "我的 LMS 服务器").toString(),
    host: (m["host"] ?? "").toString(),
    port: (m["port"] ?? "9000").toString(),
    slimPort: (m["slimPort"] ?? "3483").toString(),
    user: (m["user"] ?? "").toString(),
    password: (m["password"] ?? "").toString(),
    credsPath: (m["credsPath"] ?? "").toString(),
  );
}

/// 用户手动添加的歌词服务器。内置 QQ / 网易云 / 酷狗无需配置。
/// 自定义服务器约定：搜索与歌词 URL 是 GET 模板，支持 {query} / {id} / {accesskey}
/// 三个占位符；搜索返回 {"songs":[{"id","title","artist","album"}]} 或同名数组，
/// 歌词返回 {"lyric": "LRC"} / {"lrc": "LRC"} / 纯 LRC 文本。
class LyricServer {
  const LyricServer({
    required this.id,
    required this.name,
    required this.searchUrl,
    required this.lyricUrl,
    this.enabled = true,
  });

  final String id;
  final String name;
  final String searchUrl;
  final String lyricUrl;
  final bool enabled;

  LyricServer copyWith({
    String? id,
    String? name,
    String? searchUrl,
    String? lyricUrl,
    bool? enabled,
  }) {
    return LyricServer(
      id: id ?? this.id,
      name: name ?? this.name,
      searchUrl: searchUrl ?? this.searchUrl,
      lyricUrl: lyricUrl ?? this.lyricUrl,
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    "id": id,
    "name": name,
    "searchUrl": searchUrl,
    "lyricUrl": lyricUrl,
    "enabled": enabled,
  };

  static LyricServer fromJson(Map<String, dynamic> m) => LyricServer(
    id: (m["id"] ?? "").toString(),
    name: (m["name"] ?? "自定义歌词源").toString(),
    searchUrl: (m["searchUrl"] ?? "").toString(),
    lyricUrl: (m["lyricUrl"] ?? "").toString(),
    enabled: m["enabled"] != false,
  );
}

/// 全部可持久化的界面配置。
class AppSettings {
  AppSettings({
    this.lmsName = "我的 LMS 服务器",
    this.lmsHost = "",
    this.lmsPort = "9000",
    this.slimPort = "3483",
    this.lmsUser = "",
    this.lmsPassword = "",
    this.lmsCredsPath = "",
    List<OpenSubsonicServer>? servers,
    this.activeServerId = "default",
    this.activeLibrary = "lms",
    this.playMode = "sequential",
    this.libraryView = "grid",
    this.librarySort = "name",
    List<dynamic>? favorites,
    List<LyricServer>? lyricServers,
    this.appZipUrl = "",
    this.appSumsUrl = "",
    this.cacheMaxMb = 512,
    this.cacheTtlDays = 7,
    this.lyricCacheMaxMb = 2,
    this.prefetchEnabled = true,
    this.prefetchCount = 2,
    List<LmsServer>? lmsServers,
    this.activeLmsId = "lms-default",
    this.coreParams = const CoreParams(),
    this.localeCode = "zh",
    this.navOutputDevice = "",
    this.navEngineSampleRate = 44100,
    this.navMatchSourceRate = false,
    this.navVisualization = false,
    this.eqEnabled = false,
    this.eqBypass = false,
    List<EqBand>? eqBands,
  }) : eqBands = eqBands ?? flatEqBands(),
       favorites = favorites ?? const <dynamic>[],
       lyricServers = lyricServers ?? const <LyricServer>[],
       servers =
           servers ??
           <OpenSubsonicServer>[
             const OpenSubsonicServer(
               id: "default",
               name: "我的音乐服务器",
               host: "",
             ),
           ],
       lmsServers =
           lmsServers ??
           <LmsServer>[
             LmsServer(
               id: "lms-default",
               name: lmsName,
               host: lmsHost,
               port: lmsPort,
               slimPort: slimPort,
               user: lmsUser,
               password: lmsPassword,
               credsPath: lmsCredsPath,
             ),
           ];

  String lmsName;
  String lmsHost;
  String lmsPort;
  String slimPort;
  String lmsUser;
  String lmsPassword;
  String lmsCredsPath;
  List<OpenSubsonicServer> servers;
  String activeServerId;
  String activeLibrary;
  String playMode;
  String libraryView;
  String librarySort;

  /// 红心收藏：[{"song": {...}, "source": "lms|navidrome", "serverId": "..."}]
  List<dynamic> favorites;

  /// 手动添加的歌词服务器；内置源不在此列。
  List<LyricServer> lyricServers;
  String appZipUrl;
  String appSumsUrl;

  /// Navidrome audio cache: capacity in MB and idle expiry in days.
  int cacheMaxMb;
  int cacheTtlDays;

  /// Disk budget for lyrics the user explicitly downloaded.
  int lyricCacheMaxMb;

  /// Pre-download the next tracks while the current one plays.
  bool prefetchEnabled;
  int prefetchCount;

  List<LmsServer> lmsServers;
  String activeLmsId;
  CoreParams coreParams;
  String localeCode;

  /// Navidrome (SoLoud) output device friendly name. Empty = system default.
  String navOutputDevice;

  /// Engine output sample rate; 44100 by default.
  int navEngineSampleRate;

  /// Experimental: rebuild the engine at the decoded source rate between
  /// tracks. Off by default because it has not been verified on real DACs.
  bool navMatchSourceRate;

  /// FFT spectrum display. Native analysis costs CPU, so it is opt-in.
  bool navVisualization;

  /// Ten-band parametric EQ (Navidrome/SoLoud playback only).
  bool eqEnabled;

  /// A/B bypass keeps the preset but routes the dry signal.
  bool eqBypass;

  /// Persisted band gains / frequencies / Q.
  List<EqBand> eqBands;

  /// 当前选中的 LMS 服务器。
  LmsServer? get activeLms {
    if (lmsServers.isEmpty) return null;
    for (final s in lmsServers) {
      if (s.id == activeLmsId) return s;
    }
    return lmsServers.first;
  }

  /// 当前选中的 OpenSubsonic 服务器。
  OpenSubsonicServer? get activeServer {
    if (servers.isEmpty) return null;
    for (final s in servers) {
      if (s.id == activeServerId) return s;
    }
    return servers.first;
  }

  /// 兼容旧字段名的读写口，便于平滑迁移。
  String get navHost => activeServer?.host ?? "";
  set navHost(String value) => _patchActive(host: value);
  String get navUser => activeServer?.user ?? "";
  set navUser(String value) => _patchActive(user: value);
  String get navPassword => activeServer?.password ?? "";
  set navPassword(String value) => _patchActive(password: value);
  String get navCredsPath => activeServer?.credsPath ?? "";
  set navCredsPath(String value) => _patchActive(credsPath: value);

  void _patchActive({
    String? host,
    String? user,
    String? password,
    String? credsPath,
  }) {
    if (servers.isEmpty) {
      servers.add(const OpenSubsonicServer(id: "default", name: "我的音乐服务器"));
      activeServerId = "default";
    }
    final index = servers.indexWhere((s) => s.id == activeServerId);
    final i = index >= 0 ? index : 0;
    servers[i] = servers[i].copyWith(
      host: host,
      user: user,
      password: password,
      credsPath: credsPath,
    );
    activeServerId = servers[i].id;
  }

  /// 上一次实际使用的输出设备，下次启动默认选中。
  String get lastDevice => coreParams.device;

  Map<String, dynamic> toJson() {
    // Legacy lms* fields are the writable mirror used by older callers.
    // Sync them into the active entry so a direct `settings.lmsHost = ...`
    // is never lost on the next save.
    final mirrored = List<LmsServer>.from(lmsServers);
    final index = mirrored.indexWhere((s) => s.id == activeLmsId);
    if (index >= 0) {
      mirrored[index] = mirrored[index].copyWith(
        name: lmsName,
        host: lmsHost,
        port: lmsPort,
        slimPort: slimPort,
        user: lmsUser,
        password: lmsPassword,
        credsPath: lmsCredsPath,
      );
    }
    return <String, dynamic>{
      "lmsName": lmsName,
      "lmsHost": lmsHost,
      "lmsPort": lmsPort,
      "slimPort": slimPort,
      "lmsUser": lmsUser,
      "lmsPassword": lmsPassword,
      "lmsCredsPath": lmsCredsPath,
      "servers": servers.map((s) => s.toJson()).toList(),
      "activeServerId": activeServerId,
      "navHost": navHost,
      "navUser": navUser,
      "navPassword": navPassword,
      "navCredsPath": navCredsPath,
      "activeLibrary": activeLibrary,
      "playMode": playMode,
      "libraryView": libraryView,
      "librarySort": librarySort,
      "favorites": favorites,
      "lyricServers": lyricServers.map((s) => s.toJson()).toList(),
      "appZipUrl": appZipUrl,
      "appSumsUrl": appSumsUrl,
      "cacheMaxMb": cacheMaxMb,
      "cacheTtlDays": cacheTtlDays,
      "lyricCacheMaxMb": lyricCacheMaxMb,
      "prefetchEnabled": prefetchEnabled,
      "prefetchCount": prefetchCount,
      "lmsServers": mirrored.map((s) => s.toJson()).toList(),
      "activeLmsId": activeLmsId,
      "coreParams": coreParams.toJson(),
      "localeCode": localeCode,
      "navOutputDevice": navOutputDevice,
      "navEngineSampleRate": navEngineSampleRate,
      "navMatchSourceRate": navMatchSourceRate,
      "navVisualization": navVisualization,
      "eqEnabled": eqEnabled,
      "eqBypass": eqBypass,
      "eqBands": eqBandsToJson(eqBands),
    };
  }

  static AppSettings fromJson(Map<String, dynamic> m) {
    final rawServers = m["servers"];
    var servers = <OpenSubsonicServer>[];
    if (rawServers is List) {
      for (final item in rawServers) {
        if (item is Map<String, dynamic>) {
          servers.add(OpenSubsonicServer.fromJson(item));
        }
      }
    }
    if (servers.isEmpty) {
      final host = (m["navHost"] ?? "").toString();
      final user = (m["navUser"] ?? "").toString();
      final password = (m["navPassword"] ?? "").toString();
      final creds = (m["navCredsPath"] ?? "").toString();
      servers.add(
        OpenSubsonicServer(
          id: "default",
          name: "我的音乐服务器",
          host: host,
          user: user,
          password: password,
          credsPath: creds.isEmpty ? defaultNavCredsPath : creds,
        ),
      );
    }
    final rawLmsServers = m["lmsServers"];
    var lmsServers = <LmsServer>[];
    if (rawLmsServers is List) {
      for (final item in rawLmsServers) {
        if (item is Map<String, dynamic>) {
          lmsServers.add(LmsServer.fromJson(item));
        }
      }
    }
    if (lmsServers.isEmpty) {
      lmsServers.add(
        LmsServer(
          id: "lms-default",
          name: (m["lmsName"] ?? "我的 LMS 服务器").toString(),
          host: (m["lmsHost"] ?? "").toString(),
          port: (m["lmsPort"] ?? "9000").toString(),
          slimPort: (m["slimPort"] ?? "3483").toString(),
          user: (m["lmsUser"] ?? "").toString(),
          password: (m["lmsPassword"] ?? "").toString(),
          credsPath: (m["lmsCredsPath"] ?? "").toString(),
        ),
      );
    }
    var activeLmsId = (m["activeLmsId"] ?? "").toString();
    if (!lmsServers.any((s) => s.id == activeLmsId)) {
      activeLmsId = lmsServers.first.id;
    }
    final activeLms = lmsServers.firstWhere(
      (s) => s.id == activeLmsId,
      orElse: () => lmsServers.first,
    );

    var activeServerId = (m["activeServerId"] ?? "").toString();
    if (!servers.any((s) => s.id == activeServerId)) {
      activeServerId = servers.first.id;
    }
    return AppSettings(
      lmsName: activeLms.name,
      lmsHost: activeLms.host,
      lmsPort: activeLms.port,
      slimPort: activeLms.slimPort,
      lmsUser: activeLms.user,
      lmsPassword: activeLms.password,
      lmsCredsPath: activeLms.credsPath,
      servers: servers,
      activeServerId: activeServerId,
      activeLibrary: (m["activeLibrary"] ?? "lms").toString(),
      playMode: (m["playMode"] ?? "sequential").toString(),
      libraryView: (m["libraryView"] ?? "grid").toString(),
      librarySort: (m["librarySort"] ?? "name").toString(),
      favorites: m["favorites"] is List
          ? List<dynamic>.from(m["favorites"] as List)
          : const <dynamic>[],
      lyricServers: m["lyricServers"] is List
          ? <LyricServer>[
              for (final item in m["lyricServers"] as List)
                if (item is Map<String, dynamic>) LyricServer.fromJson(item),
            ]
          : const <LyricServer>[],
      appZipUrl: (m["appZipUrl"] ?? "").toString(),
      appSumsUrl: (m["appSumsUrl"] ?? "").toString(),
      cacheMaxMb: int.tryParse((m["cacheMaxMb"] ?? 512).toString()) ?? 512,
      cacheTtlDays: int.tryParse((m["cacheTtlDays"] ?? 7).toString()) ?? 7,
      lyricCacheMaxMb:
          int.tryParse((m["lyricCacheMaxMb"] ?? 2).toString()) ?? 2,
      prefetchEnabled: m["prefetchEnabled"] != false,
      prefetchCount: int.tryParse((m["prefetchCount"] ?? 2).toString()) ?? 2,
      lmsServers: lmsServers,
      activeLmsId: activeLmsId,
      coreParams: m["coreParams"] is Map<String, dynamic>
          ? CoreParams.fromJson(m["coreParams"] as Map<String, dynamic>)
          : const CoreParams(),
      localeCode: (m["localeCode"] ?? "zh").toString(),
      navOutputDevice: (m["navOutputDevice"] ?? "").toString(),
      navEngineSampleRate:
          int.tryParse((m["navEngineSampleRate"] ?? 44100).toString()) ?? 44100,
      navMatchSourceRate: m["navMatchSourceRate"] == true,
      navVisualization: m["navVisualization"] == true,
      eqEnabled: m["eqEnabled"] == true,
      eqBypass: m["eqBypass"] == true,
      eqBands: eqBandsFromJson(m["eqBands"]),
    );
  }
}

/// 用户目录下的 JSON 配置；密码只落在本机，不写日志。
/// Test-only override so widget tests never read or write the developer's real
/// settings file. Production never sets this.
String? sonoraSettingsPathOverride;

class SettingsStore {
  SettingsStore({String? path}) : path = path ?? SettingsStore.defaultPath();

  static String defaultPath({String? home}) {
    final override = sonoraSettingsPathOverride;
    if (override != null && override.isNotEmpty) return override;
    return "${home ?? Platform.environment["HOME"] ?? ""}"
        "/Library/Application Support/Sonora/settings.json";
  }

  final String path;

  AppSettings load() {
    try {
      final f = File(path);
      if (!f.existsSync()) return AppSettings();
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is Map<String, dynamic>) return AppSettings.fromJson(decoded);
    } catch (_) {}
    return AppSettings();
  }

  Future<void> save(AppSettings settings) async {
    final f = File(path);
    await f.parent.create(recursive: true);
    await f.writeAsString("${jsonEncode(settings.toJson())}\n");
  }
}
