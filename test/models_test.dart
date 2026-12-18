import 'package:echo_music/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Song', () {
    test('durationLabel 格式化', () {
      const song = Song(
        id: '1',
        title: '星辰之歌',
        artist: '林晚舟',
        album: '星辰专辑',
        duration: Duration(minutes: 3, seconds: 5),
        source: PlatformSource.qq,
        coverSeed: 1,
      );
      expect(song.durationLabel, '3:05');
    });

    test('相等性按 id', () {
      const a = Song(
        id: '1',
        title: 'a',
        artist: 'x',
        album: 'y',
        duration: Duration(minutes: 1),
        source: PlatformSource.qq,
        coverSeed: 1,
      );
      const b = Song(
        id: '1',
        title: 'b',
        artist: 'x',
        album: 'y',
        duration: Duration(minutes: 2),
        source: PlatformSource.netease,
        coverSeed: 2,
      );
      expect(a, equals(b));
    });
  });

  test('PlatformSource 三平台齐全', () {
    expect(PlatformSource.values.length, 3);
    expect(
      PlatformSource.values.map((s) => s.label),
      containsAll(['QQ音乐', '网易云音乐', '酷狗音乐']),
    );
  });
}
