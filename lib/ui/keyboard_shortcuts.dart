import "package:flutter/material.dart";
import "package:flutter/services.dart";

/// Bridge for keys that AppKit consumes before Flutter sees them: Escape in
/// native full screen and system-defined media keys (Touch Bar / F7-F9).
class SonoraKeyboardBridge {
  static const MethodChannel _channel = MethodChannel("sonora/keys");

  /// Only swallow Escape while focus mode is active; otherwise AppKit must
  /// still be free to exit native full screen.
  static Future<void> setEscapeSuppressed(bool enabled) async {
    try {
      await _channel.invokeMethod<void>(
        "setEscapeSuppressed",
        <String, dynamic>{"enabled": enabled},
      );
    } catch (_) {
      // Desktop builds without the native bridge keep working; the Flutter
      // keyboard handler still handles Escape.
    }
  }
}

/// Global, focus-aware shortcuts for the whole app. HardwareKeyboard handlers
/// see every key event, so text fields and focused buttons are explicitly
/// excluded instead of being allowed to double-activate.
class SonoraShortcuts extends StatefulWidget {
  final Widget child;
  final VoidCallback onTogglePlay;
  final ValueChanged<int> onSkip;
  final VoidCallback onEscape;
  final ValueChanged<int> onVolumeDelta;
  final VoidCallback onMute;

  const SonoraShortcuts({
    super.key,
    required this.child,
    required this.onTogglePlay,
    required this.onSkip,
    required this.onEscape,
    required this.onVolumeDelta,
    required this.onMute,
  });

  @override
  State<SonoraShortcuts> createState() => _SonoraShortcutsState();
}

class _SonoraShortcutsState extends State<SonoraShortcuts> {
  DateTime _lastEscape = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    SonoraKeyboardBridge._channel.setMethodCallHandler(_onNativeCall);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    SonoraKeyboardBridge._channel.setMethodCallHandler(null);
    super.dispose();
  }

  BuildContext? get _focusContext => FocusManager.instance.primaryFocus?.context;

  bool get _isTyping => _focusContext
          ?.findAncestorWidgetOfExactType<EditableText>() !=
      null;

  bool get _isButtonFocused {
    final context = _focusContext;
    if (context == null) return false;
    return context.findAncestorWidgetOfExactType<ButtonStyleButton>() != null ||
        context.findAncestorWidgetOfExactType<IconButton>() != null;
  }

  /// Both AppKit and Flutter may report Escape in some macOS versions. A short
  /// guard makes sure focus mode is not toggled twice in a row.
  void _escape() {
    final now = DateTime.now();
    if (now.difference(_lastEscape).inMilliseconds < 250) return;
    _lastEscape = now;
    widget.onEscape();
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      if (_isTyping) return false;
      _escape();
      return true;
    }
    if (_isTyping) return false;
    if (key == LogicalKeyboardKey.space) {
      if (_isButtonFocused) return false;
      widget.onTogglePlay();
      return true;
    }
    if (key == LogicalKeyboardKey.mediaPlayPause) {
      widget.onTogglePlay();
      return true;
    }
    if (key == LogicalKeyboardKey.mediaTrackNext ||
        key == LogicalKeyboardKey.mediaFastForward) {
      widget.onSkip(1);
      return true;
    }
    if (key == LogicalKeyboardKey.mediaTrackPrevious ||
        key == LogicalKeyboardKey.mediaRewind) {
      widget.onSkip(-1);
      return true;
    }
    if (key == LogicalKeyboardKey.audioVolumeUp) {
      widget.onVolumeDelta(5);
      return true;
    }
    if (key == LogicalKeyboardKey.audioVolumeDown) {
      widget.onVolumeDelta(-5);
      return true;
    }
    return false;
  }

  Future<void> _onNativeCall(MethodCall call) async {
    if (call.method == "escapePressed") {
      _escape();
      return;
    }
    if (call.method != "mediaKey") return;
    final args = call.arguments as Map<dynamic, dynamic>?;
    switch (args?["action"]) {
      case "togglePlay":
        widget.onTogglePlay();
      case "next":
        widget.onSkip(1);
      case "previous":
        widget.onSkip(-1);
      case "volumeUp":
        widget.onVolumeDelta(5);
      case "volumeDown":
        widget.onVolumeDelta(-5);
      case "mute":
        widget.onMute();
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
