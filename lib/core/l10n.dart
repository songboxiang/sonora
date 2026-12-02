import "package:flutter/foundation.dart";

import "../l10n/en.dart";
import "../l10n/ja.dart";
import "../l10n/ko.dart";

/// Supported interface languages. Chinese is the source language: every
/// translatable string is keyed by its original Chinese text, so an empty
/// translation entry always falls back to readable Chinese.
enum AppLocale { zh, en, ja, ko }

extension AppLocaleX on AppLocale {
  String get code => switch (this) {
    AppLocale.zh => "zh",
    AppLocale.en => "en",
    AppLocale.ja => "ja",
    AppLocale.ko => "ko",
  };

  String get nativeName => switch (this) {
    AppLocale.zh => "简体中文",
    AppLocale.en => "English",
    AppLocale.ja => "日本語",
    AppLocale.ko => "한국어",
  };

  static AppLocale fromCode(String code) {
    return switch (code) {
      "en" => AppLocale.en,
      "ja" => AppLocale.ja,
      "ko" => AppLocale.ko,
      _ => AppLocale.zh,
    };
  }
}

/// Global locale notifier. The root widget rebuilds when this changes, so
/// switching language takes effect immediately without restarting the app.
final ValueNotifier<AppLocale> appLocaleNotifier =
    ValueNotifier<AppLocale>(AppLocale.zh);

/// Translate a source string into the active locale.
///
/// `args` fill `{0}`, `{1}`, ... placeholders. Professional terms that users
/// are used to seeing verbatim (squeezelite, bit-perfect, DoP, SoLoud) are
/// intentionally left untranslated in every table.
String tr(String key, [List<Object?> args = const <Object?>[]]) {
  final table = switch (appLocaleNotifier.value) {
    AppLocale.zh => const <String, String>{},
    AppLocale.en => enStrings,
    AppLocale.ja => jaStrings,
    AppLocale.ko => koStrings,
  };
  var text = table[key] ?? key;
  for (var i = 0; i < args.length; i++) {
    text = text.replaceAll("{$i}", args[i].toString());
  }
  return text;
}

/// All source strings that have been extracted for translation. Used by tests
/// to guard against a locale table drifting out of sync with the UI.
Set<String> get translatedKeys => <String>{
  ...enStrings.keys,
  ...jaStrings.keys,
  ...koStrings.keys,
};
