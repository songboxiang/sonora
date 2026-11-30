import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Visual language: a listening room. Warm near-black surfaces, one amber
/// accent (the lamp of a hi-fi VU meter), serif display titles, hairline
/// rules. No teal glow, no mint outlines, no glass borders on every card.
class SonoraColors {
  static const background = Color(0xFF0F0E0C);
  static const surface = Color(0xFF161411);
  static const surface2 = Color(0xFF1F1C18);
  static const panel = Color(0xE6171512);
  static const primary = Color(0xFFE3A45A);
  static const primaryDark = Color(0xFF8A5A22);
  static const gold = Color(0xFFEBC780);
  static const text = Color(0xFFF5F0E7);
  static const text2 = Color(0xFFB8AF9F);
  static const text3 = Color(0xFF7D7466);
  static const line = Color(0xFF2B2722);
}

/// Type scale. Nothing in the product goes below 11px; display titles use the
/// macOS system serif so long CJK album names read as editorial, not as a form.
class SonoraType {
  static const String displayFamily = "Songti SC";
  static const TextStyle display = TextStyle(
    fontFamily: displayFamily,
    fontWeight: FontWeight.w600,
    color: SonoraColors.text,
    height: 1.15,
    letterSpacing: -0.2,
  );
  static TextStyle displayOf(double size) => display.copyWith(fontSize: size);
  static const TextStyle wordmark = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w600,
    color: SonoraColors.text,
    letterSpacing: 2.4,
  );
  static const TextStyle section = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w600,
    color: SonoraColors.text3,
    letterSpacing: 1.6,
  );
  static const TextStyle caption = TextStyle(
    fontSize: 11,
    color: SonoraColors.text3,
    letterSpacing: 0.2,
  );
  static const TextStyle meta = TextStyle(fontSize: 12, color: SonoraColors.text2);
  static const TextStyle body = TextStyle(
    fontSize: 13,
    color: SonoraColors.text,
    height: 1.45,
  );
}

/// AppBar leading pushed clear of the macOS traffic lights, which sit in the
/// same corner and otherwise swallow clicks meant for the back button.
Widget sonoraBackLeading() =>
    const Align(alignment: Alignment.centerRight, child: BackButton());

ThemeData sonoraTheme() {
  final scheme = ColorScheme.dark(
    primary: SonoraColors.primary,
    onPrimary: SonoraColors.background,
    secondary: SonoraColors.gold,
    surface: SonoraColors.surface,
    onSurface: SonoraColors.text,
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: SonoraColors.background,
    cardColor: SonoraColors.surface,
    canvasColor: SonoraColors.background,
    primaryColor: SonoraColors.primary,
    hintColor: SonoraColors.text3,
    dividerColor: SonoraColors.line,
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: const AppBarTheme(
      backgroundColor: SonoraColors.background,
      foregroundColor: SonoraColors.text,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    tabBarTheme: const TabBarThemeData(
      labelColor: SonoraColors.primary,
      unselectedLabelColor: SonoraColors.text3,
      indicatorColor: SonoraColors.primary,
      dividerColor: SonoraColors.line,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: SonoraColors.surface2,
      selectedColor: SonoraColors.primary,
      disabledColor: SonoraColors.surface2,
      labelStyle: const TextStyle(color: SonoraColors.text2, fontSize: 12),
      secondaryLabelStyle: TextStyle(
        color: SonoraColors.background,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      side: BorderSide.none,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: SonoraColors.surface2,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: SonoraColors.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: SonoraColors.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: SonoraColors.primary, width: 1.2),
      ),
    ),
    textTheme: const TextTheme(
      bodyMedium: TextStyle(color: SonoraColors.text),
      bodySmall: TextStyle(color: SonoraColors.text2),
      titleMedium: TextStyle(color: SonoraColors.text),
      titleLarge: TextStyle(color: SonoraColors.text),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: SonoraColors.primary,
      inactiveTrackColor: SonoraColors.line,
      thumbColor: SonoraColors.primary,
      thumbShape: const RoundSliderThumbShape(
        enabledThumbRadius: 5,
        elevation: 0,
        pressedElevation: 0,
      ),
      trackHeight: 3,
      overlayColor: const Color(0x26E3A45A),
      valueIndicatorColor: SonoraColors.primaryDark,
    ),
  );
}

/// Blurred album art behind the player. The blur is isolated in a
/// RepaintBoundary: status polling rebuilds the player several times a second
/// but must not re-run the 70px blur each time.
class SonoraBackdrop extends StatelessWidget {
  final ImageProvider? cover;
  const SonoraBackdrop({super.key, this.cover});

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: IgnorePointer(
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            if (cover != null)
              ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 80, sigmaY: 80),
                child: Image(
                  image: cover!,
                  fit: BoxFit.cover,
                  width: double.infinity,
                  height: double.infinity,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[Color(0xC80F0E0C), Color(0xF20F0E0C)],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A quiet surface: warm dark fill, a white hairline and a soft floor shadow.
class SonoraGlassPanel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  const SonoraGlassPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(12),
    this.radius = 16,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: SonoraColors.panel,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: const Color(0x14FFFFFF), width: 0.8),
        boxShadow: const <BoxShadow>[
          BoxShadow(color: Color(0x40000000), blurRadius: 24, offset: Offset(0, 10)),
        ],
      ),
      child: child,
    );
  }
}

/// Album tile: the cover is the card. No box around it — just a deep shadow
/// that lifts on hover, the title underneath in two lines, artist in muted
/// grey. Hovering reveals a small play affordance in the corner.
class SonoraAlbumCard extends StatefulWidget {
  final String title;
  final String subtitle;
  final ImageProvider? cover;
  final bool selected;
  final VoidCallback onTap;
  const SonoraAlbumCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.cover,
    required this.selected,
    required this.onTap,
  });

  @override
  State<SonoraAlbumCard> createState() => _SonoraAlbumCardState();
}

class _SonoraAlbumCardState extends State<SonoraAlbumCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cover = widget.cover;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _hover ? 1.015 : 1.0,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: Color(_hover ? 0x73000000 : 0x4D000000),
                        blurRadius: _hover ? 26 : 14,
                        offset: Offset(0, _hover ? 10 : 6),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Stack(
                      fit: StackFit.expand,
                      children: <Widget>[
                        const ColoredBox(color: SonoraColors.surface2),
                        if (cover != null)
                          Image(
                            image: cover,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            errorBuilder: (_, __, ___) => const Icon(
                              Icons.album,
                              color: SonoraColors.text3,
                              size: 36,
                            ),
                          )
                        else
                          const Icon(Icons.album, color: SonoraColors.text3, size: 36),
                        if (widget.selected)
                          DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: SonoraColors.primary,
                                width: 2,
                              ),
                            ),
                          ),
                        if (_hover)
                          Positioned(
                            right: 10,
                            bottom: 10,
                            child: AnimatedOpacity(
                              opacity: _hover ? 1 : 0,
                              duration: const Duration(milliseconds: 160),
                              child: const CircleAvatar(
                                radius: 18,
                                backgroundColor: SonoraColors.primary,
                                child: Icon(
                                  Icons.play_arrow,
                                  size: 20,
                                  color: SonoraColors.background,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                widget.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  height: 1.3,
                  color: SonoraColors.text,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                widget.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: SonoraColors.text2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Round transport button. The prominent control is the only filled amber
/// element on screen; the others are near-invisible until hovered.
class SonoraRoundButton extends StatefulWidget {
  final IconData icon;
  final String? tooltip;
  final VoidCallback? onPressed;
  final bool prominent;
  final double size;
  const SonoraRoundButton({
    super.key,
    required this.icon,
    this.tooltip,
    this.onPressed,
    this.prominent = false,
    this.size = 46,
  });

  @override
  State<SonoraRoundButton> createState() => _SonoraRoundButtonState();
}

class _SonoraRoundButtonState extends State<SonoraRoundButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final prominent = widget.prominent;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedScale(
        scale: _hover && widget.onPressed != null ? 1.06 : 1.0,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        child: Tooltip(
          message: widget.tooltip ?? "",
          child: Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: prominent
                  ? SonoraColors.primary
                  : Color(_hover ? 0x24FFFFFF : 0x14FFFFFF),
              border: prominent
                  ? Border.all(color: const Color(0x33FFFFFF), width: 0.8)
                  : null,
              boxShadow: prominent
                  ? <BoxShadow>[
                      BoxShadow(
                        color: Color(_hover ? 0x59E3A45A : 0x40E3A45A),
                        blurRadius: _hover ? 26 : 20,
                        spreadRadius: 1,
                      ),
                    ]
                  : const <BoxShadow>[
                      BoxShadow(color: Color(0x26000000), blurRadius: 10),
                    ],
            ),
            child: IconButton(
              icon: Icon(
                widget.icon,
                color: prominent ? SonoraColors.background : SonoraColors.text,
              ),
              iconSize: prominent ? widget.size * 0.52 : widget.size * 0.46,
              onPressed: widget.onPressed,
            ),
          ),
        ),
      ),
    );
  }
}
