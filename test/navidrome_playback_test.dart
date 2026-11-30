import "package:flutter_test/flutter_test.dart";

import "package:sonora/core/models.dart";
import "package:sonora/navidrome/playback.dart";

void main() {
  group("NavidromeQueue.nextIndex", () {
    test("loopAll advances in order and wraps at the end", () {
      expect(
        NavidromeQueue.nextIndex(
          current: 0,
          length: 3,
          mode: PlayMode.loopAll,
        ),
        1,
      );
      expect(
        NavidromeQueue.nextIndex(
          current: 2,
          length: 3,
          mode: PlayMode.loopAll,
        ),
        0,
      );
    });

    test("sequential stops after the last track", () {
      expect(
        NavidromeQueue.nextIndex(
          current: 1,
          length: 3,
          mode: PlayMode.sequential,
        ),
        2,
      );
      expect(
        NavidromeQueue.nextIndex(
          current: 2,
          length: 3,
          mode: PlayMode.sequential,
        ),
        -1,
      );
    });

    test("shuffle never repeats the current track", () {
      expect(
        NavidromeQueue.nextIndex(
          current: 1,
          length: 4,
          mode: PlayMode.shuffle,
          random: 1,
        ),
        2,
      );
      expect(
        NavidromeQueue.nextIndex(
          current: 1,
          length: 4,
          mode: PlayMode.shuffle,
          random: 0,
        ),
        0,
      );
    });
  });

  group("NavidromeQueue.duration", () {
    test("decoded duration wins for the current track", () {
      expect(
        NavidromeQueue.duration(
          decoded: 245,
          tag: 180,
          decodedBelongsToTrack: true,
        ),
        245,
      );
    });

    test("stale decoded duration cannot shorten the slider", () {
      expect(
        NavidromeQueue.duration(
          decoded: 180,
          tag: 245,
          decodedBelongsToTrack: false,
        ),
        245,
      );
    });

    test("falls back to decoded duration when no tag exists", () {
      expect(
        NavidromeQueue.duration(
          decoded: 245,
          tag: 0,
          decodedBelongsToTrack: false,
        ),
        245,
      );
    });
  });
}
