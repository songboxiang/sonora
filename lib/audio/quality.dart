import "dart:math" as math;
import "dart:typed_data";

import "../core/models.dart";

/// Snapshot of the Navidrome (in-app SoLoud) output chain.
///
/// Kept as plain Dart data so the quality panel text can be unit-tested
/// without a running Flutter engine or a real audio device.
class NavOutputInfo {
  const NavOutputInfo({
    this.deviceId = -1,
    this.deviceName = "",
    this.engineSampleRate = 44100,
    this.bufferSize = 2048,
    this.deviceState = "",
    this.visualization = false,
  });

  final int deviceId;

  /// Friendly device name. Empty means the system default output.
  final String deviceName;
  final int engineSampleRate;
  final int bufferSize;

  /// Raw miniaudio state label, already mapped to a readable string.
  final String deviceState;
  final bool visualization;

  String get deviceText =>
      deviceName.trim().isEmpty ? "系统默认输出" : deviceName.trim();

  String get sampleRateText =>
      engineSampleRate > 0 ? "$engineSampleRate Hz" : "-";

  /// Whether the engine output format matches the decoded source.
  /// Unknown source rate is treated as unknown, never as a match.
  bool matchesSource(AudioInfo? audio) {
    final rate = audio?.sampleRate ?? 0;
    if (rate <= 0 || engineSampleRate <= 0) return false;
    return rate == engineSampleRate;
  }
}

/// Human-readable rows for the unified quality panel.
///
/// Row order mirrors the signal path: source -> decode -> output -> mixer.
/// The boundary row is always present so the UI never overstates bit-perfect.
List<String> navQualityRows(NavOutputInfo info, AudioInfo? audio) {
  final rows = <String>[];
  final src = audio?.sampleRate ?? 0;
  final sourceRate = src > 0 ? "$src Hz" : "未知";
  final bits = audio?.bitDepth ?? 0;
  final sourceBits = bits > 0 ? "$bits bit" : "未知";
  final sourceFormat = (audio?.format ?? "").trim().isEmpty
      ? "未知格式"
      : audio!.format.toUpperCase();
  rows.add("源格式：$sourceFormat · $sourceRate · $sourceBits");
  rows.add("解码：SoLoud / miniaudio（原生 FLAC）");
  rows.add("输出设备：${info.deviceText}");
  rows.add("引擎采样率：${info.sampleRateText}");
  final state = info.deviceState.trim().isEmpty ? "-" : info.deviceState;
  rows.add("设备状态：$state");
  rows.add(
    info.matchesSource(audio)
        ? "格式匹配：源与引擎采样率一致（仍经系统混音）"
        : "格式匹配：不一致或未知，可能发生重采样（未经实测验证）",
  );
  rows.add("能力边界：共享设备混音，其他应用仍可发声；非设备独占");
  return rows;
}

/// True when a mismatch is confirmed, i.e. both rates are known and differ.
bool navRateMismatch(NavOutputInfo info, AudioInfo? audio) {
  final src = audio?.sampleRate ?? 0;
  return src > 0 && info.engineSampleRate > 0 && src != info.engineSampleRate;
}

/// Collapse FFT bins into [barCount] logarithmic display bars.
///
/// Values are clamped to 0..1. Low frequencies get finer resolution, which
/// matches how spectrum analysers are normally read. Returns all zeros when
/// the input is empty so a paused stream renders a flat line.
List<double> fftToBars(Float32List fft, int barCount) {
  final bars = List<double>.filled(barCount < 1 ? 1 : barCount, 0);
  if (fft.isEmpty) return bars;
  final count = bars.length;
  final bins = fft.length;
  for (var bar = 0; bar < count; bar++) {
    final start = _logBin(bar, count, bins);
    final end = math.max(start + 1, _logBin(bar + 1, count, bins));
    var peak = 0.0;
    for (var i = start; i < end && i < bins; i++) {
      final v = fft[i];
      if (v.isFinite && v > peak) peak = v;
    }
    bars[bar] = peak.clamp(0.0, 1.0).toDouble();
  }
  return bars;
}

int _logBin(int step, int steps, int bins) {
  if (bins <= 1) return 0;
  // Skip bin 0 (DC). Log-spaced edges from bin 1 to the last bin;
  // low bars therefore cover few bins.
  if (step <= 0) return 1;
  if (step >= steps) return bins - 1;
  final v = math.pow(bins - 1, step / steps);
  return v.round().clamp(1, bins - 1);
}

/// Convert FFT magnitudes into display bars on a dB scale.
///
/// Broadband music has very small per-bin linear magnitudes (often 0.001 to
/// 0.03), which renders as a flat line on a 0..1 linear bar. Map -60..-12 dB
/// to 0..1 instead, so quiet passages stay visible without a fixed gain that
/// saturates on transients.
List<double> fftToDisplayBars(
  Float32List fft,
  int barCount, {
  double floorDb = -60,
  double ceilingDb = -12,
}) {
  final bars = fftToBars(fft, barCount);
  final span = ceilingDb - floorDb;
  if (span <= 0) return bars;
  for (var i = 0; i < bars.length; i++) {
    final v = bars[i];
    if (!v.isFinite || v <= 0) {
      bars[i] = 0;
      continue;
    }
    final db = 20 * math.log(v) / math.ln10;
    bars[i] = ((db - floorDb) / span).clamp(0.0, 1.0).toDouble();
  }
  return bars;
}

/// Convert FFT bins that are already normalized to 0..1 by the audio engine
/// into display bars. SoLoud follows the Web Audio AnalyserNode convention:
/// its FFT values are already a dB-normalized 0..1 range (-100..-30 dB by
/// default). Applying another dB mapping here pushes ordinary music bins past
/// the ceiling and pins every bar at 1.0.
List<double> normalizedFftToBars(Float32List fft, int barCount) =>
    fftToBars(fft, barCount);

/// Display-only shaping applied after a path has produced 0..1 bars.
///
/// FFT energy is naturally bass-heavy, so the first bars used to sit close to
/// full scale on ordinary tracks. A mild tilt trims only the low end and a
/// soft ceiling leaves headroom on transients; both are deliberately gentle
/// so mid/high motion stays as lively as before. Audio is never touched.
List<double> shapeDisplayBars(
  List<double> bars, {
  double bassTrim = 0.78,
  double softCeiling = 0.18,
}) {
  final shaped = List<double>.filled(bars.length, 0.0);
  // Reach full trim by roughly the first fifth of the log frequency axis.
  final tiltSpan = math.max(1.0, bars.length * 0.22);
  for (var i = 0; i < bars.length; i++) {
    final v = bars[i];
    if (!v.isFinite || v <= 0) continue;
    final t = math.min(1.0, i / tiltSpan);
    final tilted = v * (bassTrim + (1 - bassTrim) * t);
    shaped[i] = (tilted / (1 + softCeiling * tilted)).clamp(0.0, 1.0);
  }
  return shaped;
}

/// Approximate bar position of a frequency on the analyser's log axis.
///
/// Used only for the visual tick labels on the full-screen spectrum. The
/// two chains now share a 2048-point Blackman window, but device sample
/// rates differ, so the axis is still labelled as approximate in the UI.
double spectrumPositionForFrequency(
  double frequency,
  int barCount, {
  double minHz = 40,
  double maxHz = 20000,
}) {
  if (barCount < 1 || frequency <= 0 || minHz <= 0 || maxHz <= minHz) {
    return 0;
  }
  final f = frequency.clamp(minHz, maxHz).toDouble();
  return barCount * math.log(f / minHz) / math.log(maxHz / minHz);
}

/// Smooths bar values with a fast attack and slower release.
/// Keeps the display lively without flickering between engine packets.
class SpectrumSmoother {
  SpectrumSmoother(this.barCount);

  final int barCount;
  List<double> _previous = const <double>[];

  List<double> apply(List<double> current) {
    if (current.isEmpty) {
      _previous = const <double>[];
      return current;
    }
    if (_previous.length != current.length) {
      _previous = List<double>.filled(current.length, 0);
    }
    for (var i = 0; i < current.length; i++) {
      final next = current[i];
      final prev = _previous[i];
      _previous[i] = next > prev
          ? prev + (next - prev) * 0.55
          : prev * 0.86 + next * 0.14;
    }
    return List<double>.from(_previous);
  }
}
