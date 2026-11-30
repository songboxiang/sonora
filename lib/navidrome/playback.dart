import "dart:math";

import "../core/models.dart";

/// Queue policy for Navidrome playback.
///
/// Navidrome streams one URL at a time through `AudioPlayer.setUrl`, so
/// just_audio's `LoopMode.all` and shuffle cannot advance our own song list —
/// with a single item they behave exactly like repeat-one. Keeping the policy
/// here makes it testable without an audio engine and lets the engine handle
/// only the one mode it can enforce reliably.
class NavidromeQueue {
  const NavidromeQueue._();

  /// Index of the track to play after the current one finishes.
  /// Returns -1 when sequential playback should stop at the end of the queue.
  ///
  /// [random] is injectable so shuffle behaviour can be verified in tests.
  static int nextIndex({
    required int current,
    required int length,
    required PlayMode mode,
    int random = -1,
  }) {
    if (length <= 0) return -1;
    final here = current < 0 || current >= length ? 0 : current;
    if (mode == PlayMode.shuffle && length > 1) {
      final r = random < 0
          ? Random().nextInt(length - 1)
          : random % (length - 1);
      return r >= here ? r + 1 : r;
    }
    final next = here + 1;
    if (mode == PlayMode.sequential && next >= length) return -1;
    return next % length;
  }

  /// Duration shown by the player.
  ///
  /// The decoded stream duration is authoritative. A Navidrome transcode can
  /// carry a tag duration shorter than the real audio, which made the slider
  /// and time hit 100% while the song was still playing. The server tag is
  /// only a fallback while the decoded value for the new track is pending.
  static int duration({
    required int? decoded,
    required int tag,
    required bool decodedBelongsToTrack,
  }) {
    if (decodedBelongsToTrack && decoded != null && decoded > 0) return decoded;
    if (tag > 0) return tag;
    return decoded != null && decoded > 0 ? decoded : 0;
  }
}
