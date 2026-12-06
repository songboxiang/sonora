import "dart:io";

import "package:flutter_test/flutter_test.dart";

/// Source-level guards for four real-device regressions:
///  - transport icon staying on "play" while audio was actually running
///  - a personal server address baked into the shipped binary
///  - saving credentials freezing the settings page with a stale status
///  - switching servers auto-navigating away from the server page
void main() {
  late String audio;
  late String mainSource;
  late String settings;
  late String services;

  setUpAll(() {
    audio = File("lib/navidrome/audio.dart").readAsStringSync();
    mainSource = File("lib/main.dart").readAsStringSync();
    settings = File("lib/core/settings.dart").readAsStringSync();
    services = File("lib/core/services.dart").readAsStringSync();
  });

  test("buffering no longer latches the playing flag", () {
    expect(audio, contains("onBuffering: (isBuffering, handle, time)"));
    final body = audio.after("onBuffering: (isBuffering, handle, time)");
    // The old bug fed _playing back into its own condition, so once false it
    // could never become true again and the icon never showed "pause".
    expect(body.before("),"), isNot(contains("&& _playing")));
  });

  test("no personal server address or local credential path is baked in", () {
    for (final source in <String>[audio, mainSource, settings, services]) {
      expect(source, isNot(contains("192.168.199.2")));
      expect(source, isNot(contains("/Users/song")));
    }
    expect(settings, contains('this.lmsHost = ""'));
    expect(settings, contains('host: "",'));
    expect(settings, contains('const String defaultNavCredsPath = "";'));
  });

  test("switching servers keeps the settings page open", () {
    // The switch buttons must not pop the settings route on completion.
    expect(
      mainSource.after('() => unawaited(_switchLmsServer(lms.id))'),
      isNot(contains("Navigator.of(nav).pop()")),
    );
    expect(
      mainSource.after('() => unawaited(_switchServer(server.id))'),
      isNot(contains("Navigator.of(nav).pop()")),
    );
  });


  test("LMS spectrum reattaches after a library switch", () {
    final vis = File("lib/home_vis.dart").readAsStringSync();
    expect(vis, contains("_lmsVis!.shmName == shmName"));
    // A surviving core used to skip its vis attach entirely; the SoLoud FFT
    // subscription also kept overwriting the LMS bars after the switch.
    expect(
      mainSource.after('核心已在运行，跳过重复启动').before('}'),
      contains("_startLmsVis"),
    );
    expect(mainSource, contains("await _visualSub?.cancel();"));
    expect(mainSource, contains("_startLmsVis(CoreRunner.resolveMac(null));"));
  });

  test("server switch waits for catalogue refresh and reports completion", () {
    // The spinner must stay up until the new server's library is populated;
    // otherwise returning to Library shows a transient empty view.
    expect(mainSource, contains("await _loadAlbums(force: true, quiet: true).timeout("));
    expect(mainSource, contains("await _loadLmsAlbums();"));
    expect(mainSource, contains('tr("切换完成 · {0}"'));
    expect(mainSource, contains("Future<void> _loadAlbums({bool force = false, bool quiet = false})"));
    expect(mainSource.after("final target = _navidromeTarget();"), contains('"未连接 · 凭证不完整"'));
    expect(mainSource.after("曲库加载失败"), contains('"未连接 · 曲库加载失败"'));
  });

  test("visualization toggle and core lifecycle cannot overlap", () {
    final vis = File("lib/home_vis.dart").readAsStringSync();
    final runner = File("lib/squeezelite/core_runner.dart").readAsStringSync();
    expect(vis, contains("if (_coreBusy) return;"));
    expect(vis, contains("await _withCoreTransition"));
    expect(mainSource, contains("Future<void> _startCore(LmsTarget target) =>"));
    expect(mainSource, contains("Future<void> _stopCore() =>"));
    expect(mainSource, contains("await _coreTransition;"));
    expect(runner, contains("visualization: visualization,"));
  });
}

extension _After on String {
  String after(String marker) {
    final index = indexOf(marker);
    expect(index, greaterThanOrEqualTo(0), reason: "missing marker: $marker");
    return substring(index + marker.length);
  }

  String before(String marker) {
    final index = indexOf(marker);
    expect(index, greaterThanOrEqualTo(0), reason: "missing marker: $marker");
    return substring(0, index);
  }
}
