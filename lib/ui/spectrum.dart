import "dart:math" as math;
import "dart:typed_data";

import "package:flutter/material.dart";
import "package:flutter/scheduler.dart";

import "../audio/quality.dart";
import "sonora_theme.dart";

/// Live spectrum display for both audio paths.
///
/// Engine packets arrive at 20-60 Hz, which reads as jerky steps if drawn
/// one-to-one. A ticker re-renders at display rate and interpolates every bar
/// towards the latest packet with frame-rate-independent rates, so motion
/// stays fluid whatever the data cadence. Styling follows the listening-room
/// language: amber gradient bars filling the host, and a VU-style peak cap
/// that holds briefly then falls under gravity.
class SpectrumBars extends StatefulWidget {
  const SpectrumBars({
    super.key,
    required this.bars,
    this.height = 52,
    this.barCount = 32,
    this.showScale = false,
    this.showResponseCurve = false,
  });

  final ValueNotifier<List<double>> bars;
  final double height;
  final int barCount;

  /// Frequency ticks and the faint response envelope are only drawn on the
  /// full-screen view; the small player spectrum stays uncluttered.
  final bool showScale;
  final bool showResponseCurve;

  @override
  State<SpectrumBars> createState() => _SpectrumBarsState();
}

class _SpectrumBarsState extends State<SpectrumBars>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  List<double> _target = const <double>[];
  final List<double> _display = <double>[];
  final List<double> _peaks = <double>[];
  final List<double> _peakHold = <double>[];
  final List<double> _peakVelocity = <double>[];
  final ValueNotifier<int> _frame = ValueNotifier<int>(0);
  Duration _last = Duration.zero;

  // Per-second interpolation rates, exponentiated so they hold at any fps.
  static const double _attackRate = 36;
  static const double _releaseRate = 11;

  // Keep the gold tip fused to a rising bar a little longer, then let
  // gravity take over with a speed cap: it separates and eases down
  // instead of stepping at a fixed px/frame.
  static const double _peakHoldTime = 0.34;
  static const double _peakGravity = 2.2;
  static const double _peakMaxSpeed = 0.9;

  @override
  void initState() {
    super.initState();
    widget.bars.addListener(_onBars);
    _target = widget.bars.value;
    _syncSize();
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void didUpdateWidget(SpectrumBars old) {
    super.didUpdateWidget(old);
    if (old.bars != widget.bars) {
      old.bars.removeListener(_onBars);
      widget.bars.addListener(_onBars);
      _target = widget.bars.value;
      _syncSize();
    }
  }

  void _onBars() {
    _target = widget.bars.value;
    _syncSize();
  }

  /// An empty packet means the stream stopped; keep the bar count so the
  /// display decays to the floor smoothly instead of vanishing mid-flight.
  void _syncSize() {
    final n = _target.length;
    if (n == 0 || _display.length == n) return;
    _display
      ..clear()
      ..addAll(List<double>.filled(n, 0));
    _peaks
      ..clear()
      ..addAll(List<double>.filled(n, 0));
    _peakHold
      ..clear()
      ..addAll(List<double>.filled(n, 0));
    _peakVelocity
      ..clear()
      ..addAll(List<double>.filled(n, 0));
  }

  void _onTick(Duration elapsed) {
    final dt = _last == Duration.zero
        ? 1 / 60
        : ((elapsed - _last).inMicroseconds / 1e6).clamp(0.001, 0.1).toDouble();
    _last = elapsed;
    var active = false;
    for (var i = 0; i < _display.length; i++) {
      final t = i < _target.length ? _target[i] : 0.0;
      final d = _display[i];
      final rate = t > d ? _attackRate : _releaseRate;
      final next = d + (t - d) * (1 - math.exp(-rate * dt));
      if (next > 0.001 || _peaks[i] > 0.001) active = true;
      _display[i] = next;
      if (_display[i] >= _peaks[i]) {
        // Bar caught the cap: re-arm it and reset its falling speed.
        _peaks[i] = _display[i];
        _peakHold[i] = _peakHoldTime;
        _peakVelocity[i] = 0;
      } else {
        _peakHold[i] -= dt;
        if (_peakHold[i] <= 0) {
          final v = math.min(
            _peakVelocity[i] + _peakGravity * dt,
            _peakMaxSpeed,
          );
          _peakVelocity[i] = v;
          _peaks[i] = math.max(_display[i], _peaks[i] - v * dt);
        }
      }
    }
    if (active) _frame.value++;
  }

  @override
  void dispose() {
    _ticker.stop();
    _ticker.dispose();
    widget.bars.removeListener(_onBars);
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: ValueListenableBuilder<int>(
        valueListenable: _frame,
        builder: (context, _, __) => CustomPaint(
          painter: _SpectrumPainter(
            display: _display,
            peaks: _peaks,
            showScale: widget.showScale,
            showResponseCurve: widget.showResponseCurve,
          ),
        ),
      ),
    );
  }
}

class _SpectrumPainter extends CustomPainter {
  _SpectrumPainter({
    required this.display,
    required this.peaks,
    this.showScale = false,
    this.showResponseCurve = false,
  });

  final List<double> display;
  final List<double> peaks;
  final bool showScale;
  final bool showResponseCurve;

  static const List<double> _tickFrequencies = <double>[
    100,
    500,
    1000,
    5000,
    10000,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (display.isEmpty) return;
    final count = display.length;
    final slot = size.width / count;
    final gap = slot > 4 ? math.min(2.4, slot * 0.24) : 1.2;
    final barWidth = (slot - gap).clamp(1.5, 16.0);
    final radius = Radius.circular(math.min(barWidth / 2, 2.6));
    final showReflection = size.height >= 140;
    // Ticks take a thin strip at the bottom. On small cards every pixel goes
    // to the bars; on the full-screen host the reflection shares what is left.
    final scaleH = showScale ? 20.0 : 0.0;
    final bodyH = (showReflection ? size.height * 0.88 : size.height) - scaleH;
    const floor = 0.01;
    final capRadius = Radius.circular(math.min(barWidth / 2, 1.2));
    final heights = List<double>.filled(count, 0.0);
    final centers = List<double>.filled(count, 0.0);

    for (var i = 0; i < count; i++) {
      final v = display[i].clamp(0.0, 1.0).toDouble();
      final h = math.max((v * 0.99 + floor) * bodyH, floor * bodyH + 1);
      final x = i * slot + gap / 2;
      heights[i] = h;
      centers[i] = x + barWidth / 2;

      // Amber gradient: dark ember at the base, lamp glow at the top.
      final rect = Rect.fromLTWH(x, bodyH - h, barWidth, h);
      final barPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: <Color>[
            SonoraColors.primaryDark.withValues(alpha: 0.40),
            SonoraColors.primary.withValues(alpha: 0.95),
          ],
        ).createShader(rect);
      canvas.drawRRect(RRect.fromRectAndRadius(rect, radius), barPaint);

      // Peak tip: fused with the amber column while the bar catches it;
      // only once the bar falls away does it become a thin gold line that
      // holds for a beat and then eases down under gravity.
      final p = peaks[i].clamp(0.0, 1.0).toDouble();
      final ph = math.max((p * 0.99 + floor) * bodyH, floor * bodyH + 1);
      if (peakRidesBar(v, p)) {
        final tipRect = Rect.fromLTWH(x, bodyH - h, barWidth, math.min(3.0, h));
        canvas.drawRRect(
          RRect.fromRectAndRadius(tipRect, capRadius),
          Paint()..color = SonoraColors.gold.withValues(alpha: 0.95),
        );
      } else {
        final capRect = Rect.fromLTWH(x, bodyH - ph - 2.5, barWidth, 1.8);
        canvas.drawRRect(
          RRect.fromRectAndRadius(capRect, capRadius),
          Paint()..color = SonoraColors.gold.withValues(alpha: 0.82),
        );
      }

      if (showReflection) {
        final rh = math.min(h * 0.6, size.height - bodyH - scaleH - 4);
        if (rh > 2) {
          final rrect = Rect.fromLTWH(x, bodyH + 4, barWidth, rh);
          final rPaint = Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[
                SonoraColors.primary.withValues(alpha: 0.18),
                SonoraColors.primary.withValues(alpha: 0.0),
              ],
            ).createShader(rrect);
          canvas.drawRRect(RRect.fromRectAndRadius(rrect, radius), rPaint);
        }
      }
    }

    // A quiet envelope over the bar tops reads as a frequency-response
    // contour without competing with the amber bars or the gold peak caps.
    if (showResponseCurve && count >= 2) {
      final curve = Path()..moveTo(centers.first, bodyH - heights.first);
      for (var i = 1; i < count; i++) {
        curve.quadraticBezierTo(
          centers[i - 1],
          bodyH - heights[i - 1],
          (centers[i - 1] + centers[i]) / 2,
          (bodyH - heights[i - 1] + bodyH - heights[i]) / 2,
        );
      }
      curve.lineTo(centers.last, bodyH - heights.last);
      canvas.drawPath(
        curve,
        Paint()
          ..color = SonoraColors.gold.withValues(alpha: 0.32)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1
          ..strokeCap = StrokeCap.round,
      );
    }

    if (showScale) {
      final baseY = size.height - scaleH;
      canvas.drawLine(
        Offset(0, baseY + 0.5),
        Offset(size.width, baseY + 0.5),
        Paint()..color = SonoraColors.line,
      );
      final tickPaint = Paint()
        ..color = SonoraColors.text3
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1;
      final labelPainter = TextPainter(textDirection: TextDirection.ltr);
      for (final frequency in _tickFrequencies) {
        final pos = spectrumPositionForFrequency(frequency, count);
        final x = (pos / count) * size.width;
        canvas.drawLine(
          Offset(x, bodyH + 2),
          Offset(x, bodyH + 6),
          tickPaint..strokeWidth = 1,
        );
        final label = frequency >= 1000
            ? "${frequency.round() ~/ 1000}k"
            : "${frequency.round()}";
        labelPainter.text = TextSpan(
          text: label,
          style: const TextStyle(fontSize: 9, color: SonoraColors.text3),
        );
        labelPainter.layout();
        final left = (x - labelPainter.width / 2)
            .clamp(0.0, size.width - labelPainter.width)
            .toDouble();
        labelPainter.paint(canvas, Offset(left, baseY + 5));
      }
    }
  }

  @override
  bool shouldRepaint(_SpectrumPainter oldDelegate) => true;
}

/// True while the gold peak tip still rides on top of its bar. Once the
/// bar falls below the peak the tip detaches into a thin falling line.
bool peakRidesBar(double display, double peak) => peak <= display + 0.002;

/// Collapse a raw FFT packet into the notifier consumed by [SpectrumBars].
/// Exposed as a top-level helper so it can be tested without a widget.
List<double> spectrumBarsFromFft(Float32List fft, int barCount) =>
    shapeDisplayBars(normalizedFftToBars(fft, barCount));
