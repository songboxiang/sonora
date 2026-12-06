import "dart:io";

import "package:flutter_test/flutter_test.dart";

void main() {
  test("LMS and Navidrome share the same FFT analysis settings", () {
    final lmsFft = File("lib/audio/lms_fft.dart").readAsStringSync();
    final reader = File("lib/squeezelite/vis_reader.dart").readAsStringSync();
    final nav = File("lib/navidrome/audio.dart").readAsStringSync();

    expect(lmsFft, contains("const alpha = 0.16"));
    expect(reader, contains("Duration(milliseconds: 12)"));
    expect(reader, contains("_fftFrames = 2048"));
    expect(nav, contains("windowSize: 2048"));
    // SoLoud divides by N while the LMS bridge multiplies by 2/N: shifting
    // the dB window by +6 dB makes the two display scales identical.
    expect(nav, contains("setFftDecibelRange(-66, -18)"));
    expect(nav, contains("setFftSmoothing(0)"));
  });

  test("both display paths trim and smooth bars identically", () {
    final mainSource = File("lib/main.dart").readAsStringSync();
    final reader = File("lib/squeezelite/vis_reader.dart").readAsStringSync();
    expect(
      mainSource,
      contains("_navBarsSmoother.apply(spectrumBarsFromFft(fft, 32))"),
    );
    expect(reader, contains("shapeDisplayBars(fftToDisplayBars(fft, barCount))"));
    expect(reader, contains("_smoother.apply("));
  });
}
