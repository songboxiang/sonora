import "dart:typed_data";

import "package:flutter/material.dart";

import "../audio/quality.dart";
import "sonora_theme.dart";

/// Lightweight FFT bar display. Bar values arrive via a notifier so a
/// 60 Hz audio stream never rebuilds the player tree: only this leaf repaints.
class SpectrumBars extends StatelessWidget {
  const SpectrumBars({
    super.key,
    required this.bars,
    this.height = 52,
    this.barCount = 32,
  });

  final ValueNotifier<List<double>> bars;
  final double height;
  final int barCount;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<double>>(
      valueListenable: bars,
      builder: (context, values, _) => SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(
          painter: _SpectrumPainter(values: values),
        ),
      ),
    );
  }
}

class _SpectrumPainter extends CustomPainter {
  _SpectrumPainter({required this.values});

  final List<double> values;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    final count = values.length;
    final slot = size.width / count;
    final barWidth = slot > 2 ? slot - 1.5 : slot;
    final paint = Paint()
      ..color = SonoraColors.primary.withValues(alpha: 0.85)
      ..style = PaintingStyle.fill;
    for (var i = 0; i < count; i++) {
      final v = values[i].clamp(0.0, 1.0).toDouble();
      // A small floor keeps the display readable during quiet passages.
      final h = (v * 0.94 + 0.012) * size.height;
      final x = i * slot;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, size.height - h, barWidth, h),
          const Radius.circular(1.5),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_SpectrumPainter oldDelegate) => true;
}

/// Collapse a raw FFT packet into the notifier consumed by [SpectrumBars].
/// Exposed as a top-level helper so it can be tested without a widget.
List<double> spectrumBarsFromFft(Float32List fft, int barCount) =>
    normalizedFftToBars(fft, barCount);
