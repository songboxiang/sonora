import "dart:convert";

import "package:flutter_test/flutter_test.dart";
import "package:sonora/core/scraper.dart";

Map<String, dynamic> j(String raw) => jsonDecode(raw) as Map<String, dynamic>;

void main() {
  test("stripScrapedHtml removes scripts and normalises entities", () {
    final text = stripScrapedHtml(
      "<script>bad()</script><div>Hello&nbsp;<b>world</b><br/>again</div>",
    );
    expect(text, "Hello world\nagain");
  });

  test("parseDoubanSubjectIds picks the first music subject", () {
    final ids = parseDoubanSubjectIds(
      '<a href="https://search.douban.com/music/subject/123">x</a>'
      '<a href="https://music.douban.com/subject/2040621/">y</a>',
    );
    expect(ids, contains("2040621"));
  });

  test("parseDoubanSubject reads summary and reviewed artist", () {
    final data = parseDoubanSubject(
      '<span property="v:itemreviewed">Adele · 21</span>'
      '<span property="v:summary">  一张关于成长的专辑  </span>',
    );
    expect(data.artistBio, "Adele · 21");
    expect(data.albumNote, "一张关于成长的专辑");
  });

  test("parseMusicBrainzRecording builds a readable track note", () {
    final data = parseMusicBrainzRecording(j(
      '{"recordings":[{"title":"Hello","artist-credit":[{"artist":{"name":"Adele"}}],'
      '"releases":[{"title":"21"}],"tags":[{"name":"pop","count":3}]}]}',
    ));
    expect(data.artist, "Adele");
    expect(data.album, "21");
    expect(data.trackNote, contains("艺人：Adele"));
    expect(data.trackNote, contains("标签：pop"));
  });

  test("parseWikipediaSummary supplies bio and avatar", () {
    final data = parseWikipediaSummary(j(
      '{"title":"Adele","extract":"英国歌手。",'
      '"thumbnail":{"source":"https://example.com/adele.jpg"}}',
    ));
    expect(data.artistBio, "英国歌手。");
    expect(data.artistImageUrl, "https://example.com/adele.jpg");
  });

  test("merge fills blanks without overwriting server data", () {
    final a = ScrapedMetadata(albumNote: "服务器简介", source: "LMS");
    final b = ScrapedMetadata(
      albumNote: "网络简介",
      artistBio: "网络传记",
      source: "豆瓣",
    );
    final merged = a.merge(b);
    expect(merged.albumNote, "服务器简介");
    expect(merged.artistBio, "网络传记");
    expect(merged.source, contains("豆瓣"));
  });
}
