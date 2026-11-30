// Pure helpers for LMS synchronized playback (multi-room / sync groups).
//
// Verified against the Lyrion CLI reference:
//  - `sync ?` on a player returns the ids it is synced with, comma separated;
//    `-` means not synced.
//  - `sync <id>` issued on the master adds `<id>` to the master's group.
//  - `sync -` issued on a player removes it from any group.
//  - `syncgroups ?` lists all groups as `sync_members` + `sync_member_names`.
//
// Kept free of Flutter/IO so the command shapes and parsers are unit-testable.

// Build the JSON-RPC params that add [slaveId] into the group of [masterId].
List<dynamic> lmsSyncAddParams(String masterId, String slaveId) =>
    <dynamic>[masterId, <dynamic>["sync", slaveId]];

/// Build the params that remove [playerId] from its sync group.
List<dynamic> lmsSyncRemoveParams(String playerId) =>
    <dynamic>[playerId, <dynamic>["sync", "-"]];

/// Build the params that query which players [playerId] is synced with.
List<dynamic> lmsSyncQueryParams(String playerId) =>
    <dynamic>[playerId, <dynamic>["sync", "?"]];

/// Params for listing every sync group on the server.
List<dynamic> get lmsSyncGroupsParams =>
    <dynamic>["", <dynamic>["syncgroups", "?"]];

Map<String, dynamic> _result(Map<String, dynamic> root) {
  final r = root["result"];
  if (r is Map<String, dynamic>) return r;
  if (r is Map) return Map<String, dynamic>.from(r);
  return <String, dynamic>{};
}

/// Parse a `sync ?` response into the list of player ids in the same group.
/// A lone `-` (or empty) means the player is not synced.
List<String> parseSyncQuery(Map<String, dynamic> root) {
  final raw = _result(root)["sync"]?.toString().trim() ?? "";
  if (raw.isEmpty || raw == "-") return <String>[];
  return raw
      .split(",")
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty && s != "-")
      .toList();
}

/// A single sync group parsed from `syncgroups ?`.
class SyncGroup {
  const SyncGroup({required this.members, this.names = const <String>[]});
  final List<String> members;
  final List<String> names;
}

/// Parse `syncgroups ?`. LMS returns comma-joined ids and display names;
/// names are percent-encoded and may carry a leading space.
List<SyncGroup> parseSyncGroups(Map<String, dynamic> root) {
  final r = _result(root);
  final membersRaw = r["sync_members"]?.toString() ?? "";
  final namesRaw = r["sync_member_names"]?.toString() ?? "";
  final groupIdStrings = membersRaw
      .split("|")
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
  final groupNameStrings = namesRaw
      .split("|")
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
  final groups = <SyncGroup>[];
  for (var i = 0; i < groupIdStrings.length; i++) {
    final ids = groupIdStrings[i]
        .split(",")
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && s != "-")
        .toList();
    if (ids.isEmpty) continue;
    var names = <String>[];
    if (i < groupNameStrings.length) {
      names = groupNameStrings[i]
          .split(",")
          .map((s) => s.trim())
          .map((s) {
            try {
              return Uri.decodeComponent(s);
            } catch (_) {
              return s;
            }
          })
          .where((s) => s.isNotEmpty && s != "-")
          .toList();
    }
    groups.add(SyncGroup(members: ids, names: names));
  }
  return groups;
}

/// Return the ids that share a group with [playerId], using all groups.
List<String> syncPeers(List<SyncGroup> groups, String playerId) {
  for (final group in groups) {
    if (group.members.contains(playerId)) {
      return group.members.where((id) => id != playerId).toList();
    }
  }
  return <String>[];
}
