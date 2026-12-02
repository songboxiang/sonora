import "library_db.dart";
import "../navidrome/subsonic.dart";

/// Pure sync decision. The mirror is reused whenever the server reports the
/// same scan token; an unreachable server never discards a local snapshot.
/// Kept outside the widget layer so it can be unit-tested exhaustively.
bool shouldSyncLibrary(
  LibrarySyncState? local,
  NavidromeScanStatus remote, {
  bool force = false,
}) {
  if (force) return true;
  if (local == null || !local.hasSynced) return true;
  if (!remote.reachable) return false;
  if (remote.token.isEmpty) return false;
  return local.scanToken != remote.token;
}

/// Human-readable sync summary used in the library status line.
String librarySyncLabel(LibrarySyncState? state, {bool syncing = false}) {
  if (syncing) return "正在同步元数据…";
  if (state == null || !state.hasSynced) return "本地镜像 · 尚未同步";
  final time = DateTime.fromMillisecondsSinceEpoch(state.lastSyncMs);
  final stamp =
      "${time.month.toString().padLeft(2, "0")}-${time.day.toString().padLeft(2, "0")} "
      "${time.hour.toString().padLeft(2, "0")}:${time.minute.toString().padLeft(2, "0")}";
  return "本地镜像 · $stamp · ${state.albumCount} 张专辑";
}
