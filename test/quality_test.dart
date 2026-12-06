import "dart:typed_data";

import "package:flutter_test/flutter_test.dart";
import "package:sonora/audio/quality.dart";
import "package:sonora/core/models.dart";

void main() {
  group("Navidrome output quality", () {
    test("device text falls back to the system default", () {
      expect(const NavOutputInfo().deviceText, "系统默认输出");
      expect(
        const NavOutputInfo(deviceName: "  USB DAC  ").deviceText,
        "USB DAC",
      );
    });

    test("rate match requires a known source rate", () {
      const info = NavOutputInfo(engineSampleRate: 96000);
      expect(info.matchesSource(null), isFalse);
      expect(info.matchesSource(const AudioInfo(sampleRate: 96000)), isTrue);
      expect(info.matchesSource(const AudioInfo(sampleRate: 44100)), isFalse);
    });

    test("mismatch is only reported when both rates are known", () {
      const info = NavOutputInfo(engineSampleRate: 48000);
      expect(navRateMismatch(info, null), isFalse);
      expect(navRateMismatch(info, const AudioInfo()), isFalse);
      expect(navRateMismatch(info, const AudioInfo(sampleRate: 44100)), isTrue);
    });

    test("quality rows follow the signal path and state the boundary", () {
      const audio = AudioInfo(
        sampleRate: 96000,
        bitDepth: 24,
        format: "FLAC",
        lossless: true,
      );
      const info = NavOutputInfo(
        deviceName: "USB DAC",
        engineSampleRate: 96000,
        deviceState: "started",
      );
      final rows = navQualityRows(info, audio);
      expect(rows.length, 7);
      expect(rows[0], contains("FLAC"));
      expect(rows[0], contains("96000 Hz"));
      expect(rows[1], contains("SoLoud"));
      expect(rows[2], contains("USB DAC"));
      expect(rows[4], contains("started"));
      expect(rows[5], contains("一致"));
      expect(rows.last, contains("非设备独占"));
    });

    test("unknown source never claims a match", () {
      final rows = navQualityRows(
        const NavOutputInfo(engineSampleRate: 44100),
        const AudioInfo(),
      );
      expect(rows[5], contains("不一致或未知"));
      expect(rows[0], contains("未知"));
    });
  });

  group("FFT bars", () {
    test("empty input renders zeros", () {
      expect(fftToBars(Float32List(0), 12), everyElement(0.0));
    });

    test("peak is clamped into 0..1", () {
      final fft = Float32List(128);
      fft[1] = 4.2;
      final bars = fftToBars(fft, 12);
      expect(bars.length, 12);
      expect(bars.every((v) => v >= 0 && v <= 1), isTrue);
      expect(bars.first, 1.0);
    });

    test("low-frequency peak lands in the first bar", () {
      final fft = Float32List(256);
      fft[1] = 0.8;
      final bars = fftToBars(fft, 16);
      expect(bars.first, greaterThan(0.7));
    });
  });

  group("FFT display scale", () {
    test("quiet broadband magnitudes become visible bars", () {
      final fft = Float32List(1024);
      fft[64] = 0.005;
      final bars = fftToDisplayBars(fft, 32);
      expect(bars.any((v) => v > 0.2), isTrue);
      expect(bars.every((v) => v >= 0 && v <= 1), isTrue);
    });

    test("silence stays flat and strong peaks saturate", () {
      expect(fftToDisplayBars(Float32List(0), 8), everyElement(0.0));
      final fft = Float32List(128);
      fft[1] = 1.0;
      expect(fftToDisplayBars(fft, 8).first, 1.0);
    });

    test("engine-normalized FFT is not mapped twice", () {
      // SoLoud hands back Web Audio style 0..1 bins. A 0.5 bin is an ordinary
      // music level and must never be pinned at the top of the display.
      final fft = Float32List(256);
      fft[32] = 0.5;
      final bars = normalizedFftToBars(fft, 32);
      expect(bars.any((v) => v >= 0.4 && v <= 0.6), isTrue);
      expect(bars.every((v) => v < 1.0), isTrue);
    });

    test("display shaping leaves headroom and trims the bass end", () {
      final shaped = shapeDisplayBars(<double>[1, 1, 1, 1, 1, 1, 1, 1]);
      expect(shaped.first, lessThan(0.75));
      expect(shaped.last, lessThan(0.9));
      expect(shaped.every((v) => v >= 0 && v < 1), isTrue);
      // Mid-level motion stays close to the original value.
      final mid = shapeDisplayBars(<double>[
        0.5,
        0.5,
        0.5,
        0.5,
        0.5,
        0.5,
        0.5,
        0.5,
      ]);
      expect(mid.last, greaterThan(0.44));
      expect(mid.last, lessThan(0.5));
    });

    test("log frequency tick positions are ordered and clamped", () {
      final positions = <double>[
        for (final f in <double>[100, 500, 1000, 5000, 10000])
          spectrumPositionForFrequency(f, 32),
      ];
      for (var i = 1; i < positions.length; i++) {
        expect(positions[i], greaterThan(positions[i - 1]));
      }
      expect(spectrumPositionForFrequency(20, 32), 0);
      expect(spectrumPositionForFrequency(30000, 32), 32);
    });

    test("smoother attacks fast and releases slowly", () {
      final smoother = SpectrumSmoother(2);
      final up = smoother.apply(<double>[1, 0]);
      expect(up[0], greaterThan(0.4));
      final down = smoother.apply(<double>[0, 0]);
      expect(down[0], greaterThan(up[0] * 0.5));
      expect(down[0], lessThan(up[0]));
    });
  });
}
