import "dart:io";

import "package:flutter_test/flutter_test.dart";

void main() {
  test("home state methods are split into focused part files", () {
    final main = File("lib/main.dart").readAsStringSync();
    final parts = <String>[
      "home_upgrade.dart",
      "home_server.dart",
      "home_cache.dart",
      "home_eq.dart",
      "home_vis.dart",
      "home_transport.dart",
      "home_dsp.dart",
    ];

    for (final name in parts) {
      expect(main.contains('part "$name";'), isTrue, reason: "$name not wired");
      final f = File("lib/$name");
      expect(f.existsSync(), isTrue, reason: "$name missing");
      expect(
        f.readAsStringSync().startsWith('part of "main.dart";'),
        isTrue,
        reason: "$name is not a part of main.dart",
      );
    }

    // Guard against dumping these cohesive groups back into the monolith.
    expect(main.contains("Future<void> _initUpdates()"), isFalse);
    expect(main.contains("Future<void> _showServerEditor("), isFalse);
    expect(main.contains("Future<void> _showCacheDialog()"), isFalse);
    expect(main.contains("void _handleMute()"), isFalse);
  });

  test("main.dart no longer exceeds 6500 lines", () {
    final lines = File("lib/main.dart").readAsLinesSync().length;
    expect(lines, lessThan(6500), reason: "main.dart grew back to $lines lines");
  });
}
