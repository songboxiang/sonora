import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:sonora/core/library_db.dart";
import "package:sonora/core/l10n.dart";
import "package:sonora/core/lyric_cache.dart";
import "package:sonora/core/metadata_cache.dart";
import "package:sonora/core/settings.dart";
import "package:sonora/main.dart";
import "package:sonora/navidrome/cache.dart";

void main() {
  late Directory testHome;

  setUp(() {
    sonoraAutoRestore = false;
    testHome = Directory.systemTemp.createTempSync("sonora-i18n-ui");
    sonoraSettingsPathOverride = "${testHome.path}/settings.json";
    sonoraCachePathOverride = "${testHome.path}/metadata.json";
    sonoraAudioCachePathOverride = "${testHome.path}/audio";
    sonoraLyricCachePathOverride = "${testHome.path}/lyrics.json";
    sonoraLibraryDbPathOverride = "${testHome.path}/library.sqlite";
    appLocaleNotifier.value = AppLocale.zh;
  });

  tearDown(() {
    appLocaleNotifier.value = AppLocale.zh;
    sonoraSettingsPathOverride = null;
    sonoraCachePathOverride = null;
    sonoraAudioCachePathOverride = null;
    sonoraLyricCachePathOverride = null;
    sonoraLibraryDbPathOverride = null;
    if (testHome.existsSync()) testHome.deleteSync(recursive: true);
  });

  testWidgets("switching locale updates the interface immediately", (tester) async {
    await tester.pumpWidget(const SonoraApp());
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip("设置"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("语言"));
    await tester.pumpAndSettle();
    expect(find.text("界面语言"), findsWidgets);

    appLocaleNotifier.value = AppLocale.en;
    await tester.pumpAndSettle();
    expect(find.text("Interface Language"), findsWidgets);
    expect(find.text("Language"), findsWidgets);

    appLocaleNotifier.value = AppLocale.ja;
    await tester.pumpAndSettle();
    expect(find.text("表示言語"), findsWidgets);
    expect(find.text("言語"), findsWidgets);

    appLocaleNotifier.value = AppLocale.ko;
    await tester.pumpAndSettle();
    expect(find.text("인터페이스 언어"), findsWidgets);
    expect(find.text("언어"), findsWidgets);
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
  });
}
