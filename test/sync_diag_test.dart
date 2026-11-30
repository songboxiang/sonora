import "package:flutter_test/flutter_test.dart";

import "package:sonora/lms/sync.dart";
import "package:sonora/audio/diagnostics.dart";
import "package:sonora/core/settings.dart";
import "package:sonora/core/models.dart";

void main() {
  group("LMS sync commands", () {
    test("sync add targets master group with slave as argument", () {
      final p = lmsSyncAddParams("master-id", "slave-id");
      expect(p[0], "master-id");
      expect(p[1], ["sync", "slave-id"]);
    });

    test("sync remove uses dash, query uses question mark", () {
      expect(lmsSyncRemoveParams("a"), ["a", ["sync", "-"]]);
      expect(lmsSyncQueryParams("a"), ["a", ["sync", "?"]]);
    });

    test("parse sync query handles dash and comma list", () {
      expect(parseSyncQuery({"result": {"sync": "-"}}), isEmpty);
      expect(parseSyncQuery({"result": {"sync": "a,b,c"}}), ["a", "b", "c"]);
      expect(parseSyncQuery({"result": {"sync": "a, -"}}), ["a"]);
    });

    test("parse syncgroups decodes names and splits groups", () {
      final groups = parseSyncGroups({
        "result": {
          "sync_members": "a,b|c,d",
          "sync_member_names": "Living%20Room,Kitchen|Studio,Office",
        }
      });
      expect(groups.length, 2);
      expect(groups[0].members, ["a", "b"]);
      expect(groups[0].names, ["Living Room", "Kitchen"]);
      expect(syncPeers(groups, "a"), ["b"]);
      expect(syncPeers(groups, "solo"), isEmpty);
    });
  });

  group("audio diagnostics", () {
    test("parses logged sample rates and resample evidence", () {
      final rates = parseLoggedRates([
        "[core:out] output: 44100 Hz stream",
        "[core:out] set samplerate: 96000",
      ]);
      expect(rates, contains(44100));
      expect(rates, contains(96000));
      expect(parseResampleEvidence(["[core:out] resampling to 48000"]), isNotEmpty);
      expect(parseResampleEvidence(["[core:out] streaming FLAC 44100 Hz"]), isEmpty);
    });

    test("bit-perfect config with matching rate scores high", () {
      final diag = buildAudioDiagnostic(
        params: const CoreParams(
          allowResample: false,
          device: "2",
          deviceName: "USB DAC",
          dop: false,
        ),
        audio: const AudioInfo(sampleRate: 44100, format: "FLAC"),
        coreLogs: ["[core:out] set samplerate: 44100"],
        playerName: "Sonora-UI",
        isLms: true,
      );
      expect(diag.score, greaterThanOrEqualTo(85));
      expect(diag.checks.firstWhere((c) => c.label.contains("-a")).ok, isTrue);
      expect(diag.reportText, contains("bit-perfect"));
    });

    test("navidrome mode cannot be bit-perfect", () {
      final diag = buildAudioDiagnostic(
        params: const CoreParams(),
        audio: const AudioInfo(sampleRate: 44100),
        coreLogs: const [],
        playerName: "Sonora-UI",
        isLms: false,
      );
      expect(diag.score, lessThan(60));
      expect(diag.checks.first.ok, isFalse);
    });

    test("resample enabled flags the decisive switch", () {
      final diag = buildAudioDiagnostic(
        params: const CoreParams(allowResample: true, device: "2"),
        audio: const AudioInfo(sampleRate: 44100),
        coreLogs: const [],
        playerName: "Sonora-UI",
        isLms: true,
      );
      final sw = diag.checks.firstWhere((c) => c.label.contains("-a"));
      expect(sw.ok, isFalse);
      expect(sw.level, 2);
    });
  });
}
