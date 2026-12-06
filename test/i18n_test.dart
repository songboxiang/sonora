import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:sonora/core/l10n.dart";
import "package:sonora/core/settings.dart";
import "package:sonora/l10n/en.dart";
import "package:sonora/l10n/ja.dart";
import "package:sonora/l10n/ko.dart";

void main() {
  tearDown(() {
    appLocaleNotifier.value = AppLocale.zh;
  });

  test("locale codes round-trip through settings", () {
    for (final locale in AppLocale.values) {
      expect(AppLocaleX.fromCode(locale.code), locale);
    }
    expect(AppLocaleX.fromCode("fr"), AppLocale.zh);
    final settings = AppSettings();
    expect(settings.localeCode, "zh");
    settings.localeCode = "ja";
    final restored = AppSettings.fromJson(settings.toJson());
    expect(restored.localeCode, "ja");
  });

  test("Chinese source text is used as the fallback key", () {
    appLocaleNotifier.value = AppLocale.zh;
    expect(tr("设置"), "设置");
    expect(tr("尚未收录的文案"), "尚未收录的文案");
  });

  test("all four locales translate core navigation", () {
    final expected = <AppLocale, String>{
      AppLocale.zh: "设置",
      AppLocale.en: "Settings",
      AppLocale.ja: "設定",
      AppLocale.ko: "설정",
    };
    for (final entry in expected.entries) {
      appLocaleNotifier.value = entry.key;
      expect(tr("设置"), entry.value);
    }
  });

  test("placeholders are filled from positional args", () {
    appLocaleNotifier.value = AppLocale.zh;
    expect(tr("{0} 首 · {1} 张", [12, 3]), "12 首 · 3 张");
  });

  test("translation tables share the same key set", () {
    // Every key present in one language should exist in the other two, so
    // switching locale never drops back to Chinese mid-screen.
    final en = enStrings.keys.toSet();
    final ja = jaStrings.keys.toSet();
    final ko = koStrings.keys.toSet();
    expect(en.difference(ja), isEmpty);
    expect(en.difference(ko), isEmpty);
    expect(ja.difference(ko), isEmpty);
  });

  test("every literal tr key in the app has a translation", () {
    // Guard against new UI copy being wired to tr() but forgotten in the
    // language tables, which silently drops back to Chinese for en/ja/ko.
    final used = <String>{};
    final re = RegExp(r'tr\(\s*"((?:[^"\\]|\\.)*)"');
    for (final entity in Directory("lib").listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith(".dart")) continue;
      if (entity.path.replaceAll("\\", "/").contains("/l10n/")) continue;
      final source = entity.readAsStringSync();
      for (final match in re.allMatches(source)) {
        // The scanner sees the source form of escaped newlines (\\n in the
        // file), while tr() receives the decoded key (\n). Normalize before
        // comparing so these keys do not look missing.
        used.add(match.group(1)!.replaceAll(r"\\n", r"\n").replaceAll(r"\n", "\n"));
      }
    }
    expect(used.difference(translatedKeys), isEmpty);
  });


  test("manual, server-form and library labels are translated", () {
    appLocaleNotifier.value = AppLocale.en;
    expect(tr("全部"), "All");
    expect(tr("选择服务器类型"), "Select server type");
    expect(tr("还没有歌单\n点右上角 + 新建"), contains("No playlists yet"));
    appLocaleNotifier.value = AppLocale.ja;
    expect(tr("服务器名称"), "サーバー名");
    expect(tr("频谱状态"), "スペクトル状態");
    appLocaleNotifier.value = AppLocale.ko;
    expect(tr("主机"), "호스트");
    expect(tr("专辑简介"), "앨범 소개");
  });


  test("playback mode labels and switch toast are translated", () {
    appLocaleNotifier.value = AppLocale.en;
    expect(tr("顺序播放"), "Sequential");
    expect(tr("列表循环"), "Repeat all");
    expect(tr("单曲循环"), "Repeat one");
    expect(tr("随机播放"), "Shuffle");
    expect(tr("播放模式：{0}", [tr("单曲循环")]), "Play mode: Repeat one");
    expect(tr("切换完成 · {0}", ["LMS"]), "Switched to LMS");
    appLocaleNotifier.value = AppLocale.ja;
    expect(tr("单曲循环"), "1 曲リピート");
    appLocaleNotifier.value = AppLocale.ko;
    expect(tr("随机播放"), "셔플");
  });

  test("professional terms are not translated", () {
    for (final locale in AppLocale.values.where((l) => l != AppLocale.zh)) {
      appLocaleNotifier.value = locale;
      expect(tr("界面语言说明"), contains("squeezelite"));
      expect(tr("界面语言说明"), contains("bit-perfect"));
      expect(tr("界面语言说明"), contains("DoP"));
    }
  });
}
