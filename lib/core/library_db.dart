import "dart:convert";
import "dart:io";

import "package:sqflite_common_ffi/sqflite_ffi.dart";

/// Test hook. Production lives in Application Support, next to settings.json:
/// the app always owns that directory, so the mirror cannot fail to open
/// because of a stale root-owned Caches folder. Deleting it forces a re-sync.
String? sonoraLibraryDbPathOverride;

const int libraryDbSchemaVersion = 1;

bool _ffiConfigured = false;

void _configureFfi() {
  if (_ffiConfigured) return;
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  _ffiConfigured = true;
}

/// A valid SQLite file starts with this exact 16-byte magic. Checking it
/// before opening avoids noisy engine errors for a truncated/corrupt mirror.
bool _hasSqliteHeader(File file) {
  if (!file.existsSync()) return false;
  try {
    final handle = file.openSync();
    final head = handle.readSync(16);
    handle.closeSync();
    return head.length == 16 &&
        head[0] == 0x53 &&
        head[1] == 0x51 &&
        head[2] == 0x4c &&
        head[3] == 0x69 &&
        head[4] == 0x74 &&
        head[5] == 0x65 &&
        head[6] == 0x20 &&
        head[7] == 0x66 &&
        head[8] == 0x6f &&
        head[9] == 0x72 &&
        head[10] == 0x6d &&
        head[11] == 0x61 &&
        head[12] == 0x74 &&
        head[13] == 0x20 &&
        head[14] == 0x33 &&
        head[15] == 0x00;
  } catch (_) {
    return false;
  }
}

class LibrarySyncState {
  const LibrarySyncState({
    required this.serverId,
    required this.scanToken,
    required this.lastSyncMs,
    required this.albumCount,
    required this.songCount,
  });

  final String serverId;
  final String scanToken;
  final int lastSyncMs;
  final int albumCount;
  final int songCount;

  bool get hasSynced => lastSyncMs > 0;

  Map<String, dynamic> toJson() => <String, dynamic>{
    "serverId": serverId,
    "scanToken": scanToken,
    "lastSyncMs": lastSyncMs,
    "albumCount": albumCount,
    "songCount": songCount,
  };

  static LibrarySyncState fromRow(Map<String, dynamic> row) => LibrarySyncState(
    serverId: (row["server_id"] ?? "").toString(),
    scanToken: (row["scan_token"] ?? "").toString(),
    lastSyncMs: int.tryParse((row["last_sync_ms"] ?? 0).toString()) ?? 0,
    albumCount: int.tryParse((row["album_count"] ?? 0).toString()) ?? 0,
    songCount: int.tryParse((row["song_count"] ?? 0).toString()) ?? 0,
  );
}

class LibraryDbStats {
  const LibraryDbStats({
    required this.albums,
    required this.songs,
    required this.artists,
    required this.genres,
    required this.servers,
    required this.bytes,
  });

  final int albums;
  final int songs;
  final int artists;
  final int genres;
  final int servers;
  final int bytes;

  Map<String, dynamic> toJson() => <String, dynamic>{
    "albums": albums,
    "songs": songs,
    "artists": artists,
    "genres": genres,
    "servers": servers,
    "bytes": bytes,
  };
}

/// A per-server entity mirror for library metadata. Cover art and audio are
/// deliberately NOT stored here: they have their own caches with their own
/// retention rules. The mirror is keyed by sync generation, not by wall clock:
/// if the server scan token has not changed, local rows are authoritative.
class LibraryDb {
  LibraryDb({String? path}) : _explicitPath = path;

  final String? _explicitPath;
  Database? _db;
  String? _openedPath;
  Future<Database>? _opening;

  String get path =>
      _explicitPath ??
      sonoraLibraryDbPathOverride ??
      "${Platform.environment["HOME"] ?? ""}/Library/Application Support/Sonora/LibraryMirror/library.sqlite";

  Future<Database> _database() async {
    final existing = _db;
    if (existing != null && existing.isOpen && _openedPath == path) {
      return existing;
    }
    if (existing != null && existing.isOpen) {
      await existing.close();
      _db = null;
    }
    final opening = _opening;
    if (opening != null) return opening;
    final future = _open();
    _opening = future;
    try {
      return await future;
    } finally {
      _opening = null;
    }
  }

  Future<void> _quarantine(File file) async {
    try {
      if (file.existsSync()) {
        await file.rename(
          "$path.corrupt.${DateTime.now().millisecondsSinceEpoch}",
        );
      }
    } catch (_) {}
  }

  Future<Database> _open() async {
    _configureFfi();
    final file = File(path);
    await file.parent.create(recursive: true);
    // Pre-flight the magic so a corrupt mirror never reaches the engine.
    if (file.existsSync() && !_hasSqliteHeader(file)) {
      await _quarantine(file);
    }
    try {
      final db = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: libraryDbSchemaVersion,
          onConfigure: (d) async {
            await d.execute("PRAGMA foreign_keys = ON");
          },
          onCreate: _createSchema,
          onUpgrade: (d, oldVersion, newVersion) async {
            await _dropSchema(d);
            await _createSchema(d, newVersion);
          },
        ),
      );
      _db = db;
      _openedPath = path;
      return db;
    } catch (_) {
      // A corrupt mirror must never break startup. Quarantine it and retry
      // once with an empty database; the next sync repopulates it.
      await _quarantine(file);
      final db = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: libraryDbSchemaVersion,
          onCreate: _createSchema,
        ),
      );
      _db = db;
      _openedPath = path;
      return db;
    }
  }

  Future<void> _dropSchema(Database db) async {
    await db.execute("DROP TABLE IF EXISTS songs");
    await db.execute("DROP TABLE IF EXISTS albums");
    await db.execute("DROP TABLE IF EXISTS artists");
    await db.execute("DROP TABLE IF EXISTS genres");
    await db.execute("DROP TABLE IF EXISTS sync_meta");
  }

  Future<void> _createSchema(Database db, int version) async {
    final batch = db.batch();
    batch.execute(
      "CREATE TABLE IF NOT EXISTS sync_meta ("
      "server_id TEXT PRIMARY KEY, "
      "scan_token TEXT NOT NULL DEFAULT '', "
      "last_sync_ms INTEGER NOT NULL DEFAULT 0, "
      "album_count INTEGER NOT NULL DEFAULT 0, "
      "song_count INTEGER NOT NULL DEFAULT 0)",
    );
    batch.execute(
      "CREATE TABLE IF NOT EXISTS albums ("
      "server_id TEXT NOT NULL, "
      "id TEXT NOT NULL, "
      "data TEXT NOT NULL, "
      "updated_ms INTEGER NOT NULL DEFAULT 0, "
      "PRIMARY KEY (server_id, id))",
    );
    batch.execute(
      "CREATE INDEX IF NOT EXISTS albums_server_idx ON albums (server_id)",
    );
    batch.execute(
      "CREATE TABLE IF NOT EXISTS songs ("
      "server_id TEXT NOT NULL, "
      "id TEXT NOT NULL, "
      "album_id TEXT NOT NULL DEFAULT '', "
      "data TEXT NOT NULL, "
      "PRIMARY KEY (server_id, id))",
    );
    batch.execute(
      "CREATE INDEX IF NOT EXISTS songs_album_idx ON songs (server_id, album_id)",
    );
    batch.execute(
      "CREATE TABLE IF NOT EXISTS artists ("
      "server_id TEXT NOT NULL, "
      "id TEXT NOT NULL, "
      "data TEXT NOT NULL, "
      "PRIMARY KEY (server_id, id))",
    );
    batch.execute(
      "CREATE INDEX IF NOT EXISTS artists_server_idx ON artists (server_id)",
    );
    batch.execute(
      "CREATE TABLE IF NOT EXISTS genres ("
      "server_id TEXT NOT NULL, "
      "name TEXT NOT NULL, "
      "data TEXT NOT NULL, "
      "PRIMARY KEY (server_id, name))",
    );
    batch.execute(
      "CREATE INDEX IF NOT EXISTS genres_server_idx ON genres (server_id)",
    );
    await batch.commit(noResult: true);
  }

  /// Replace one server's snapshot atomically. Used by the first sync and by
  /// forced full re-sync; `keepIds` lets callers prune rows the server no
  /// longer reports while preserving rows refreshed incrementally.
  Future<void> replaceServer(
    String serverId, {
    required List<Map<String, dynamic>> albums,
    List<Map<String, dynamic>> songs = const <Map<String, dynamic>>[],
    List<Map<String, dynamic>> artists = const <Map<String, dynamic>>[],
    List<Map<String, dynamic>> genres = const <Map<String, dynamic>>[],
    String scanToken = "",
    int? lastSyncMs,
    Set<String>? albumIds,
    Set<String>? songIds,
    bool keepArtists = false,
    bool keepGenres = false,
  }) async {
    final db = await _database();
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      final batch = txn.batch();
      batch.delete("albums", where: "server_id = ?", whereArgs: <Object>[serverId]);
      batch.delete("songs", where: "server_id = ?", whereArgs: <Object>[serverId]);
      if (!keepArtists) {
        batch.delete("artists", where: "server_id = ?", whereArgs: <Object>[serverId]);
      }
      if (!keepGenres) {
        batch.delete("genres", where: "server_id = ?", whereArgs: <Object>[serverId]);
      }
      for (final album in albums) {
        final id = (album["id"] ?? "").toString();
        if (id.isEmpty) continue;
        batch.insert("albums", <String, Object?>{
          "server_id": serverId,
          "id": id,
          "data": jsonEncode(album),
          "updated_ms": now,
        });
      }
      for (final song in songs) {
        final id = (song["id"] ?? "").toString();
        if (id.isEmpty) continue;
        batch.insert("songs", <String, Object?>{
          "server_id": serverId,
          "id": id,
          "album_id": (song["albumId"] ?? "").toString(),
          "data": jsonEncode(song),
        });
      }
      for (final artist in artists) {
        final id = (artist["id"] ?? "").toString();
        if (id.isEmpty) continue;
        batch.insert("artists", <String, Object?>{
          "server_id": serverId,
          "id": id,
          "data": jsonEncode(artist),
        });
      }
      for (final genre in genres) {
        final name = (genre["name"] ?? "").toString();
        if (name.isEmpty) continue;
        batch.insert("genres", <String, Object?>{
          "server_id": serverId,
          "name": name,
          "data": jsonEncode(genre),
        });
      }
      batch.insert(
        "sync_meta",
        <String, Object?>{
          "server_id": serverId,
          "scan_token": scanToken,
          "last_sync_ms": lastSyncMs ?? now,
          "album_count": albumIds?.length ?? albums.length,
          "song_count": songIds?.length ?? songs.length,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await batch.commit(noResult: true);
    });
  }

  /// Upsert changed albums and optionally prune IDs absent from `keepIds`.
  /// Returns the number of albums written.
  Future<int> upsertAlbums(
    String serverId,
    List<Map<String, dynamic>> albums, {
    Set<String>? keepIds,
    String? scanToken,
    int? lastSyncMs,
  }) async {
    final db = await _database();
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final album in albums) {
        final id = (album["id"] ?? "").toString();
        if (id.isEmpty) continue;
        batch.insert(
          "albums",
          <String, Object?>{
            "server_id": serverId,
            "id": id,
            "data": jsonEncode(album),
            "updated_ms": now,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      if (keepIds != null) {
        final existing = await txn.query(
          "albums",
          columns: <String>["id"],
          where: "server_id = ?",
          whereArgs: <Object>[serverId],
        );
        for (final row in existing) {
          final id = (row["id"] ?? "").toString();
          if (id.isNotEmpty && !keepIds.contains(id)) {
            batch.delete(
              "albums",
              where: "server_id = ? AND id = ?",
              whereArgs: <Object>[serverId, id],
            );
          }
        }
      }
      final state = await _readState(txn, serverId);
      final count = keepIds?.length ??
          state?.albumCount ??
          albums.length;
      batch.insert(
        "sync_meta",
        <String, Object?>{
          "server_id": serverId,
          "scan_token": scanToken ?? state?.scanToken ?? "",
          "last_sync_ms": lastSyncMs ?? now,
          "album_count": count,
          "song_count": state?.songCount ?? 0,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await batch.commit(noResult: true);
    });
    return albums.length;
  }

  Future<LibrarySyncState?> _readState(
    DatabaseExecutor executor,
    String serverId,
  ) async {
    final rows = await executor.query(
      "sync_meta",
      where: "server_id = ?",
      whereArgs: <Object>[serverId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return LibrarySyncState.fromRow(rows.first);
  }

  Future<LibrarySyncState?> syncState(String serverId) async {
    final db = await _database();
    return _readState(db, serverId);
  }

  Future<List<Map<String, dynamic>>> readAlbums(String serverId) async {
    final db = await _database();
    final rows = await db.query(
      "albums",
      columns: <String>["data"],
      where: "server_id = ?",
      whereArgs: <Object>[serverId],
      orderBy: "ROWID ASC",
    );
    return rows
        .map((r) => jsonDecode((r["data"] ?? "{}").toString()) as Map<String, dynamic>)
        .toList();
  }

  Future<List<Map<String, dynamic>>> readSongs(
    String serverId, {
    String albumId = "",
  }) async {
    final db = await _database();
    final rows = await db.query(
      "songs",
      columns: <String>["data"],
      where: albumId.isEmpty
          ? "server_id = ?"
          : "server_id = ? AND album_id = ?",
      whereArgs: albumId.isEmpty
          ? <Object>[serverId]
          : <Object>[serverId, albumId],
      orderBy: "ROWID ASC",
    );
    return rows
        .map((r) => jsonDecode((r["data"] ?? "{}").toString()) as Map<String, dynamic>)
        .toList();
  }

  Future<List<Map<String, dynamic>>> readArtists(String serverId) async {
    final db = await _database();
    final rows = await db.query(
      "artists",
      columns: <String>["data"],
      where: "server_id = ?",
      whereArgs: <Object>[serverId],
      orderBy: "ROWID ASC",
    );
    return rows
        .map((r) => jsonDecode((r["data"] ?? "{}").toString()) as Map<String, dynamic>)
        .toList();
  }

  Future<List<Map<String, dynamic>>> readGenres(String serverId) async {
    final db = await _database();
    final rows = await db.query(
      "genres",
      columns: <String>["data"],
      where: "server_id = ?",
      whereArgs: <Object>[serverId],
      orderBy: "ROWID ASC",
    );
    return rows
        .map((r) => jsonDecode((r["data"] ?? "{}").toString()) as Map<String, dynamic>)
        .toList();
  }

  /// Metadata only. Does not touch audio or lyrics caches.
  Future<int> clearMetadata({String? serverId}) async {
    final db = await _database();
    final where = serverId == null ? null : "server_id = ?";
    final args = serverId == null ? null : <Object>[serverId];
    var removed = 0;
    for (final table in <String>["songs", "albums", "artists", "genres"]) {
      removed += await db.delete(table, where: where, whereArgs: args);
    }
    await db.delete("sync_meta", where: where, whereArgs: args);
    return removed;
  }

  Future<LibraryDbStats> stats() async {
    final db = await _database();
    Future<int> count(String table) async {
      final rows = await db.query(table, columns: <String>["COUNT(*) AS n"]);
      return int.tryParse((rows.first["n"] ?? 0).toString()) ?? 0;
    }

    final albums = await count("albums");
    final songs = await count("songs");
    final artists = await count("artists");
    final genres = await count("genres");
    final servers = await count("sync_meta");
    var bytes = 0;
    try {
      final file = File(path);
      if (file.existsSync()) bytes = file.lengthSync();
    } catch (_) {}
    return LibraryDbStats(
      albums: albums,
      songs: songs,
      artists: artists,
      genres: genres,
      servers: servers,
      bytes: bytes,
    );
  }

  Future<void> close() async {
    final db = _db;
    _db = null;
    if (db != null && db.isOpen) await db.close();
  }
}

final LibraryDb libraryDb = LibraryDb();
