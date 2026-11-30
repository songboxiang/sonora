import 'package:flutter_test/flutter_test.dart';
import 'package:sonora/core/models.dart';
import 'package:sonora/lms/library.dart';
import 'package:sonora/lms/protocol.dart';

void main() {
  group('LMS repeat mapping stays consistent', () {
    test('all UI modes map to verified LMS repeat values', () {
      expect(lmsRepeatForPlayMode(PlayMode.sequential), 0);
      expect(lmsRepeatForPlayMode(PlayMode.loopOne), 1);
      expect(lmsRepeatForPlayMode(PlayMode.loopAll), 2);
      expect(lmsRepeatForPlayMode(PlayMode.shuffle), 0);
      expect(lmsShuffleForPlayMode(PlayMode.shuffle), 1);
    });

    test('parsing a server status round-trips back to the same command', () {
      for (final mode in [
        PlayMode.sequential,
        PlayMode.loopOne,
        PlayMode.loopAll,
        PlayMode.shuffle,
      ]) {
        final repeat = lmsRepeatForPlayMode(mode);
        final shuffle = lmsShuffleForPlayMode(mode);
        final root = {
          'result': {
            'playlist repeat': '$repeat',
            'playlist shuffle': '$shuffle',
          }
        };
        expect(parseLmsPlayMode(root), mode, reason: 'mode=$mode');
        final commands = lmsModeCommands(repeat, shuffle);
        expect(commands[0], ['playlist', 'repeat', '$repeat']);
        expect(commands[1], ['playlist', 'shuffle', '$shuffle']);
      }
    });

    test('playlist load command keeps every track id in order', () {
      final cmd = lmsLoadTracksCommand(['4871', '4866'], playIndex: 1);
      expect(cmd, [
        'playlistcontrol',
        'cmd:load',
        'track_id:4871,4866',
        'play_index:1',
      ]);
    });
  });
}
