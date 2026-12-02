import "package:flutter_test/flutter_test.dart";
import "package:sonora/core/library_db.dart";
import "package:sonora/core/library_sync.dart";
import "package:sonora/navidrome/subsonic.dart";

void main() {
  NavidromeScanStatus remote({
    String token = "t1",
    bool reachable = true,
  }) =>
      NavidromeScanStatus(
        token: token,
        count: 3,
        scanning: false,
        reachable: reachable,
      );

  LibrarySyncState local({
    String token = "t1",
    int lastSyncMs = 1000,
  }) =>
      LibrarySyncState(
        serverId: "s",
        scanToken: token,
        lastSyncMs: lastSyncMs,
        albumCount: 2,
        songCount: 0,
      );

  test("parseScanStatus extracts scan token and count", () {
    final status = parseScanStatus(<String, dynamic>{
      "subsonic-response": <String, dynamic>{
        "status": "ok",
        "scanStatus": <String, dynamic>{
          "scanning": false,
          "lastScan": 1764700000,
          "count": 321,
        },
      },
    });
    expect(status.reachable, isTrue);
    expect(status.token, "1764700000");
    expect(status.count, 321);
    expect(status.scanning, isFalse);
  });

  test("shouldSyncLibrary reuses an unchanged server token", () {
    expect(shouldSyncLibrary(local(), remote()), isFalse);
    expect(shouldSyncLibrary(local(), remote(token: "t2")), isTrue);
    expect(shouldSyncLibrary(null, remote()), isTrue);
    expect(shouldSyncLibrary(local(), remote(reachable: false)), isFalse);
    expect(shouldSyncLibrary(local(), remote(token: "")), isFalse);
    expect(shouldSyncLibrary(local(), remote(), force: true), isTrue);
  });

  test("librarySyncLabel describes the mirror state", () {
    expect(librarySyncLabel(null), contains("尚未同步"));
    expect(librarySyncLabel(local()), contains("2 张专辑"));
    expect(librarySyncLabel(local(), syncing: true), "正在同步元数据…");
  });
}
