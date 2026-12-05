// 大屏模式的独立视觉布局测试（与播放器页面解耦）。
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:sonora/ui/big_screen.dart";

class _Harness extends StatefulWidget {
  final ScrollController controller;
  final int activeLyricIndex;
  final int lyricCount;
  const _Harness({
    required this.controller,
    required this.activeLyricIndex,
    required this.lyricCount,
  });

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  bool _lyricsVisible = true;
  final ValueNotifier<bool> _focus = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: BigScreenScaffold(
          cover: null,
          title: "测试曲目",
          artist: "测试艺人",
          album: "测试专辑",
          quality: "FLAC · 96kHz · 无损",
          lyrics: List<BigScreenLyric>.generate(
            widget.lyricCount,
            (i) => BigScreenLyric(text: "歌词第 $i 行", timeMs: i * 1000),
          ),
          activeLyricIndex: widget.activeLyricIndex,
          lyricsVisible: _lyricsVisible,
          lyricController: widget.controller,
          playing: false,
          transport: const KeyedSubtree(
            key: Key("transport"),
            child: SizedBox(height: 60),
          ),
          compactTransport: const KeyedSubtree(
            key: Key("compact-transport"),
            child: SizedBox(width: 46, height: 46),
          ),
          immersiveTransport: const KeyedSubtree(
            key: Key("immersive-transport"),
            child: SizedBox(width: 180, height: 58),
          ),
          progress: const Slider(value: 0.2, onChanged: null),
          positionText: "0:20",
          durationText: "4:00",
          volumeControls: const SizedBox(width: 120, height: 30),
          modeBar: const SizedBox(width: 120, height: 30),
          toggles: <BigScreenToggle>[
            BigScreenToggle(
              icon: Icons.lyrics,
              tooltip: "歌词",
              active: _lyricsVisible,
              onTap: () => setState(() => _lyricsVisible = !_lyricsVisible),
            ),
          ],
          panels: const <BigScreenPanel>[],
          focusMode: _focus,
          onFocusModeChanged: (value) => _focus.value = value,
          onExit: () {},
        ),
      ),
    );
  }
}

void main() {
  late ScrollController controller;

  setUp(() => controller = ScrollController());

  Future<void> pumpSubject(
    WidgetTester tester, {
    int activeLyricIndex = 0,
    int lyricCount = 3,
  }) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _Harness(
        controller: controller,
        activeLyricIndex: activeLyricIndex,
        lyricCount: lyricCount,
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets("大屏展示曲目信息、歌词与控制坞", (tester) async {
    await pumpSubject(tester);
    expect(find.text("SONORA"), findsOneWidget);
    expect(find.text("NOW PLAYING"), findsOneWidget);
    expect(find.text("正在播放"), findsOneWidget);
    expect(find.text("测试曲目"), findsWidgets);
    expect(find.textContaining("测试艺人"), findsWidgets);
    expect(find.text("FLAC · 96kHz · 无损"), findsOneWidget);
    expect(find.text("歌词"), findsWidgets);
    expect(find.text("LIVE"), findsOneWidget);
    expect(find.text("歌词第 0 行"), findsOneWidget);
    expect(find.byKey(const Key("big-screen-dock")), findsOneWidget);
    expect(find.byTooltip("退出大屏"), findsOneWidget);
    expect(find.byTooltip("专注模式"), findsOneWidget);
  });

  testWidgets("专注模式是独立聆听室，轻触封面或退出按钮返回", (tester) async {
    await pumpSubject(tester);
    expect(find.byKey(const Key("big-screen-topbar")), findsOneWidget);
    await tester.tap(find.byKey(const Key("big-screen-cover")));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key("focus-stage")), findsOneWidget);
    expect(find.text("FOCUS SESSION"), findsOneWidget);
    expect(find.text("ESC 退出专注"), findsOneWidget);
    expect(find.text("轻触封面或按 ESC 返回"), findsOneWidget);
    expect(find.byKey(const Key("big-screen-topbar")), findsNothing);
    expect(find.byKey(const Key("big-screen-dock")), findsNothing);
    expect(find.byKey(const Key("immersive-transport")), findsOneWidget);
    await tester.tap(find.byKey(const Key("focus-exit")));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key("big-screen-topbar")), findsOneWidget);
    expect(find.byKey(const Key("big-screen-dock")), findsOneWidget);
    await tester.tap(find.byKey(const Key("big-screen-cover")));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("big-screen-cover")));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key("focus-stage")), findsNothing);
  });

  testWidgets("专注模式文字完全位于封面右侧，不相互遮挡", (tester) async {
    await pumpSubject(tester);
    await tester.tap(find.byKey(const Key("big-screen-cover")));
    await tester.pumpAndSettle();
    final coverRight = tester
        .getTopRight(find.byKey(const Key("big-screen-cover")))
        .dx;
    final titleLeft = tester.getTopLeft(find.text("测试曲目").first).dx;
    expect(titleLeft, greaterThanOrEqualTo(coverRight));
    expect(titleLeft - coverRight, greaterThanOrEqualTo(40.0));
  });

  testWidgets("进入大屏时直接定位到当前歌词", (tester) async {
    await pumpSubject(tester, lyricCount: 30, activeLyricIndex: 12);
    expect(controller.offset, greaterThan(0));
  });

  testWidgets("歌词跟随当前行自动居中滚动", (tester) async {
    await pumpSubject(tester, lyricCount: 20, activeLyricIndex: 0);
    expect(controller.offset, 0);
    await pumpSubject(tester, lyricCount: 20, activeLyricIndex: 10);
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(0));
  });

  testWidgets("控制坞默认精简，展开后恢复完整控制", (tester) async {
    await pumpSubject(tester);
    expect(find.byKey(const Key("compact-transport")), findsOneWidget);
    expect(find.byKey(const Key("transport")), findsNothing);
    expect(find.text("0:20"), findsNothing);
    await tester.tap(find.byTooltip("展开控制"));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key("compact-transport")), findsNothing);
    expect(find.byKey(const Key("transport")), findsOneWidget);
    expect(find.text("0:20"), findsOneWidget);
    await tester.tap(find.byTooltip("收起控制"));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key("compact-transport")), findsOneWidget);
  });

  testWidgets("隐藏歌词时给出明确占位", (tester) async {
    await pumpSubject(tester);
    await tester.tap(find.byTooltip("歌词"));
    await tester.pumpAndSettle();
    expect(find.text("歌词已隐藏"), findsOneWidget);
  });

  testWidgets("静止淡出后，任意按键立即恢复外围控件", (tester) async {
    await pumpSubject(tester);
    Finder chromeFinder() => find.ancestor(
          of: find.byKey(const Key("big-screen-topbar")),
          matching: find.byType(AnimatedOpacity),
        ).first;
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedOpacity>(chromeFinder()).opacity, 0.0);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedOpacity>(chromeFinder()).opacity, 1.0);
  });

  testWidgets("静止后外围控件淡出，指针移动后恢复", (tester) async {
    await pumpSubject(tester);
    Finder chromeFinder() => find.ancestor(
          of: find.byKey(const Key("big-screen-topbar")),
          matching: find.byType(AnimatedOpacity),
        ).first;
    expect(tester.widget<AnimatedOpacity>(chromeFinder()).opacity, 1.0);

    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedOpacity>(chromeFinder()).opacity, 0.0);

    final point = tester.getCenter(find.byKey(const Key("big-screen-cover")));
    final move = PointerMoveEvent(pointer: 1, position: point);
    tester.binding.dispatchEvent(
      move,
      tester.hitTestOnBinding(point),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedOpacity>(chromeFinder()).opacity, 1.0);
  });
}
