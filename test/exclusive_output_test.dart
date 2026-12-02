import "package:flutter_test/flutter_test.dart";

import "package:sonora/audio/diagnostics.dart";
import "package:sonora/core/models.dart";
import "package:sonora/core/settings.dart";

void main() {
  test("exclusive output switch maps to -a second field 0", () {
    final on = const CoreParams(allowResample: false, latencyMs: 10);
    final off = const CoreParams(allowResample: true, latencyMs: 10);
    expect(lmsOutputModeLabel(on), contains("独占输出"));
    expect(lmsOutputModeLabel(on), contains("10:0"));
    expect(lmsOutputModeLabel(off), contains("重采样"));
    final args = buildCoreArgs(params: on, lmsHost: "h");
    expect(args[args.indexOf("-a") + 1], "10:0");
  });

  test("boundary text is honest about not being device exclusive", () {
    expect(lmsExclusiveBoundary, contains("其他应用仍可发声"));
    expect(lmsExclusiveBoundary, contains("Audirvana"));
  });

  test("diagnostic reports exclusive state and boundary", () {
    final diag = buildAudioDiagnostic(
      params: const CoreParams(allowResample: false, device: "2"),
      audio: const AudioInfo(sampleRate: 44100),
      coreLogs: const ["[core:out] set samplerate: 44100"],
      playerName: "Sonora-UI",
      isLms: true,
    );
    final check = diag.checks.firstWhere((c) => c.label.contains("独占输出"));
    expect(check.ok, isTrue);
    expect(check.detail, contains("已开启"));
    expect(diag.checks.any((c) => c.label.contains("能力边界")), isTrue);
    expect(diag.reportText, contains("能力边界"));
    expect(diag.reportText, contains("bit-perfect"));
  });

  test("resample on flips exclusive check off", () {
    final diag = buildAudioDiagnostic(
      params: const CoreParams(allowResample: true),
      audio: const AudioInfo(sampleRate: 44100),
      coreLogs: const [],
      playerName: "Sonora-UI",
      isLms: true,
    );
    final check = diag.checks.firstWhere((c) => c.label.contains("独占输出"));
    expect(check.ok, isFalse);
    expect(check.detail, contains("未开启"));
  });
}
