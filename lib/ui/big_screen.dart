import "dart:async";

import "package:flutter/material.dart";
import "package:flutter/services.dart";

import "../core/lyrics.dart";
import "../core/l10n.dart";

import "sonora_theme.dart";

/// lyric rows use a fixed extent so the active line can be centred without
/// measuring every row during status polling.
const double bigScreenLyricExtent = 58;

class BigScreenLyric {
  final String text;
  final int timeMs;
  const BigScreenLyric({required this.text, required this.timeMs});
}

class BigScreenToggle {
  final IconData icon;
  final String tooltip;
  final bool active;
  final VoidCallback onTap;
  const BigScreenToggle({
    required this.icon,
    required this.tooltip,
    required this.active,
    required this.onTap,
  });
}

class BigScreenPanel {
  final String label;
  final Widget child;
  const BigScreenPanel({required this.label, required this.child});
}

/// A dedicated, music-first full screen experience: ambient cover canvas,
/// oversized artwork and typography, a focused lyric roll and a glass control
/// dock. This is intentionally not the regular player page in full screen.
class BigScreenScaffold extends StatefulWidget {
  final ImageProvider? cover;
  final String title;
  final String artist;
  final String album;
  final String quality;
  final List<BigScreenLyric> lyrics;
  final int activeLyricIndex;
  final bool lyricsVisible;
  final Widget? lyricTools;
  final ScrollController lyricController;
  final bool playing;
  final Widget transport;
  final Widget compactTransport;
  final Widget? immersiveTransport;
  final Widget progress;
  final String positionText;
  final String durationText;
  final Widget volumeControls;
  final Widget modeBar;
  final List<BigScreenToggle> toggles;
  final List<BigScreenPanel> panels;
  /// Focus mode lives in the host state so global shortcuts (Esc) can exit it.
  final ValueNotifier<bool> focusMode;
  final ValueChanged<bool> onFocusModeChanged;
  final VoidCallback onExit;

  const BigScreenScaffold({
    super.key,
    required this.cover,
    required this.title,
    required this.artist,
    required this.album,
    required this.quality,
    required this.lyrics,
    required this.activeLyricIndex,
    required this.lyricsVisible,
    this.lyricTools,
    required this.lyricController,
    required this.playing,
    required this.transport,
    required this.compactTransport,
    this.immersiveTransport,
    required this.progress,
    required this.positionText,
    required this.durationText,
    required this.volumeControls,
    required this.modeBar,
    required this.toggles,
    required this.panels,
    required this.focusMode,
    required this.onFocusModeChanged,
    required this.onExit,
  });

  @override
  State<BigScreenScaffold> createState() => _BigScreenScaffoldState();
}

class _BigScreenScaffoldState extends State<BigScreenScaffold>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;
  bool _dockExpanded = false;

  /// Peripheral chrome fades out after a few seconds of inactivity and comes
  /// back as soon as the pointer moves, like a video player's overlay.
  final ValueNotifier<bool> _chromeVisible = ValueNotifier<bool>(true);
  Timer? _idleTimer;
  static const Duration _idleDelay = Duration(seconds: 5);
  static const Duration _fadeIn = Duration(milliseconds: 150);
  static const Duration _fadeOut = Duration(milliseconds: 300);

  bool _onKeyEvent(KeyEvent event) {
    if (event is KeyDownEvent || event is KeyRepeatEvent) _wakeChrome();
    // Return false so text fields and shortcuts still receive the key.
    return false;
  }

  void _armIdleTimer() {
    _idleTimer?.cancel();
    _idleTimer = Timer(_idleDelay, () {
      if (mounted && _chromeVisible.value) _chromeVisible.value = false;
    });
  }

  void _wakeChrome() {
    if (!_chromeVisible.value) _chromeVisible.value = true;
    _armIdleTimer();
  }

  Widget _autoChrome(Widget child) {
    return ValueListenableBuilder<bool>(
      valueListenable: _chromeVisible,
      builder: (context, visible, _) => AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: visible ? _fadeIn : _fadeOut,
        child: IgnorePointer(ignoring: !visible, child: child),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 850),
    );
    if (widget.playing) _pulse.repeat(reverse: true);
    HardwareKeyboard.instance.addHandler(_onKeyEvent);
    _armIdleTimer();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActive());
  }

  @override
  void didUpdateWidget(covariant BigScreenScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playing != oldWidget.playing) {
      if (widget.playing && !_pulse.isAnimating) {
        _pulse.repeat(reverse: true);
      } else if (!widget.playing) {
        _pulse.stop();
        _pulse.value = 0.5;
      }
    }
    if ((widget.activeLyricIndex != oldWidget.activeLyricIndex ||
            widget.lyrics.length != oldWidget.lyrics.length ||
            widget.lyricsVisible != oldWidget.lyricsVisible) &&
        widget.lyrics.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActive());
    }
  }

  void _scrollToActive() {
    final controller = widget.lyricController;
    if (!controller.hasClients || widget.activeLyricIndex < 0) return;
    final offset = lyricCenteredOffset(
      widget.activeLyricIndex,
      bigScreenLyricExtent,
      controller.position.viewportDimension,
      controller.position.maxScrollExtent,
    );
    if ((controller.offset - offset).abs() < 0.5) return;
    controller.animateTo(
      offset,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    HardwareKeyboard.instance.removeHandler(_onKeyEvent);
    _chromeVisible.dispose();
    _pulse.dispose();
    super.dispose();
  }

  bool get _focus => widget.focusMode.value;

  void _setFocus(bool value) => widget.onFocusModeChanged(value);

  @override
  Widget build(BuildContext context) {
    return Listener(
      // Respond anywhere inside the stage, including gaps without children.
      behavior: HitTestBehavior.translucent,
      onPointerMove: (_) => _wakeChrome(),
      onPointerHover: (_) => _wakeChrome(),
      onPointerDown: (_) => _wakeChrome(),
      onPointerUp: (_) => _wakeChrome(),
      onPointerSignal: (_) => _wakeChrome(),
      child: ValueListenableBuilder<bool>(
      valueListenable: widget.focusMode,
      builder: (context, focus, _) {
        return Stack(
          children: <Widget>[
            SonoraBackdrop(cover: widget.cover),
            if (focus)
              _focusAtmosphere()
            else
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment(0, -0.18),
                    radius: 0.95,
                    colors: <Color>[Color(0x000F0E0C), Color(0xB00F0E0C)],
                  ),
                ),
              ),
            SafeArea(
              child: LayoutBuilder(
                builder: (context, box) {
                  final width = box.maxWidth;
                  final height = box.maxHeight;
                  if (focus) return _focusStage(width, height);
                  final wide = width >= 980 && height >= 560;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      _autoChrome(_topBar()),
                      Expanded(
                        child: wide
                            ? _wideStage(width, height)
                            : _compactStage(width, height),
                      ),
                      _autoChrome(_dock(full: width >= 1180)),
                    ],
                  );
                },
              ),
            ),
          ],
        );
      },
    ),
    );
  }

  /// A deeper, warmer canvas than the regular stage: this is a listening room,
  /// not the player page with pieces hidden. Repaint-isolated because playback
  /// polling rebuilds the scaffold several times a second.
  Widget _focusAtmosphere() {
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0.32, -0.12),
                radius: 1.05,
                colors: <Color>[Color(0x008A5A22), Color(0xE8061014)],
              ),
            ),
          ),
          const Positioned(
            left: -150,
            top: -130,
            width: 540,
            height: 540,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: <Color>[Color(0x2AE3A45A), Color(0x000F0E0C)],
                ),
              ),
            ),
          ),
          const Positioned(
            right: -190,
            bottom: -190,
            width: 580,
            height: 580,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: <Color>[Color(0x1EEBC780), Color(0x000F0E0C)],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _focusCover(double side) {
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, child) {
        final glow = Color.lerp(
          const Color(0x2AE3A45A),
          const Color(0x9AE3A45A),
          widget.playing ? 0.25 + _pulse.value * 0.45 : 0.2,
        )!;
        return Container(
          width: side + 80,
          height: side + 80,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: <Color>[glow, const Color(0x000F0E0C)],
            ),
          ),
          child: child,
        );
      },
      child: GestureDetector(
        key: const Key("big-screen-cover"),
        onTap: () => _setFocus(false),
        child: Container(
          width: side,
          height: side,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0x6EE3A45A), width: 1),
            boxShadow: const <BoxShadow>[
              BoxShadow(
                color: Color(0xBB000000),
                blurRadius: 70,
                offset: Offset(0, 26),
              ),
            ],
          ),
          child: widget.cover == null
              ? Icon(Icons.album, size: side * 0.4, color: SonoraColors.text3)
              : Image(
                  image: widget.cover!,
                  width: side,
                  height: side,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Icon(
                    Icons.album,
                    size: side * 0.4,
                    color: SonoraColors.text3,
                  ),
                ),
        ),
      ),
    );
  }

  Widget _focusStage(double width, double height) {
    return width >= 980 && height >= 560
        ? _focusWide(width, height)
        : _focusCompact(width, height);
  }

  Widget _focusExit() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const Text(
          "ESC 退出专注",
          style: TextStyle(
            fontSize: 11,
            letterSpacing: 1.4,
            color: SonoraColors.text3,
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          key: const Key("focus-exit"),
          icon: const Icon(Icons.close, size: 18, color: SonoraColors.text2),
          tooltip: tr("退出专注模式"),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 36, height: 36),
          onPressed: () => _setFocus(false),
        ),
      ],
    );
  }

  /// Editorial composition: artwork anchors the left, the title sits clear of
  /// its edge, and a vertical rail gives the room a distinct silhouette. This
  /// deliberately shares no layout with the regular player stage.
  Widget _focusWide(double width, double height) {
    final side = (height * 0.60).clamp(280.0, 520.0);
    final left = (width * 0.07).clamp(40.0, 120.0);
    final top = ((height - side) / 2 - 12).clamp(44.0, 160.0);
    // _focusCover centers the artwork inside a side+80 glow box, so the
    // visible cover spans [left + 40, left + 40 + side]. Keep all text to the
    // right of that edge with a fixed gutter; never overlap the artwork.
    final textLeft = left + side + 88.0;
    final title = widget.title.isEmpty ? "未播放" : widget.title;
    final active = widget.activeLyricIndex;
    final hasLyric = widget.lyricsVisible &&
        widget.lyrics.isNotEmpty &&
        active >= 0 &&
        active < widget.lyrics.length;
    return Stack(
      key: const Key("focus-stage"),
      fit: StackFit.expand,
      children: <Widget>[
        Positioned(left: left, top: top, child: _focusCover(side)),
        Positioned(
          left: textLeft,
          top: top + side * 0.26,
          width: (width - textLeft - 120).clamp(280.0, 760.0),
          child: IgnorePointer(
            ignoring: true,
            child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Text(
                "FOCUS SESSION",
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 4,
                  color: SonoraColors.primary,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 64,
                  fontWeight: FontWeight.w800,
                  height: 0.98,
                  letterSpacing: -2.4,
                  color: Colors.white,
                  shadows: const <Shadow>[
                    Shadow(
                      color: Color(0xBB000000),
                      blurRadius: 24,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text(
                <String>[
                  widget.artist,
                  widget.album,
                ].where((value) => value.trim().isNotEmpty).join("  ·  "),
                style: const TextStyle(
                  fontSize: 16,
                  letterSpacing: 1,
                  height: 1.4,
                  color: SonoraColors.text2,
                ),
              ),
              const SizedBox(height: 32),
              if (hasLyric)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Container(
                      width: 2,
                      height: 58,
                      color: SonoraColors.primary,
                    ),
                    const SizedBox(width: 16),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 620),
                      child: Text(
                        widget.lyrics[active].text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 22,
                          height: 1.5,
                          letterSpacing: 0.4,
                          color: SonoraColors.primary,
                        ),
                      ),
                    ),
                  ],
                )
              else if (widget.quality.isNotEmpty)
                Text(
                  widget.quality,
                  style: const TextStyle(
                    fontSize: 11,
                    letterSpacing: 1.8,
                    color: SonoraColors.gold,
                  ),
                ),
            ],
          ),
          ),
        ),
        Positioned(
          left: left,
          top: 22,
          child: Row(
            children: <Widget>[
              if (widget.playing)
                _NowPlayingPulse(animation: _pulse)
              else
                const SizedBox(width: 20),
              const SizedBox(width: 12),
              const Text(
                "NOW FOCUSING",
                style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 3.2,
                  color: SonoraColors.primary,
                ),
              ),
            ],
          ),
        ),
        Positioned(top: 16, right: 28, child: _focusExit()),
        Positioned(
          right: 26,
          top: 110,
          bottom: 130,
          child: IgnorePointer(
            child: RotatedBox(
              quarterTurns: 1,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: const <Widget>[
                  Text(
                    "SONORA  /  FOCUS SESSION",
                    style: TextStyle(
                      fontSize: 11,
                      letterSpacing: 5,
                      color: SonoraColors.text3,
                    ),
                  ),
                  SizedBox(width: 16),
                  SizedBox(
                    width: 90,
                    height: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: Color(0x33E3A45A)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          left: left,
          right: 52,
          bottom: 28,
          child: RepaintBoundary(
            child: Container(
              padding: const EdgeInsets.only(top: 14),
              decoration: const BoxDecoration(
                border: Border(
                  top: BorderSide(color: Color(0x3AE3A45A), width: 0.8),
                ),
              ),
              child: Row(
                children: <Widget>[
                  Text(
                    widget.positionText,
                    style: const TextStyle(
                      fontSize: 11,
                      color: SonoraColors.text2,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: widget.progress),
                  const SizedBox(width: 12),
                  Text(
                    widget.durationText,
                    style: const TextStyle(
                      fontSize: 11,
                      color: SonoraColors.text2,
                    ),
                  ),
                  const SizedBox(width: 24),
                  widget.immersiveTransport ?? widget.compactTransport,
                ],
              ),
            ),
          ),
        ),
        const Positioned(
          left: 40,
          bottom: 8,
          child: Text(
            "轻触封面或按 ESC 返回",
            style: TextStyle(
              fontSize: 11,
              letterSpacing: 1.4,
              color: SonoraColors.text3,
            ),
          ),
        ),
      ],
    );
  }

  Widget _focusCompact(double width, double height) {
    final side = (width * 0.58).clamp(180.0, 300.0);
    final active = widget.activeLyricIndex;
    final hasLyric = widget.lyricsVisible &&
        widget.lyrics.isNotEmpty &&
        active >= 0 &&
        active < widget.lyrics.length;
    return Stack(
      key: const Key("focus-stage"),
      fit: StackFit.expand,
      children: <Widget>[
        Positioned(
          top: 12,
          left: 20,
          right: 20,
          child: Row(
            children: <Widget>[
              const Text(
                "FOCUS SESSION",
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 3.4,
                  color: SonoraColors.primary,
                ),
              ),
              const Spacer(),
              _focusExit(),
            ],
          ),
        ),
        Align(
          alignment: Alignment.center,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 64, 24, 160),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                _focusCover(side),
                const SizedBox(height: 22),
                Text(
                  widget.title.isEmpty ? "未播放" : widget.title,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 34,
                    fontWeight: FontWeight.w800,
                    height: 1.05,
                    letterSpacing: -1.2,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  <String>[
                    widget.artist,
                    widget.album,
                  ].where((value) => value.trim().isNotEmpty).join("  ·  "),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13,
                    letterSpacing: 0.6,
                    color: SonoraColors.text2,
                  ),
                ),
                const SizedBox(height: 20),
                if (hasLyric)
                  Text(
                    widget.lyrics[active].text,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 18,
                      height: 1.5,
                      color: SonoraColors.primary,
                    ),
                  ),
              ],
            ),
          ),
        ),
        Positioned(
          left: 24,
          right: 24,
          bottom: 20,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Text(
                    widget.positionText,
                    style: const TextStyle(fontSize: 11, color: SonoraColors.text2),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: widget.progress),
                  const SizedBox(width: 10),
                  Text(
                    widget.durationText,
                    style: const TextStyle(fontSize: 11, color: SonoraColors.text2),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              widget.immersiveTransport ?? widget.compactTransport,
              const SizedBox(height: 8),
              const Text(
                "轻触封面或按 ESC 返回",
                style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 1.4,
                  color: SonoraColors.text3,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _topBar() {
    return Padding(
      key: const Key("big-screen-topbar"),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      child: Row(
        children: <Widget>[
          if (widget.playing)
            _NowPlayingPulse(animation: _pulse)
          else
            const SizedBox(width: 20),
          const SizedBox(width: 10),
          const Text(
            "SONORA",
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              letterSpacing: 5,
              color: SonoraColors.primary,
            ),
          ),
          const SizedBox(width: 12),
          const Text(
            "NOW PLAYING",
            style: TextStyle(
              fontSize: 11,
              letterSpacing: 2.4,
              color: SonoraColors.text3,
            ),
          ),
          const Spacer(),
          for (final toggle in widget.toggles) _topIcon(toggle),
          const SizedBox(width: 8),
          _topIcon(
            BigScreenToggle(
              icon: Icons.tune,
              tooltip: _dockExpanded ? "收起控制" : "展开控制",
              active: _dockExpanded,
              onTap: () => setState(() => _dockExpanded = !_dockExpanded),
            ),
          ),
          const SizedBox(width: 6),
          _topIcon(
            BigScreenToggle(
              icon: _focus ? Icons.visibility : Icons.visibility_off,
              tooltip: _focus ? "退出专注模式" : "专注模式",
              active: _focus,
              onTap: () => _setFocus(!_focus),
            ),
          ),
          const SizedBox(width: 6),
          _topIcon(
            BigScreenToggle(
              icon: Icons.close_fullscreen,
              tooltip: tr("退出大屏"),
              active: false,
              onTap: widget.onExit,
            ),
          ),
        ],
      ),
    );
  }

  Widget _topIcon(BigScreenToggle toggle) {
    return Tooltip(
      message: toggle.tooltip,
      child: IconButton(
        icon: Icon(
          toggle.icon,
          size: 19,
          color: toggle.active ? SonoraColors.primary : SonoraColors.text2,
        ),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 36, height: 36),
        onPressed: toggle.onTap,
      ),
    );
  }

  Widget _wideStage(double width, double height) {
    final side = (width * 0.30 < height * 0.48
            ? width * 0.30
            : height * 0.48)
        .clamp(250.0, 520.0);
    final rightWidth = (width * 0.31).clamp(340.0, 540.0);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                child: _hero(side, compact: false),
              ),
            ),
          ),
          const SizedBox(width: 28),
          SizedBox(
            width: rightWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Expanded(child: _lyrics()),
                if (widget.panels.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  _autoChrome(_panels()),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _compactStage(double width, double height) {
    final side =
        (width * 0.24 < height * 0.28 ? width * 0.24 : height * 0.28)
            .clamp(130.0, 260.0);
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _hero(side, compact: true),
          const SizedBox(height: 16),
          SizedBox(height: (height * 0.3).clamp(150.0, 260.0), child: _lyrics()),
          if (widget.panels.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            _autoChrome(SizedBox(height: 150, child: _panels())),
          ],
        ],
      ),
    );
  }

  Widget _hero(double side, {required bool compact}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        if (!compact)
          const Text(
            "正在播放",
            style: TextStyle(
              fontSize: 12,
              letterSpacing: 6,
              color: SonoraColors.text3,
            ),
          ),
        if (!compact) const SizedBox(height: 18),
        GestureDetector(
          key: const Key("big-screen-cover"),
          onTap: () => _setFocus(!_focus),
          child: Container(
            width: side,
            height: side,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(compact ? 18 : 28),
              border: Border.all(color: const Color(0x3DE3A45A), width: 1),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: const Color(0x66E3A45A),
                  blurRadius: compact ? 50 : 90,
                  spreadRadius: compact ? 2 : 8,
                ),
                const BoxShadow(
                  color: Color(0xAA000000),
                  blurRadius: 44,
                  offset: Offset(0, 18),
                ),
              ],
            ),
            child: widget.cover == null
                ? Icon(
                    Icons.album,
                    size: side * 0.4,
                    color: SonoraColors.text3,
                  )
                : Image(
                    image: widget.cover!,
                    width: side,
                    height: side,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Icon(
                      Icons.album,
                      size: side * 0.4,
                      color: SonoraColors.text3,
                    ),
                  ),
          ),
        ),
        SizedBox(height: compact ? 16 : 30),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: compact ? 420 : 720),
          child: Text(
            widget.title.isEmpty ? "未播放" : widget.title,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: compact ? 25 : 42,
              fontWeight: FontWeight.w700,
              height: 1.12,
              letterSpacing: -0.6,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(height: 10),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Text(
            <String>[
              widget.artist,
              widget.album,
            ].where((value) => value.trim().isNotEmpty).join("  ·  "),
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: compact ? 13 : 16,
              letterSpacing: 0.3,
              height: 1.4,
              color: SonoraColors.text2,
            ),
          ),
        ),
        if (widget.quality.isNotEmpty) ...<Widget>[
          const SizedBox(height: 16),
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0x1AE3A45A),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0x55E3A45A)),
            ),
            child: Text(
              widget.quality,
              style: const TextStyle(
                fontSize: 11,
                letterSpacing: 0.6,
                color: SonoraColors.primary,
              ),
            ),
          ),
        ],
        if (!compact) const SizedBox(height: 20),
      ],
    );
  }

  Widget _lyrics() {
    final body = widget.lyricsVisible && widget.lyrics.isNotEmpty
        ? ListView.builder(
            controller: widget.lyricController,
            itemExtent: bigScreenLyricExtent,
            padding: const EdgeInsets.symmetric(vertical: 12),
            itemCount: widget.lyrics.length,
            itemBuilder: (context, index) {
              final active = index == widget.activeLyricIndex;
              final future = index > widget.activeLyricIndex;
              return SizedBox(
                height: bigScreenLyricExtent,
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 3,
                      height: active ? 28 : 0,
                      decoration: BoxDecoration(
                        color: SonoraColors.primary,
                        borderRadius: BorderRadius.circular(2),
                        boxShadow: active
                            ? const <BoxShadow>[
                                BoxShadow(
                                  color: Color(0x99E3A45A),
                                  blurRadius: 10,
                                ),
                              ]
                            : const <BoxShadow>[],
                      ),
                    ),
                    SizedBox(width: active ? 12 : 15),
                    Expanded(
                      child: Text(
                        widget.lyrics[index].text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: active ? 22 : 17,
                          height: 1.2,
                          fontWeight:
                              active ? FontWeight.w700 : FontWeight.normal,
                          color: active
                              ? SonoraColors.primary
                              : future
                                  ? SonoraColors.text3
                                  : SonoraColors.text2,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          )
        : Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  widget.lyricsVisible ? Icons.music_note : Icons.lyrics,
                  size: 32,
                  color: SonoraColors.text3,
                ),
                const SizedBox(height: 10),
                Text(
                  widget.lyricsVisible ? "纯音乐 / 暂无歌词" : "歌词已隐藏",
                  style: const TextStyle(
                    fontSize: 13,
                    color: SonoraColors.text3,
                  ),
                ),
              ],
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _autoChrome(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Text(
                    "歌词",
                    style: TextStyle(
                      fontSize: 12,
                      letterSpacing: 3.4,
                      color: SonoraColors.text2,
                    ),
                  ),
                  const Spacer(),
                  if (widget.lyricsVisible && widget.lyrics.isNotEmpty)
                    const Text(
                      "LIVE",
                      style: TextStyle(
                        fontSize: 11,
                        letterSpacing: 2.4,
                        fontWeight: FontWeight.w700,
                        color: SonoraColors.gold,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (widget.lyricTools != null) ...<Widget>[
                widget.lyricTools!,
                const SizedBox(height: 6),
              ],
            ],
          ),
        ),
        // Lyrics sit directly on the ambient backdrop: no card frame.
        Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: body)),
      ],
    );
  }

  Widget _panels() {
    return SizedBox(
      height: 190,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: widget.panels
            .map((panel) => Expanded(child: _panelCard(panel)))
            .toList(growable: false),
      ),
    );
  }

  Widget _panelCard(BigScreenPanel panel) {
    return SonoraGlassPanel(
      radius: 18,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            panel.label,
            style: const TextStyle(
              fontSize: 11,
              letterSpacing: 2.6,
              color: SonoraColors.primary,
            ),
          ),
          const Divider(color: SonoraColors.line, height: 12),
          Expanded(child: panel.child),
        ],
      ),
    );
  }

  Widget _dock({required bool full}) {
    if (!_dockExpanded) {
      return Padding(
        key: const Key("big-screen-dock"),
        padding: EdgeInsets.fromLTRB(full ? 28 : 14, 0, full ? 28 : 14, 14),
        child: RepaintBoundary(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 2),
            decoration: BoxDecoration(
              color: const Color(0xB3161411),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0x22FFFFFF)),
              boxShadow: const <BoxShadow>[
                BoxShadow(
                  color: Color(0x55000000),
                  blurRadius: 20,
                  offset: Offset(0, 6),
                ),
              ],
            ),
            child: Row(
              children: <Widget>[
                Expanded(child: widget.progress),
                const SizedBox(width: 8),
                widget.compactTransport,
              ],
            ),
          ),
        ),
      );
    }
    return Padding(
      key: const Key("big-screen-dock"),
      padding: EdgeInsets.fromLTRB(full ? 28 : 14, 0, full ? 28 : 14, 16),
      child: RepaintBoundary(
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: full ? 24 : 14,
            vertical: 10,
          ),
          decoration: BoxDecoration(
            color: const Color(0xC4161411),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: const Color(0x33FFFFFF)),
            boxShadow: const <BoxShadow>[
              BoxShadow(
                color: Color(0x66000000),
                blurRadius: 30,
                offset: Offset(0, 10),
              ),
            ],
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    widget.progress,
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        children: <Widget>[
                          Text(
                            widget.positionText,
                            style: const TextStyle(
                              fontSize: 11,
                              color: SonoraColors.text2,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            widget.durationText,
                            style: const TextStyle(
                              fontSize: 11,
                              color: SonoraColors.text2,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 20),
              widget.transport,
              if (full) ...<Widget>[
                const SizedBox(width: 20),
                SizedBox(width: 150, child: widget.volumeControls),
                const SizedBox(width: 10),
                widget.modeBar,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _NowPlayingPulse extends AnimatedWidget {
  const _NowPlayingPulse({required Animation<double> animation})
      : super(listenable: animation);

  @override
  Widget build(BuildContext context) {
    final value = (listenable as Animation<double>).value;
    return SizedBox(
      width: 20,
      height: 16,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          _bar(5 + value * 10),
          _bar(14 - value * 8),
          _bar(7 + value * 7),
        ],
      ),
    );
  }

  Widget _bar(double height) => Container(
        width: 3,
        height: height,
        decoration: BoxDecoration(
          color: SonoraColors.primary,
          borderRadius: BorderRadius.circular(2),
        ),
      );
}
