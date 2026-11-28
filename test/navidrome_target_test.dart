import "package:flutter_test/flutter_test.dart";
import "package:sonora/core/services.dart";
import "package:sonora/navidrome/subsonic.dart";
import "package:sonora/lyrics/online.dart";

void main() {
  const auth = SubsonicAuth(
    user: "u",
    password: "p",
    salt: "s",
    client: "Sonora",
  );

  test("NavidromeTarget 内网地址默认 http", () {
    final target = NavidromeTarget(host: "192.168.1.9:4533", auth: auth);
    expect(target.baseUrl, "http://192.168.1.9:4533/rest");
  });

  test("NavidromeTarget 外网域名支持 https 与自定义端口", () {
    expect(
      NavidromeTarget(host: "https://music.example.com", auth: auth).baseUrl,
      "https://music.example.com/rest",
    );
    expect(
      NavidromeTarget(
        host: "https://music.example.com:8443",
        auth: auth,
      ).baseUrl,
      "https://music.example.com:8443/rest",
    );
  });

  test("搜索结果标签包含艺人与专辑", () {
    const hit = LyricHit(
      kind: "qq",
      provider: "QQ 音乐",
      id: "mid",
      title: "海阔天空",
      artist: "BEYOND",
      album: "乐与怒",
    );
    expect(hit.label, contains("BEYOND"));
    expect(hit.label, contains("乐与怒"));
  });
}
