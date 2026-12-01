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

  test("catalogue refresh is non-blocking and always reports a status", () {
    expect(mainSource, contains("unawaited(_loadAlbums(force: true, quiet: true))"));
    expect(mainSource, contains("Future<void> _loadAlbums({bool force = false, bool quiet = false})"));
    expect(mainSource.after("final target = _navidromeTarget();"), contains('"未连接 · 凭证不完整"'));
    expect(mainSource.after("曲库加载失败"), contains('"未连接 · 曲库加载失败"'));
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
