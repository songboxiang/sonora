// Manual headless check for on-demand metadata scraping (network required).
import "dart:io";

import "package:sonora/core/scraper.dart";
import "package:sonora/core/services.dart";

Future<void> main() async {
  final data = await scrapeMetadata(
    artist: "Adele",
    album: "21",
    title: "Rolling in the Deep",
    force: true,
  );
  stdout.writeln("source=${data.source}");
  stdout.writeln("artistBio=${data.artistBio.length} chars");
  stdout.writeln("albumNote=${data.albumNote.length} chars");
  stdout.writeln("trackNote=${data.trackNote}");
  stdout.writeln("avatar=${data.artistImageUrl}");
  closeHttpClient();
}
