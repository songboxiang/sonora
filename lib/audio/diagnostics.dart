// Pure audio-path diagnostics for proving bit-perfect / no-OS-resampling
// output through a USB DAC with squeezelite on macOS.
//
// No Flutter/IO here so the parsing and verdict logic are unit-testable.
// Inputs are the app's own CoreParams, the current track AudioInfo and the
// captured squeezelite log lines.

import "../core/settings.dart";
import "../core/models.dart";

class AudioCheck {
  const AudioCheck({
    required this.label,
    required this.ok,
    required this.detail,
    this.level = 0,
  });

  /// Human-readable name of the check.
  final String label;
  /// Whether the check passed.
  final bool ok;
  /// Explanation shown next to the check.
  final String detail;
  /// 0 = pass, 1 = warning, 2 = critical failure.
  final int level;

  String get mark => ok ? "通过" : (level >= 2 ? "未通过" : "注意");
}

class AudioDiagnostic {
  const AudioDiagnostic({
    required this.checks,
    required this.verdict,
    required this.score,
    required this.reportText,
  });

  final List<AudioCheck> checks;
  final String verdict;
  /// 0..100 confidence that the path is bit-perfect.
  final int score;
  final String reportText;

  bool get allGreen => checks.every((c) => c.ok);
}

/// Extract the sample rate that squeezelite reports locking onto.
///
/// Real squeezelite lines look like:
///   "output: 16-bit integer output, 44100 Hz"
///   "set samplerate: 96000"
///   "streaming FLAC ... 192000 Hz"
/// We accept the common `... <digits> Hz` and `samplerate[:=] <digits>` forms.
List<int> parseLoggedRates(List<String> logs) {
  final rates = <int>[];
  for (final line in logs) {
    final hz = RegExp(r"(\d{4,6})\s*Hz", caseSensitive: false).firstMatch(line);
    if (hz != null) {
      final v = int.tryParse(hz.group(1)!);
      if (v != null && v >= 8000 && v <= 768000 && !rates.contains(v)) {
        rates.add(v);
      }
    }
    final sr = RegExp(
      r"sample\s*rate\s*[:=]?\s*(\d{4,6})",
      caseSensitive: false,
    ).firstMatch(line);
    if (sr != null) {
      final v = int.tryParse(sr.group(1)!);
      if (v != null && v >= 8000 && v <= 768000 && !rates.contains(v)) {
        rates.add(v);
      }
    }
  }
  return rates;
}

/// Detect explicit resampling / conversion evidence in core logs.
List<String> parseResampleEvidence(List<String> logs) {
  final hits = <String>[];
  final pattern = RegExp(
    r"resampl|converts?|up.?sampl|down.?sampl|SRC\b|rate.?match",
    caseSensitive: false,
  );
  for (final line in logs) {
    if (pattern.hasMatch(line)) hits.add(line.trim());
  }
  return hits;
}

/// Build a full diagnostic from config + live audio info + core logs.
AudioDiagnostic buildAudioDiagnostic({
  required CoreParams params,
  required AudioInfo audio,
  required List<String> coreLogs,
  required String playerName,
  required bool isLms,
}) {
  final checks = <AudioCheck>[];
  final rates = parseLoggedRates(coreLogs);
  final evidence = parseResampleEvidence(coreLogs);
  final command = buildCoreArgs(
    params: params,
    lmsHost: "<LMS>",
    slimPort: 3483,
  );

  if (!isLms) {
    checks.add(
      const AudioCheck(
        label: "播放链路",
        ok: false,
        level: 2,
        detail: "当前是 OpenSubsonic/Navidrome：SoLoud 经系统混音，无法保证 bit-perfect。请切到 LMS 模式用 squeezelite 输出。",
      ),
    );
  } else {
    checks.add(
      AudioCheck(
        label: "播放链路",
        ok: true,
        detail: "LMS 模式，音频由独立 squeezelite 进程经 CoreAudio 输出到 DAC。",
      ),
    );
  }

  // The decisive switch: -a <latency>:0 means "do not allow OS resampling".
  checks.add(
    AudioCheck(
      label: "独占输出（码率直通 -a）",
      ok: isLms && !params.allowResample,
      level: isLms && !params.allowResample ? 0 : 2,
      detail: !isLms
          ? "当前非 LMS 轨：Navidrome/SoLoud 经系统混音，没有 squeezelite 独占输出开关。"
          : (params.allowResample
              ? "独占输出未开启 → -a $params.latencyMs:1，macOS 可重采样，非 bit-perfect。"
              : "独占输出已开启 → -a $params.latencyMs:0，禁止 macOS 重采样。"),
    ),
  );

  checks.add(
    AudioCheck(
      label: "独占输出能力边界",
      ok: true,
      detail: lmsExclusiveBoundary,
    ),
  );

  final deviceChosen = params.device.trim().isNotEmpty;
  checks.add(
    AudioCheck(
      label: "输出设备 (-o)",
      ok: !isLms || deviceChosen,
      level: 1,
      detail: deviceChosen
          ? "已指定输出设备 -o ${params.device.trim()}（${params.deviceName.isEmpty ? params.device.trim() : params.deviceName}）。"
          : "未指定 -o，squeezelite 走系统默认设备；若要绕过系统混音请在服务器配置里选择 USB DAC。",
    ),
  );

  final srcRate = audio.sampleRate;
  if (srcRate > 0 && rates.isNotEmpty) {
    final match = rates.contains(srcRate);
    checks.add(
      AudioCheck(
        label: "采样率跟随",
        ok: match && evidence.isEmpty,
        level: match ? 1 : 2,
        detail: match
            ? "曲目 $srcRate Hz，核心日志锁定 ${rates.join(' / ')} Hz，采样率一致。"
            : "曲目 $srcRate Hz，但核心日志锁定 ${rates.join(' / ')} Hz，不一致——可能正在重采样。",
      ),
    );
  } else {
    checks.add(
      AudioCheck(
        label: "采样率跟随",
        ok: false,
        level: 1,
        detail: srcRate <= 0
            ? "当前曲目未提供采样率元数据，无法自动比对；播放一首 FLAC 后重试。"
            : "核心日志里未读到锁定的采样率；在 extraArgs 加 -d 2 重启核心后可读取更详细日志。",
      ),
    );
  }

  checks.add(
    AudioCheck(
      label: "重采样/转换证据",
      ok: evidence.isEmpty,
      level: evidence.isEmpty ? 0 : 2,
      detail: evidence.isEmpty
          ? "核心日志未出现 resample/convert/SRC 等字样。"
          : "核心日志出现 ${evidence.length} 处转换痕迹：${evidence.first}",
    ),
  );

  checks.add(
    AudioCheck(
      label: "DSD 直通 (-D)",
      ok: true,
      detail: params.dop
          ? "已启用 -D（DoP），DSD 以 PCM 帧透传给支持 DoP 的 DAC。"
          : "未启用 -D；播放 DSD 时会被转为 PCM。仅听 PCM 时无影响。",
    ),
  );

  var score = 0;
  if (isLms) score += 20;
  if (isLms && !params.allowResample) score += 30;
  if (isLms && deviceChosen) score += 15;
  if (srcRate > 0 && rates.isNotEmpty && rates.contains(srcRate)) score += 20;
  if (evidence.isEmpty) score += 15;
  if (score > 100) score = 100;

  final verdict = score >= 85
      ? "高度可信：配置与日志均指向 bit-perfect 码率直通（非设备独占）。"
      : (score >= 60
          ? "基本可信：仍有项目待确认，请按下方步骤人工复核。"
          : "尚不能证明 bit-perfect：请先修正未通过项。");

  final buf = StringBuffer()
    ..writeln("SONORA 音频链路诊断报告")
    ..writeln("生成时间：${DateTime.now().toIso8601String()}")
    ..writeln("播放器：$playerName")
    ..writeln("结论：$verdict（可信度 $score/100）")
    ..writeln("")
    ..writeln("启动命令：${command.join(' ')}")
    ..writeln("当前曲目：${audio.summary}")
    ..writeln("核心日志锁定采样率：${rates.isEmpty ? '-' : '${rates.join(' / ')} Hz'}")
    ..writeln("重采样证据：${evidence.isEmpty ? '无' : '${evidence.length} 处'}")
    ..writeln("")
    ..writeln("能力边界：$lmsExclusiveBoundary")
    ..writeln("")
    ..writeln("检查项：");
  for (final c in checks) {
    buf.writeln("- [${c.mark}] ${c.label}：${c.detail}");
  }
  buf
    ..writeln("")
    ..writeln("人工复核步骤（最终证明）：")
    ..writeln("1. 打开 macOS「音频 MIDI 设置」，选中 USB DAC，观察当前格式是否随曲目采样率切换。")
    ..writeln("2. 播放 44.1kHz 与 96kHz 各一首，设备格式应分别显示 44100 / 96000，恒定 48kHz 即为被重采样。")
    ..writeln("3. DSD 曲目请确认 DAC 点亮 DSD/DoP 指示灯；亮 PCM 灯说明被转码。")
    ..writeln("4. 追求硬证据：用 1kHz 测试音回录做 FFT，出现镜像频率/杂散即存在 SRC。");

  return AudioDiagnostic(
    checks: checks,
    verdict: verdict,
    score: score,
    reportText: buf.toString(),
  );
}
