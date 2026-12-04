import "dart:math" as math;
import "dart:typed_data";

/// Radix-2 FFT for the LMS visualization bridge.
///
/// Input is mono samples (already downmixed from the 16-bit stereo ring).
/// Output is normalized magnitudes; [fftToBars] in audio/quality.dart turns
/// them into the 32 display bars used by the existing spectrum widget.
Float32List lmsSpectrum(Float32List mono, {bool window = true}) {
  var n = mono.length;
  if (n < 16) return Float32List(0);
  if ((n & (n - 1)) != 0) {
    var p = 1;
    while (p * 2 <= n) {
      p *= 2;
    }
    n = p;
  }

  final re = Float64List(n);
  final im = Float64List(n);
  for (var i = 0; i < n; i++) {
    final w = window ? 0.5 - 0.5 * math.cos(2 * math.pi * i / (n - 1)) : 1.0;
    re[i] = mono[i] * w;
  }

  // Bit-reversal permutation.
  for (var i = 1, j = 0; i < n; i++) {
    var bit = n >> 1;
    while ((j & bit) != 0) {
      j ^= bit;
      bit >>= 1;
    }
    j ^= bit;
    if (i < j) {
      final tr = re[i];
      re[i] = re[j];
      re[j] = tr;
      final ti = im[i];
      im[i] = im[j];
      im[j] = ti;
    }
  }

  for (var len = 2; len <= n; len <<= 1) {
    final half = len >> 1;
    final angle = -2 * math.pi / len;
    final wr = math.cos(angle);
    final wi = math.sin(angle);
    for (var base = 0; base < n; base += len) {
      var cr = 1.0;
      var ci = 0.0;
      for (var k = 0; k < half; k++) {
        final ar = re[base + k];
        final ai = im[base + k];
        final br = re[base + k + half] * cr - im[base + k + half] * ci;
        final bi = re[base + k + half] * ci + im[base + k + half] * cr;
        re[base + k] = ar + br;
        im[base + k] = ai + bi;
        re[base + k + half] = ar - br;
        im[base + k + half] = ai - bi;
        final next = cr * wr - ci * wi;
        ci = cr * wi + ci * wr;
        cr = next;
      }
    }
  }

  final out = Float32List(n >> 1);
  for (var i = 0; i < out.length; i++) {
    out[i] = math.sqrt(re[i] * re[i] + im[i] * im[i]) * 2.0 / n;
  }
  return out;
}
