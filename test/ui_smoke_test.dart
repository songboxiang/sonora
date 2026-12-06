// UI 层冒烟测试：单曲库主界面 + 底部固定播放器 + 点击封面进入播放器。
import "dart:convert";
import "dart:io";

import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:sonora/core/metadata_cache.dart";
import "package:sonora/core/lyric_cache.dart";
import "package:sonora/core/library_db.dart";
import "package:sonora/core/settings.dart";
import "package:sonora/main.dart";
import "package:sonora/navidrome/cache.dart";

void main() {
  late Directory testHome;

  setUp(() {
    sonoraAutoRestore = false;
    testHome = Directory.systemTemp.createTempSync("sonora-ui-test");
    sonoraSettingsPathOverride = "${testHome.path}/settings.json";
    sonoraCachePathOverride = "${testHome.path}/metadata.json";
    sonoraAudioCachePathOverride = "${testHome.path}/audio";
    sonoraLyricCachePathOverride = "${testHome.path}/lyrics.json";
    sonoraLibraryDbPathOverride = "${testHome.path}/library.sqlite";
  });

  tearDown(() {
    sonoraSettingsPathOverride = null;
    sonoraCachePathOverride = null;
    sonoraAudioCachePathOverride = null;
    sonoraLyricCachePathOverride = null;
    sonoraLibraryDbPathOverride = null;
    if (testHome.existsSync()) testHome.deleteSync(recursive: true);
  });

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(const SonoraApp());
    await tester.pumpAndSettle(const Duration(seconds: 2));
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
  }

  testWidgets("主页只有曲库，播放器从底部封面进入", (tester) async {
    await pumpApp(tester);
    expect(find.text("SONORA"), findsOneWidget);
    expect(find.text("播放"), findsNothing);
    expect(find.byTooltip("打开播放器"), findsOneWidget);
    expect(find.byTooltip("播放队列"), findsWidgets);
    expect(find.text("连接"), findsNothing);
    expect(find.text("升级"), findsNothing);
    expect(find.byTooltip("设置"), findsOneWidget);
    await settle(tester);
  });

  Future<void> openSettingsViaMenu(WidgetTester tester, String entry) async {
    await tester.tap(find.byTooltip("设置"));
    await tester.pumpAndSettle();
    await tester.tap(find.text(entry));
    await tester.pumpAndSettle();
  }

  testWidgets("设置下拉菜单直达服务器页", (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip("设置"));
    await tester.pumpAndSettle();
    expect(find.text("服务器"), findsOneWidget);
    expect(find.text("音质"), findsOneWidget);
    expect(find.text("缓存"), findsOneWidget);
    expect(find.text("关于 · 检查更新"), findsOneWidget);
    expect(find.text("帮助"), findsOneWidget);

    await tester.tap(find.text("服务器"));
    await tester.pumpAndSettle();
    expect(find.text("设置"), findsWidgets);
    expect(find.text("LMS 音乐服务器"), findsOneWidget);
    expect(find.text("Subsonic REST 服务器"), findsOneWidget);
    expect(find.text("我的 LMS 服务器"), findsWidgets);
    expect(find.text("我的音乐服务器"), findsWidgets);
    expect(find.text("添加服务器"), findsOneWidget);
    expect(find.text("扫描设备"), findsOneWidget);
    expect(find.text("独占输出（LMS · 码率直通）"), findsOneWidget);
    expect(find.text("验证输出链路"), findsOneWidget);
    expect(find.textContaining("设备显示名称"), findsOneWidget);
    expect(find.text("参数配置"), findsOneWidget);
    expect(find.text("连接并自动拉起核心"), findsOneWidget);
    expect(find.text("保存配置"), findsOneWidget);
    await settle(tester);
  });

  testWidgets("升级与检查更新位于关于页", (tester) async {
    await pumpApp(tester);
    await openSettingsViaMenu(tester, "关于 · 检查更新");
    for (final label in [
      "版本：",
      "构建：",
      "版权",
      "致谢",
      "升级与更新",
      "下载并校验主体",
      "安装替换主体",
      "下载并校验核心",
      "安装替换核心",
      "重新检查版本",
    ]) {
      expect(find.text(label), findsWidgets);
    }
    expect(find.textContaining("© 2026 Sonora"), findsOneWidget);
    await tester.tap(find.text("帮助").last);
    await tester.pumpAndSettle();
    expect(find.text("使用手册"), findsOneWidget);
    expect(find.textContaining("一、连接音乐服务器"), findsOneWidget);
    expect(find.textContaining("资料刮削"), findsWidgets);
    await settle(tester);
  });

  testWidgets("添加服务器先选类型再填写对应表单", (tester) async {
    await pumpApp(tester);
    await openSettingsViaMenu(tester, "服务器");
    await tester.tap(find.text("添加服务器"));
    await tester.pumpAndSettle();
    expect(find.text("选择服务器类型"), findsOneWidget);
    expect(find.text("Navidrome / OpenSubsonic REST · 应用内播放"), findsOneWidget);

    await tester.tap(
      find.text("Lyrion / Logitech Media Server · squeezelite 播放"),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining("添加LMS 音乐服务器"), findsOneWidget);
    expect(find.text("JSON-RPC 端口"), findsWidgets);
    expect(find.text("slimproto 端口"), findsWidgets);
    expect(find.text("测试连接"), findsOneWidget);
    expect(find.text("保存"), findsOneWidget);
    await tester.tap(find.text("取消").last);
    await tester.pumpAndSettle();
    await settle(tester);
  });

  testWidgets("曲库页保留工具栏与我的收藏入口", (tester) async {
    await pumpApp(tester);
    expect(find.textContaining("连接状态"), findsOneWidget);
    expect(find.text("加载专辑"), findsOneWidget);
    expect(find.byTooltip("大图标"), findsOneWidget);
    expect(find.byTooltip("列表"), findsOneWidget);
    expect(find.text("排序"), findsOneWidget);
    expect(find.textContaining("我的收藏"), findsWidgets);
    expect(find.text("曲库轨道"), findsNothing);
    expect(
      find.text("搜索歌曲 / 专辑").evaluate().isNotEmpty ||
          find.textContaining("LMS 专辑").evaluate().isNotEmpty,
      isTrue,
    );
    await settle(tester);
  });

  testWidgets("播放器页有四向面板开关与音质卡片", (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip("打开播放器"));
    await tester.pumpAndSettle();
    expect(find.text("当前播放效果"), findsNothing);
    expect(find.byTooltip("曲目资料"), findsOneWidget);
    expect(find.byTooltip("实时频谱"), findsOneWidget);
    await tester.tap(find.byTooltip("实时频谱"));
    await tester.pumpAndSettle();
    expect(find.text("实时频谱"), findsWidgets);
    expect(find.textContaining("播放链路"), findsOneWidget);
    expect(find.textContaining("频谱状态"), findsOneWidget);
    expect(find.textContaining("频谱未开启"), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip("曲目资料"));
    await tester.pumpAndSettle();
    expect(find.text("当前播放效果"), findsOneWidget);
    for (final label in ["输出模式", "音质", "无损", "输出"]) {
      expect(find.textContaining("$label："), findsWidgets);
    }
    // Lyrics start collapsed; the switch must still be present and toggled.
    expect(find.byTooltip("歌词"), findsOneWidget);
    await tester.tap(find.byTooltip("歌词"));
    await tester.pumpAndSettle();
    expect(find.text("歌词"), findsOneWidget);
    for (final tip in ["歌手信息", "专辑信息", "播放列表"]) {
      expect(find.byTooltip(tip), findsWidgets);
    }
    for (final tip in ["顺序播放", "列表循环", "单曲循环", "随机播放"]) {
      expect(find.byTooltip(tip), findsWidgets);
    }
    expect(find.byTooltip("大屏模式"), findsOneWidget);
    expect(find.text("返回曲库"), findsOneWidget);
    await settle(tester);
  });

  testWidgets("大屏路由的控制值跟随主界面状态刷新", (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("sonora/window"),
      (call) async => null,
    );
    await pumpApp(tester);
    await tester.tap(find.byTooltip("打开播放器"));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip("大屏模式"));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key("big-screen-topbar")), findsOneWidget);
    await tester.tap(find.byTooltip("展开控制"));
    await tester.pumpAndSettle();
    final volumeSlider = find.byWidgetPredicate(
      (widget) => widget is Slider && widget.max == 100,
    );
    expect(volumeSlider, findsOneWidget);
    expect(tester.widget<Slider>(volumeSlider).value, 100.0);
    await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(volumeSlider).value, 95.0);
    await settle(tester);
  });

  testWidgets("播放器可返回曲库", (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip("打开播放器"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("返回曲库"));
    await tester.pumpAndSettle();
    expect(find.byTooltip("打开播放器"), findsOneWidget);
    expect(find.text("返回曲库"), findsNothing);
    await settle(tester);
  });

  testWidgets("歌词区有更换歌词入口与 0.5 秒时间微调", (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip("打开播放器"));
    await tester.pumpAndSettle();
    // Lyrics are closed by default; open them before checking lyric tools.
    await tester.tap(find.byTooltip("歌词"));
    await tester.pumpAndSettle();
    expect(find.text("更换歌词"), findsOneWidget);
    expect(find.byTooltip("歌词提前 0.5 秒"), findsOneWidget);
    expect(find.byTooltip("歌词延后 0.5 秒"), findsOneWidget);
    expect(find.text("偏移 +0.0s"), findsOneWidget);
    await tester.tap(find.byTooltip("歌词延后 0.5 秒"));
    await tester.pumpAndSettle();
    expect(find.text("偏移 +0.5s"), findsOneWidget);
    await tester.tap(find.byTooltip("歌词提前 0.5 秒"));
    await tester.tap(find.byTooltip("歌词提前 0.5 秒"));
    await tester.pumpAndSettle();
    expect(find.text("偏移 -0.5s"), findsOneWidget);
    await tester.tap(find.text("重置"));
    await tester.pumpAndSettle();
    expect(find.text("偏移 +0.0s"), findsOneWidget);
    await settle(tester);
  });

  testWidgets("自建歌单入口可打开歌单页", (tester) async {
    await pumpApp(tester);
    expect(find.byTooltip("自建歌单"), findsOneWidget);
    await tester.tap(find.byTooltip("自建歌单"));
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(find.textContaining("歌单 ·"), findsWidgets);
    expect(find.text("还没有歌单\n点右上角 + 新建"), findsOneWidget);
  });

  testWidgets("收藏标签可以整体播放并成为队列", (tester) async {
    await pumpApp(tester);
    final queueButtons = find.byTooltip("播放队列");
    expect(queueButtons, findsWidgets);
    await tester.tap(queueButtons.first);
    await tester.pumpAndSettle();
    await tester.tap(find.text("我的收藏 0").last);
    await tester.pumpAndSettle();
    expect(find.text("收藏曲目 0"), findsOneWidget);
    expect(find.text("播放全部"), findsOneWidget);
    await settle(tester);
  });

  testWidgets("队列面板提供自建歌单下拉入口", (tester) async {
    await pumpApp(tester);
    final queueButtons = find.byTooltip("播放队列");
    expect(queueButtons, findsWidgets);
    await tester.tap(queueButtons.first);
    await tester.pumpAndSettle();
    expect(find.byTooltip("从自建歌单播放"), findsOneWidget);
    await tester.tap(find.byTooltip("从自建歌单播放"));
    await tester.pumpAndSettle();
    // No server is configured in the widget test, so the menu reports the
    // empty state instead of building playlist entries.
    expect(find.text("当前服务器没有自建歌单"), findsOneWidget);
    await settle(tester);
  });

  testWidgets("播放器单独一个面板时宽度受限", (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpApp(tester);
    await tester.tap(find.byTooltip("打开播放器"));
    await tester.pumpAndSettle();
    final panel = find.byKey(const Key("single-player-panel"));
    expect(panel, findsOneWidget);
    expect(tester.getSize(panel).width, lessThanOrEqualTo(420));
    await settle(tester);
  });

  void seedFavoriteSettings(String library, String serverId) {
    final settings = AppSettings(
      activeLibrary: library,
      activeServerId: serverId,
      servers: const <OpenSubsonicServer>[
        OpenSubsonicServer(id: "alpha", name: "服务器 A", host: "127.0.0.1:1"),
        OpenSubsonicServer(id: "beta", name: "服务器 B", host: "127.0.0.1:2"),
      ],
      favorites: <dynamic>[
        <String, dynamic>{
          "source": "lms",
          "serverId": "lms",
          "song": <String, dynamic>{"id": "lms-1", "title": "LMS 收藏"},
        },
        <String, dynamic>{
          "source": "navidrome",
          "serverId": "alpha",
          "song": <String, dynamic>{"id": "a-1", "title": "A 收藏一"},
        },
        <String, dynamic>{
          "source": "navidrome",
          "serverId": "alpha",
          "song": <String, dynamic>{"id": "a-2", "title": "A 收藏二"},
        },
        <String, dynamic>{
          "source": "navidrome",
          "serverId": "beta",
          "song": <String, dynamic>{"id": "b-1", "title": "B 收藏"},
        },
      ],
    );
    File(sonoraSettingsPathOverride!)
        .writeAsStringSync(jsonEncode(settings.toJson()));
  }

  testWidgets("播放器页面播放队列面板带完整队列功能", (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip("打开播放器"));
    await tester.pumpAndSettle();
    // The immersive player queue panel must be the full shared body, not a
    // bare song list: same tabs, playlist dropdown and play-all as the mini
    // player popover.
    // The queue panel now starts open; only toggle it when it is not visible.
    if (find.textContaining("播放队列 0").evaluate().isEmpty) {
      await tester.tap(find.byTooltip("播放列表"));
      await tester.pumpAndSettle();
    }
    expect(find.textContaining("播放队列 0"), findsWidgets);
    expect(find.textContaining("我的收藏 0"), findsWidgets);
    expect(find.byTooltip("从自建歌单播放"), findsWidgets);
    await settle(tester);
  });

  testWidgets("设置页提供音频缓存容量、预缓存与立即清理", (tester) async {
    await pumpApp(tester);
    await openSettingsViaMenu(tester, "缓存");
    expect(find.text("音频缓存"), findsOneWidget);
    expect(find.text("容量上限"), findsWidgets);
    expect(find.text("过期周期"), findsWidgets);
    expect(find.text("自动预缓存后续曲目"), findsOneWidget);
    expect(find.text("预缓存数量"), findsOneWidget);
    expect(find.text("歌词缓存"), findsOneWidget);
    expect(find.text("曲库元数据镜像"), findsOneWidget);
    expect(find.text("立即同步元数据"), findsOneWidget);
    expect(find.text("清理当前服务器"), findsOneWidget);
    expect(find.text("清理歌词"), findsOneWidget);
    expect(find.text("2 MB"), findsWidgets);
    expect(find.text("立即清理缓存"), findsOneWidget);
    expect(find.text("512 MB"), findsWidgets);
    expect(find.text("7 天"), findsWidgets);
    expect(find.text("2 首"), findsWidgets);
    await settle(tester);
  });

  testWidgets("音质页集中十段参数均衡器、A/B 旁通与频谱入口", (tester) async {
    await pumpApp(tester);
    await openSettingsViaMenu(tester, "音质");
    expect(find.text("音质与 DSP"), findsOneWidget);
    expect(find.text("参数均衡器"), findsOneWidget);
    expect(find.text("10 段 PEQ，仅作用于 Navidrome 播放链路。"), findsOneWidget);
    expect(
      find.text("LMS 模式由 squeezelite 在服务器端解码，无法使用本机 PEQ；频谱可由 -v 旁路读取。"),
      findsOneWidget,
    );
    expect(find.text("LMS 实时频谱"), findsOneWidget);
    expect(find.text("核心加 -v 旁路导出；在「音质」页或播放器实时频谱入口查看。"), findsOneWidget);
    expect(find.text("查看全屏频谱"), findsWidgets);
    await settle(tester);
  });

  testWidgets("EQ 调音台独立页提供长推子、刻度与预设", (tester) async {
    await pumpApp(tester);
    await openSettingsViaMenu(tester, "音质");
    expect(find.text("参数均衡器"), findsOneWidget);
    expect(find.text("预设"), findsNothing);

    final entry = find.widgetWithText(OutlinedButton, "打开 EQ 调音台");
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.text("均衡器调音台"), findsOneWidget);
    expect(find.text("预设"), findsOneWidget);
    expect(find.text("重置"), findsOneWidget);
    expect(find.text("Hz"), findsWidgets);
    expect(find.text("+12"), findsOneWidget);
    expect(find.text("-12"), findsOneWidget);

    // Regression: a CustomPaint without tight constraints collapses inside a
    // Row, leaving an empty board. Every fader must have real size and react.
    final fader = find.byKey(const ValueKey<int>(0));
    expect(fader, findsOneWidget);
    final faderBox = tester.renderObject<RenderBox>(fader);
    expect(faderBox.size.width, greaterThan(40));
    expect(faderBox.size.height, greaterThan(200));
    final center = tester.getCenter(fader);
    await tester.tapAt(Offset(center.dx, center.dy - 100));
    await tester.pumpAndSettle();
    expect(find.text("+8.25"), findsOneWidget);

    // Choosing a preset repaints the numeric readouts in place.
    await tester.tap(find.text("自定义").first);
    await tester.pumpAndSettle();
    await tester.tap(find.text("低音增强").last);
    await tester.pumpAndSettle();
    expect(find.text("+5.00"), findsOneWidget);
    await settle(tester);
  });

  testWidgets("我的收藏数量只统计当前 LMS 收藏", (tester) async {
    seedFavoriteSettings("lms", "alpha");
    await pumpApp(tester);
    expect(find.text("我的收藏 1"), findsWidgets);
    expect(find.text("我的收藏 4"), findsNothing);
    await settle(tester);
  });

  testWidgets("我的收藏数量跟随当前 OpenSubsonic 服务器", (tester) async {
    seedFavoriteSettings("navidrome", "alpha");
    await pumpApp(tester);
    expect(find.text("我的收藏 2"), findsWidgets);
    final queueButtons = find.byTooltip("播放队列");
    await tester.tap(queueButtons.first);
    await tester.pumpAndSettle();
    await tester.tap(find.text("我的收藏 2").last);
    await tester.pumpAndSettle();
    expect(find.text("收藏曲目 2"), findsOneWidget);
    await settle(tester);
  });

  testWidgets("我的收藏数量按服务器 ID 区分", (tester) async {
    seedFavoriteSettings("navidrome", "beta");
    await pumpApp(tester);
    expect(find.text("我的收藏 1"), findsWidgets);
    await settle(tester);
  });

  testWidgets("服务器页提供多房间同步播放区块", (tester) async {
    await pumpApp(tester);
    await openSettingsViaMenu(tester, "服务器");
    expect(find.text("多房间同步播放"), findsOneWidget);
    expect(find.text("歌词服务器（自定义）"), findsOneWidget);
    expect(find.textContaining("刷新"), findsWidgets);
    expect(find.textContaining("尚未连接 LMS 播放器"), findsWidgets);
    await settle(tester);
  });

  testWidgets("关于页可打开音频链路诊断", (tester) async {
    await pumpApp(tester);
    await openSettingsViaMenu(tester, "关于 · 检查更新");
    expect(find.text("音频链路诊断"), findsOneWidget);
    expect(find.text("打开音频诊断"), findsOneWidget);
    await tester.ensureVisible(find.text("打开音频诊断"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("打开音频诊断"));
    await tester.pumpAndSettle();
    expect(find.text("USB DAC 原始数据流验证"), findsOneWidget);
    expect(find.text("运行诊断"), findsOneWidget);
    expect(find.text("导出报告"), findsOneWidget);
    await tester.ensureVisible(find.text("运行诊断"));
    await tester.tap(find.text("运行诊断"));
    await tester.pumpAndSettle();
    expect(find.textContaining("可信度"), findsWidgets);
    await settle(tester);
  });
}
