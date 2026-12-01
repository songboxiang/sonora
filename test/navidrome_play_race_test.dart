import "dart:io";

import "package:flutter_test/flutter_test.dart";

/// Regression guard for a real double-voice incident: overlapping play and
/// stop calls used to leave an untracked SoLoud voice playing. The guard is a
/// source-level assertion because constructing the SoLoud singleton in a unit
/// test would open a real audio device.
void main() {
  late String source;

  setUpAll(() {
    final file = File("lib/navidrome/audio.dart");
    source = file.readAsStringSync();
  });

  test("playSong aborts a superseded generation at every async boundary", () {
    expect(source, contains("bool _isCurrent(int gen)"));
    // Loaded local file, content length, and local-cache lookup are the three
    // awaits that previously allowed an abandoned request to start a voice.
    expect(source, contains("final loaded = await _engine.loadFile(path)"));
    expect(
      source.after("final loaded = await _engine.loadFile(path)"),
      contains("if (!_isCurrent(gen))"),
    );
    expect(
      source.after("_streamTotal = await _fetchContentLength(url)"),
      contains("if (!_isCurrent(gen))"),
    );
    expect(source, contains("if (!_isCurrent(gen) || _source == null) return;"));
  });

  test("every new play and stop clears all voices before starting one", () {
    expect(source, contains("_engine.stopAll()"));
    expect(
      source.after("Future<void> _stopCurrent({bool advanceGeneration = false}) async"),
      contains("_engine.stopAll()"),
    );
    expect(
      source.after("_streamTotal = await _fetchContentLength(url)"),
      contains("_engine.stopAll()"),
    );
  });

  test("dispose marks the engine closed so late callbacks cannot play", () {
    expect(source, contains("bool _disposed = false"));
    expect(source.after("Future<void> dispose() async"), contains("_disposed = true"));
  });
}

extension _After on String {
  String after(String marker) {
    final index = indexOf(marker);
    expect(index, greaterThanOrEqualTo(0), reason: "missing marker: $marker");
    return substring(index + marker.length);
  }
}
