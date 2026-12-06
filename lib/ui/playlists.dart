import "dart:async";

import "package:flutter/material.dart";

import "../core/models.dart";
import "../core/l10n.dart";
import "sonora_theme.dart";

/// Saved-playlist manager shared by LMS and OpenSubsonic. All server calls are
/// injected by the caller so this widget has no knowledge of either protocol.
class PlaylistScaffold extends StatefulWidget {
  const PlaylistScaffold({
    super.key,
    required this.sourceLabel,
    required this.loadPlaylists,
    required this.loadTracks,
    required this.createPlaylist,
    required this.renamePlaylist,
    required this.deletePlaylist,
    required this.removeTrack,
    required this.playAll,
    required this.playFrom,
    this.onLog,
  });

  final String sourceLabel;
  final Future<List<PlaylistInfo>> Function() loadPlaylists;
  final Future<List<PlaylistEntry>> Function(PlaylistInfo playlist) loadTracks;
  final Future<String> Function(String name) createPlaylist;
  final Future<bool> Function(PlaylistInfo playlist, String newName)
      renamePlaylist;
  final Future<bool> Function(PlaylistInfo playlist) deletePlaylist;
  final Future<bool> Function(PlaylistInfo playlist, PlaylistEntry entry)
      removeTrack;
  final Future<void> Function(List<SongInfo> songs) playAll;
  /// Play the whole playlist starting from the tapped track, so the
  /// next/previous controls keep working inside the saved playlist.
  final Future<void> Function(List<SongInfo> songs, int startIndex)
      playFrom;
  final ValueChanged<String>? onLog;

  @override
  State<PlaylistScaffold> createState() => _PlaylistScaffoldState();
}

class _PlaylistScaffoldState extends State<PlaylistScaffold> {
  List<PlaylistInfo> _playlists = const <PlaylistInfo>[];
  PlaylistInfo? _selected;
  List<PlaylistEntry> _tracks = const <PlaylistEntry>[];
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  void _log(String message) => widget.onLog?.call(message);

  PlaylistInfo? _find(String id) {
    for (final p in _playlists) {
      if (p.id == id) return p;
    }
    return null;
  }

  Future<void> _refresh({String? keepId}) async {
    if (mounted) setState(() => _loading = true);
    final list = await widget.loadPlaylists();
    if (!mounted) return;
    final wanted = keepId ?? _selected?.id;
    setState(() {
      _playlists = list;
      _selected = wanted == null ? null : _find(wanted);
      _loading = false;
    });
    final current = _selected;
    if (current != null) await _open(current, refreshList: false);
  }

  Future<void> _open(PlaylistInfo playlist, {bool refreshList = true}) async {
    if (refreshList && mounted) setState(() => _loading = true);
    final tracks = await widget.loadTracks(playlist);
    if (!mounted) return;
    setState(() {
      _selected = playlist;
      _tracks = tracks;
      _loading = false;
    });
  }

  Future<String?> _askName({
    required String title,
    String initial = "",
  }) async {
    final controller = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: SonoraColors.surface,
        title: Text(title, style: const TextStyle(color: SonoraColors.text)),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: const TextStyle(color: SonoraColors.text),
          decoration: const InputDecoration(
            labelText: "歌单名称",
            labelStyle: TextStyle(color: SonoraColors.text3),
            enabledBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: SonoraColors.line),
            ),
          ),
          onSubmitted: (value) => Navigator.pop(ctx, value.trim()),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr("取消")),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: Text(tr("确定")),
          ),
        ],
      ),
    );
  }

  Future<void> _create() async {
    final name = await _askName(title: tr("新建歌单"));
    if (name == null || name.isEmpty) return;
    final id = await widget.createPlaylist(name);
    if (id.isEmpty) {
      _log("新建歌单失败");
      return;
    }
    await _refresh(keepId: id);
  }

  Future<void> _rename(PlaylistInfo playlist) async {
    final name = await _askName(title: tr("重命名歌单"), initial: playlist.name);
    if (name == null || name.isEmpty || name == playlist.name) return;
    final ok = await widget.renamePlaylist(playlist, name);
    _log(ok ? "歌单已重命名为 $name" : "重命名歌单失败");
    if (ok) await _refresh(keepId: playlist.id);
  }

  Future<void> _delete(PlaylistInfo playlist) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: SonoraColors.surface,
        title: const Text(
          "删除歌单",
          style: TextStyle(color: SonoraColors.text),
        ),
        content: Text(
          "确定要从服务器删除「${playlist.name}」吗？此操作不可撤销。",
          style: const TextStyle(color: SonoraColors.text2),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr("取消")),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr("删除")),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final done = await widget.deletePlaylist(playlist);
    _log(done ? "已删除歌单 ${playlist.name}" : "删除歌单失败");
    if (done) await _refresh();
  }

  Future<void> _remove(PlaylistEntry entry) async {
    final playlist = _selected;
    if (playlist == null) return;
    final ok = await widget.removeTrack(playlist, entry);
    _log(ok ? "已从歌单移除 ${entry.song.title}" : "移出歌单失败");
    if (ok) await _open(playlist, refreshList: false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: SonoraColors.background,
      appBar: AppBar(
        toolbarHeight: 44,
        automaticallyImplyLeading: false,
        leadingWidth: 92,
        leading: (ModalRoute.of(context)?.canPop ?? false)
            ? sonoraBackLeading()
            : null,
        titleSpacing: 0,
        title: Text(
          "歌单 · ${widget.sourceLabel}",
          style: SonoraType.displayOf(17).copyWith(fontWeight: FontWeight.w600),
        ),
        actions: <Widget>[
          IconButton(
            icon: const Icon(Icons.add, size: 18),
            tooltip: tr("新建歌单"),
            padding: EdgeInsets.zero,
            onPressed: () => unawaited(_create()),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SizedBox(
            width: 224,
            child: ColoredBox(
              color: SonoraColors.surface,
              child: _loading && _playlists.isEmpty
                  ? const Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : _playlists.isEmpty
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(12),
                            child: Text(
                              "还没有歌单\n点右上角 + 新建",
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                color: SonoraColors.text3,
                              ),
                            ),
                          ),
                        )
                      : ListView.builder(
                          itemCount: _playlists.length,
                          itemBuilder: (context, i) {
                            final p = _playlists[i];
                            final active = p.id == _selected?.id;
                            return ListTile(
                              dense: true,
                              selected: active,
                              selectedTileColor: SonoraColors.surface2,
                              title: Text(
                                p.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: active
                                      ? SonoraColors.primary
                                      : SonoraColors.text,
                                ),
                              ),
                              subtitle: p.songCount > 0
                                  ? Text(
                                      "${p.songCount} 首",
                                      style: const TextStyle(fontSize: 11),
                                    )
                                  : null,
                              onTap: () => unawaited(_open(p)),
                              trailing: PopupMenuButton<String>(
                                tooltip: tr("歌单操作"),
                                padding: EdgeInsets.zero,
                                icon: const Icon(Icons.more_vert, size: 16),
                                color: SonoraColors.surface,
                                itemBuilder: (_) =>
                                    <PopupMenuEntry<String>>[
                                  PopupMenuItem<String>(
                                    value: "rename",
                                    child: Text(tr("重命名")),
                                  ),
                                  PopupMenuItem<String>(
                                    value: "delete",
                                    child: Text(tr("删除")),
                                  ),
                                ],
                                onSelected: (value) {
                                  if (value == "rename") {
                                    unawaited(_rename(p));
                                  } else if (value == "delete") {
                                    unawaited(_delete(p));
                                  }
                                },
                              ),
                            );
                          },
                        ),
            ),
          ),
          const VerticalDivider(color: SonoraColors.line, width: 1),
          Expanded(child: _detail()),
        ],
      ),
    );
  }

  Widget _detail() {
    final playlist = _selected;
    if (playlist == null) {
      return const Center(
        child: Text(
          "从左侧选择一个歌单",
          style: TextStyle(fontSize: 13, color: SonoraColors.text3),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  playlist.name,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: SonoraColors.text,
                  ),
                ),
              ),
              if (_loading)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              TextButton.icon(
                onPressed: _tracks.isEmpty
                    ? null
                    : () => unawaited(
                        widget.playAll(
                          _tracks.map((e) => e.song).toList(),
                        ),
                      ),
                icon: const Icon(Icons.play_arrow, size: 16),
                label: Text(tr("播放全部 ({0})", [_tracks.length])),
              ),
            ],
          ),
        ),
        const Divider(color: SonoraColors.line, height: 1),
        Expanded(
          child: _tracks.isEmpty
              ? const Center(
                  child: Text(
                    "这个歌单还没有曲目\n从曲库右键「添加到歌单」",
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: SonoraColors.text3),
                  ),
                )
              : ListView.builder(
                  itemCount: _tracks.length,
                  itemBuilder: (context, i) {
                    final entry = _tracks[i];
                    final song = entry.song;
                    final meta = <String>[
                      if (song.artist.isNotEmpty) song.artist,
                      if (song.album.isNotEmpty) song.album,
                    ].join(" · ");
                    return ListTile(
                      dense: true,
                      leading: SizedBox(
                        width: 30,
                        child: Text(
                          song.trackText.isEmpty ? "♪" : song.trackText,
                          style: const TextStyle(
                            fontSize: 11,
                            color: SonoraColors.text3,
                          ),
                        ),
                      ),
                      title: Text(
                        song.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                      subtitle: meta.isEmpty
                          ? null
                          : Text(
                              meta,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11),
                            ),
                      onTap: () => unawaited(
                        widget.playFrom(
                          _tracks.map((e) => e.song).toList(),
                          i,
                        ),
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.remove_circle_outline, size: 16),
                        tooltip: tr("从歌单移除"),
                        padding: EdgeInsets.zero,
                        constraints:
                            const BoxConstraints.tightFor(width: 28, height: 28),
                        onPressed: () => unawaited(_remove(entry)),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
