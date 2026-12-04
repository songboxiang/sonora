import "dart:convert";
import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:sonora/audio/eq.dart";
import "package:sonora/core/settings.dart";

void main() {
  group("Navidrome 输出配置持久化", () {
    test("输出设备与采样率往返保存", () {
      final s = AppSettings()
        ..navOutputDevice = "USB DAC"
        ..navEngineSampleRate = 96000
        ..navMatchSourceRate = true
        ..navVisualization = true;
      final decoded = AppSettings.fromJson(
        jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>,
      );
      expect(decoded.navOutputDevice, "USB DAC");
      expect(decoded.navEngineSampleRate, 96000);
      expect(decoded.navMatchSourceRate, isTrue);
      expect(decoded.navVisualization, isTrue);

      final eq = AppSettings.fromJson(
        jsonDecode(jsonEncode(<String, dynamic>{
          ...s.toJson(),
          "eqEnabled": true,
          "eqBypass": true,
          "eqBands": eqBandsToJson(findEqPreset("流行")!.bands()),
        })) as Map<String, dynamic>,
      );
      expect(eq.eqEnabled, isTrue);
      expect(eq.eqBypass, isTrue);
      expect(eq.eqBands.first.gainDb, 3);
    });

    test("缺字段时回退到安全默认", () {
      final decoded = AppSettings.fromJson(<String, dynamic>{});
      expect(decoded.navOutputDevice, "");
      expect(decoded.navEngineSampleRate, 44100);
      expect(decoded.navMatchSourceRate, isFalse);
      expect(decoded.navVisualization, isFalse);
      expect(decoded.eqEnabled, isFalse);
      expect(decoded.eqBypass, isFalse);
      expect(decoded.eqBands.length, eqBandCount);
    });
  });

  group("LMS 可视化参数", () {
    test("核心参数开关往返保存", () {
      final p = const CoreParams(visualization: true);
      final decoded = CoreParams.fromJson(
        jsonDecode(jsonEncode(p.toJson())) as Map<String, dynamic>,
      );
      expect(decoded.visualization, isTrue);
      expect(
        AppSettings.fromJson(<String, dynamic>{}).coreParams.visualization,
        isFalse,
      );
    });
  });

  group("输出设备扫描", () {
    test("解析 squeezelite -l 的编号与名称", () {
      final text =
          "Output devices:\n"
          "  0 - Apple Virtual Sound Device [Core Audio]\n"
          "  1 - USB DAC [Core Audio]\n";
      final devices = parseOutputDevices(text);
      expect(devices.length, 2);
      expect(devices.first.id, "0");
      expect(devices.last.name, contains("USB DAC"));
    });
    test("忽略非设备行", () {
      expect(parseOutputDevices("no devices here"), isEmpty);
    });
  });

  group("配置持久化", () {
    test("默认配置使用 LMS 轨道和默认输出", () {
      final s = AppSettings();
      expect(s.activeLibrary, "lms");
      expect(s.coreParams.device, "");
      expect(s.lastDevice, "");
    });

    test("JSON 往返保留账号、轨道与上次输出设备", () {
      final s = AppSettings()
        ..navUser = "demo"
        ..navPassword = "secret"
        ..activeLibrary = "navidrome"
        ..coreParams = paramsForProfile("dsd").copyWith(device: "1");
      final decoded = AppSettings.fromJson(
        jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>,
      );
      expect(decoded.navUser, "demo");
      expect(decoded.navPassword, "secret");
      expect(decoded.activeLibrary, "navidrome");
      expect(decoded.lastDevice, "1");
      expect(decoded.coreParams.profile, "dsd");
      expect(decoded.coreParams.dop, isTrue);
    });

    test("旧版单服务器配置迁移为默认服务器", () {
      final decoded = AppSettings.fromJson(<String, dynamic>{
        "navHost": "10.0.0.8:4533",
        "navUser": "legacy",
        "navPassword": "secret",
      });
      expect(decoded.servers.length, 1);
      expect(decoded.servers.first.name, "我的音乐服务器");
      expect(decoded.servers.first.host, "10.0.0.8:4533");
      expect(decoded.activeServerId, decoded.servers.first.id);
    });

    test("多服务器配置往返保留名称与当前选择", () {
      final s = AppSettings();
      s.servers = <OpenSubsonicServer>[
        const OpenSubsonicServer(
          id: "nas",
          name: "家里 NAS",
          host: "10.0.0.2:4533",
          user: "u1",
          password: "p1",
        ),
        const OpenSubsonicServer(
          id: "office",
          name: "办公室",
          host: "10.0.0.3:4533",
          user: "u2",
          password: "p2",
        ),
      ];
      s.activeServerId = "office";
      final decoded = AppSettings.fromJson(
        jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>,
      );
      expect(decoded.servers.length, 2);
      expect(decoded.servers.last.name, "办公室");
      expect(decoded.activeServer?.name, "办公室");
      expect(decoded.navHost, "10.0.0.3:4533");
    });

    test("SettingsStore 写入后可读回，损坏文件回退默认", () async {
      final dir = Directory.systemTemp.createTempSync("sonora-settings-test-");
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = "${dir.path}/settings.json";
      final store = SettingsStore(path: path);
      final s = AppSettings()..lmsHost = "10.0.0.2";
      await store.save(s);
      expect(SettingsStore(path: path).load().lmsHost, "10.0.0.2");
      File(path).writeAsStringSync("not json");
      expect(SettingsStore(path: path).load().lmsHost, "");
    });
  });

  group("音质预设", () {
    test("各预设的关键开关不同", () {
      expect(paramsForProfile("bitperfect").allowResample, isFalse);
      expect(paramsForProfile("bitperfect").dop, isFalse);
      expect(paramsForProfile("best").dop, isTrue);
      expect(paramsForProfile("dsd").dop, isTrue);
      expect(paramsForProfile("dsd").extraArgs, contains("dsd"));
      expect(paramsForProfile("custom").profile, "custom");
    });

    test("每个参数都有帮助释意", () {
      for (final key in <String>[
        "device",
        "deviceName",
        "playerName",
        "latencyMs",
        "allowResample",
        "rates",
        "dop",
        "buffers",
        "modelName",
        "extraArgs",
      ]) {
        expect(coreParamHelp[key]?.isNotEmpty, isTrue, reason: key);
      }
    });
  });

  test("LMS 服务器名称可持久化", () {
    final s = AppSettings()..lmsName = "客厅 LMS";
    final decoded = AppSettings.fromJson(
      jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>,
    );
    expect(decoded.lmsName, "客厅 LMS");
  });

  test("空凭证路径自动回退到默认凭证文件", () {
    final decoded = AppSettings.fromJson(<String, dynamic>{
      "servers": <dynamic>[
        <String, dynamic>{
          "id": "default",
          "name": "我的音乐服务器",
          "host": "192.168.199.2:4533",
          "user": "",
          "password": "",
          "credsPath": "",
        },
      ],
    });
    expect(decoded.activeServer?.credsPath, defaultNavCredsPath);
  });

  test("播放模式 序列化往返保留", () {
    final a = AppSettings(playMode: "loopOne");
    final b = AppSettings.fromJson(a.toJson());
    expect(b.playMode, "loopOne");
    expect(AppSettings.fromJson(<String, dynamic>{}).playMode, "sequential");
  });

  test("OpenSubsonic 内外网双地址序列化往返", () {
    final s = AppSettings(
      servers: <OpenSubsonicServer>[
        const OpenSubsonicServer(
          id: "dual",
          name: "双地址服务器",
          host: "192.168.1.9:4533",
          externalHost: "https://music.example.com:8443",
          user: "u",
          password: "p",
        ),
      ],
      activeServerId: "dual",
    );
    final decoded = AppSettings.fromJson(
      jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>,
    );
    expect(decoded.activeServer?.host, "192.168.1.9:4533");
    expect(decoded.activeServer?.externalHost, "https://music.example.com:8443");
    expect(decoded.activeServer?.copyWith(externalHost: "").externalHost, "");
  });

  test("自定义歌词服务器序列化往返", () {
    final s = AppSettings(
      lyricServers: <LyricServer>[
        const LyricServer(
          id: "custom1",
          name: "自建歌词",
          searchUrl: "https://lyric.example.com/search?q={query}",
          lyricUrl: "https://lyric.example.com/lrc?id={id}",
        ),
      ],
    );
    final decoded = AppSettings.fromJson(
      jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>,
    );
    expect(decoded.lyricServers.length, 1);
    expect(decoded.lyricServers.first.name, "自建歌词");
    expect(decoded.lyricServers.first.searchUrl, contains("{query}"));
    expect(decoded.lyricServers.first.enabled, isTrue);
  });
}
