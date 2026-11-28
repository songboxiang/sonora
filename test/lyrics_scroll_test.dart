// 歌词自动滚动的居中/边界计算（纯函数，避免依赖真实播放轮询）。
import "package:flutter_test/flutter_test.dart";
import "package:sonora/core/lyrics.dart";

void main() {
  test("内容不足一屏时保持顶部", () {
    expect(lyricCenteredOffset(0, 32, 200, 0), 0);
    expect(lyricCenteredOffset(5, 32, 200, 0), 0);
  });

  test("中段歌词停在视窗中央", () {
    expect(
      lyricCenteredOffset(10, 32, 200, 1000),
      10 * 32 - 200 / 2 + 32 / 2,
    );
  });

  test("尾部歌词钳制到最大滚动位置", () {
    expect(lyricCenteredOffset(40, 32, 200, 500), 500);
  });

  test("无效索引或视窗返回零", () {
    expect(lyricCenteredOffset(-1, 32, 200, 1000), 0);
    expect(lyricCenteredOffset(3, 32, 0, 1000), 0);
  });
}
