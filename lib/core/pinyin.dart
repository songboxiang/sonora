import "package:lpinyin/lpinyin.dart";

final Map<String, String> _initialCache = <String, String>{};

/// A–Z for Latin letters and Chinese pinyin initials; "#" for digits,
/// punctuation and characters that cannot be transliterated.
///
/// Results are cached because the library grid asks for the initial of every
/// album/artist/genre on every rebuild.
String initialLetter(String value) {
  final key = value.trim();
  if (key.isEmpty) return "#";
  final cached = _initialCache[key];
  if (cached != null) return cached;

  final first = key.substring(0, 1);
  final upper = first.toUpperCase();
  String result;
  if (RegExp(r"^[A-Z]$").hasMatch(upper)) {
    result = upper;
  } else if (ChineseHelper.isChinese(first)) {
    var pinyin = "";
    try {
      pinyin = PinyinHelper.getFirstWordPinyin(first);
    } catch (_) {}
    final letter = pinyin.isEmpty ? "" : pinyin.substring(0, 1).toUpperCase();
    result = RegExp(r"^[A-Z]$").hasMatch(letter) ? letter : "#";
  } else {
    result = "#";
  }
  _initialCache[key] = result;
  return result;
}
