// 全局快捷键：空格、Escape 与 macOS 媒体键的行为回归。
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:sonora/ui/keyboard_shortcuts.dart";

class _Harness extends StatelessWidget {
  final List<String> log;
  final bool withTextField;
  const _Harness({required this.log, this.withTextField = false});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: SonoraShortcuts(
        onTogglePlay: () => log.add("play"),
        onSkip: (delta) => log.add("skip:$delta"),
        onEscape: () => log.add("escape"),
        onVolumeDelta: (delta) => log.add("volume:$delta"),
        onMute: () => log.add("mute"),
        child: Scaffold(
          body: withTextField
              ? const Center(child: TextField(autofocus: true))
              : const Center(child: Text("stage")),
        ),
      ),
    );
  }
}

void main() {
  Future<void> pumpHarness(
    WidgetTester tester, {
    required List<String> log,
    bool withTextField = false,
  }) async {
    await tester.pumpWidget(_Harness(log: log, withTextField: withTextField));
    await tester.pumpAndSettle();
  }

  Future<void> sendNative(
    WidgetTester tester,
    String method, [
    Map<String, dynamic>? args,
  ]) async {
    final message = StandardMethodCodec().encodeMethodCall(
      MethodCall(method, args),
    );
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      "sonora/keys",
      message,
      (_) {},
    );
    await tester.pump();
  }

  testWidgets("空格切换播放，输入框内不劫持", (tester) async {
    final log = <String>[];
    await pumpHarness(tester, log: log);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(log, <String>["play"]);

    final typingLog = <String>[];
    await pumpHarness(tester, log: typingLog, withTextField: true);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(typingLog, isEmpty);
  });

  testWidgets("媒体键映射到播放控制与音量", (tester) async {
    final log = <String>[];
    await pumpHarness(tester, log: log);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaTrackNext);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaTrackPrevious);
    await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
    await tester.pump();
    expect(
      log,
      <String>["play", "skip:1", "skip:-1", "volume:5"],
    );
  });

  testWidgets("Escape 只回调一次（原生与 Flutter 双通道去重）", (tester) async {
    final log = <String>[];
    await pumpHarness(tester, log: log);
    await sendNative(tester, "escapePressed");
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(log, <String>["escape"]);
  });

  testWidgets("原生媒体键事件通过桥接触发控制", (tester) async {
    final log = <String>[];
    await pumpHarness(tester, log: log);
    await sendNative(tester, "mediaKey", <String, dynamic>{"action": "next"});
    await sendNative(tester, "mediaKey", <String, dynamic>{"action": "mute"});
    await sendNative(
      tester,
      "mediaKey",
      <String, dynamic>{"action": "volumeDown"},
    );
    expect(log, <String>["skip:1", "mute", "volume:-5"]);
  });
}
