part of "main.dart";

// Cache management methods (metadata / audio / lyrics), split from home state.
extension _SonoraHomeCacheMethods on _SonoraHomeState {
  Future<void> _showCacheDialog() async {
    final stats = metadataCache.stats();
    final entries = stats["entries"] as int;
    final bytes = stats["bytes"] as int;
    final oldest = stats["oldestDays"] as int;
    if (!mounted) return;
    final clear = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: SonoraColors.surface,
        title: Text(
          tr("曲库元数据缓存"),
          style: TextStyle(color: SonoraColors.text),
        ),
        content: Text(
          "$entries 条 · ${(bytes / 1024).toStringAsFixed(1)} KiB · 最旧 $oldest 天\n"
          "过期与超出 8 MiB 的条目会在启动时自动清理。",
          style: const TextStyle(fontSize: 12, color: SonoraColors.text2),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr("关闭")),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr("立即清理")),
          ),
        ],
      ),
    );
    if (clear == true) {
      metadataCache.clear();
      _log("曲库元数据缓存已清理");
    }
  }

  String _readBuildNumber() {
    final exe = Platform.resolvedExecutable;
    final m = RegExp(r"(.*\.app)/Contents/MacOS/[^/]+$").firstMatch(exe);
    if (m != null) {
      try {
        final plist = File(
          "${m.group(1)}/Contents/Info.plist",
        ).readAsStringSync();
        final v = RegExp(
          r"<key>CFBundleVersion</key>\s*<string>([^<]+)</string>",
        ).firstMatch(plist)?.group(1);
        if (v != null && v.isNotEmpty) return v;
      } catch (_) {}
    }
    return "未知";
  }

  List<Widget> _generalWidgets() {
    return <Widget>[
      Text(tr("界面语言"), style: SonoraType.displayOf(17)),
      const SizedBox(height: 6),
      Text(
        tr("界面语言说明"),
        style: const TextStyle(fontSize: 12, color: SonoraColors.text2),
      ),
      const SizedBox(height: 16),
      Row(
        children: <Widget>[
          Text(tr("界面语言"), style: SonoraType.displayOf(14)),
          const SizedBox(width: 14),
          DropdownButton<AppLocale>(
            value: appLocaleNotifier.value,
            items: <DropdownMenuItem<AppLocale>>[
              for (final locale in AppLocale.values)
                DropdownMenuItem<AppLocale>(
                  value: locale,
                  child: Text(locale.nativeName),
                ),
            ],
            onChanged: (value) async {
              if (value == null) return;
              setState(() {
                appLocaleNotifier.value = value;
                _settings.localeCode = value.code;
              });
              await _saveSettings();
            },
          ),
        ],
      ),
      const SizedBox(height: 10),
      Text(
        tr("语言切换后立即生效，无需重启应用。"),
        style: const TextStyle(fontSize: 11, color: SonoraColors.text3),
      ),
      const Divider(height: 26),
      Text(tr("关于"), style: SonoraType.displayOf(17)),
      const SizedBox(height: 6),
      Text(
        "Sonora v2 · ${_settings.localeCode.toUpperCase()}",
        style: const TextStyle(fontSize: 12, color: SonoraColors.text2),
      ),
    ];
  }

  List<Widget> _helpWidgets() {
    final body = TextStyle(
      fontSize: 13,
      height: 1.6,
      color: SonoraColors.text2,
    );
    Widget section(String title, List<String> lines) => Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(title, style: SonoraType.section),
              const SizedBox(height: 8),
              ...lines.map(
                (line) => Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text("· $line", style: body),
                ),
              ),
            ],
          ),
        );
    final content = <Widget>[
      Text(tr("使用手册"), style: SonoraType.displayOf(20)),
      const SizedBox(height: 4),
      Text(tr("从连接服务器到日常播放的简明指南。"), style: body),
      const Divider(height: 28),
      section(tr("一、连接音乐服务器"), <String>[
        "设置 → 服务器 → 选择 LMS，填写主机、端口、网页端口与账号，或指定凭据文件。",
        "OpenSubsonic / Navidrome：点“添加服务器”，填写内网地址与账号；有外网地址时一并填写，App 会自动在内外网之间选择。",
        "同一页面可切换曲库；切换后收藏、歌单与队列会按当前服务器分别显示。",
      ]),
      section(tr("二、浏览与播放"), <String>[
        "曲库页支持网格/列表、艺术家/流派/年份/字母分组，点击封面进入专辑详情。",
        "专辑详情里点曲目直接播放整张专辑；底部控制栏提供播放/暂停、上一首/下一首与进度拖动。",
        "底部四个模式按钮依次为顺序播放、列表循环、单曲循环、随机播放；按钮高亮与服务器实际模式保持同步。",
      ]),
      section(tr("三、收藏与自建歌单"), <String>[
        "曲目右键菜单选择“收藏到我的收藏”，爱心图标可取消收藏。",
        "顶部爱心按钮进入收藏视图，可“播放全部”；收藏按服务器隔离，数量只统计当前服务器。",
        "右上角歌单图标进入自建歌单：新建、重命名、删除、加歌/移歌，点曲目从该曲开始播放整单。",
      ]),
      section(tr("四、播放队列与歌单下拉"), <String>[
        "右下角队列图标打开浮层，包含“播放队列”和“我的收藏”两个标签。",
        "标签后的列表下拉按钮可从当前服务器的自建歌单选择一张，整体替换队列并从第一首播放。",
        "浮层内可逐曲播放、收藏或移除；队列数量随当前曲库更新。",
      ]),
      section(tr("五、资料刮削与信息面板"), <String>[
        "播放页可打开歌词、艺人、专辑、队列、曲目信息等面板；服务器已有资料时优先使用服务器数据。",
        "服务器缺少歌手头像、艺人简介、专辑介绍或曲目资料时，点面板中的“联网补全”从豆瓣等公开来源刮削。",
        "刮削结果按曲目/专辑缓存，不会覆盖服务器已有字段；离线时按钮不可用，已有资料仍可正常显示。",
      ]),
      section(tr("六、设置、升级与日志"), <String>[
        "关于页显示版本、构建号、平台、支持的服务器与版权信息。",
        "升级页可下载并校验主体/核心，安装前自动备份；升级前请关闭正在播放的音乐。",
        "设置页右上角日志按钮可查看运行日志，排查连接、刮削与升级问题。",
      ]),
      section(tr("七、常见问题"), <String>[
        "曲库一直转圈：先在设置页确认服务器可达；若使用代理或 VPN，请确认内网地址没有被代理接管。",
        "歌单无法播放：确认歌单内曲目在服务器上有效；Sonora 会跳过没有可播放 ID 的条目。",
        "资料不完整：服务器未提供时可用联网补全；豆瓣等站点改版或限流时会自动回退到其他公开来源。",
      ]),
    ];
    return <Widget>[
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: content,
          ),
        ),
      ),
    ];
  }

  List<Widget> _cacheWidgets() {
    final textStyle = TextStyle(
      fontSize: 12,
      height: 1.65,
      color: SonoraColors.text2,
    );
    return <Widget>[
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 660),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(tr("音频缓存"), style: SonoraType.displayOf(17)),
              const SizedBox(height: 6),
              Text(
                "Navidrome 曲目在后台边下边播并保存为本地文件，用于精确拖动进度条。"
                "缓存不影响起播；切歌时按容量与过期策略自动清理。",
                style: textStyle,
              ),
              const Divider(height: 26),
              FutureBuilder<CacheStats>(
                future: _audioCache.stats(),
                builder: (context, snap) => _statusRow(
                  tr("当前占用"),
                  snap.hasData
                      ? "${snap.data!.totalMb.toStringAsFixed(1)} MB · "
                          "${snap.data!.fileCount} 个文件"
                      : "统计中…",
                ),
              ),
              _statusRow(tr("容量上限"), "${_settings.cacheMaxMb} MB"),
              _statusRow(tr("过期周期"), "${_settings.cacheTtlDays} 天"),
              _statusRow(
                tr("预缓存"),
                _settings.prefetchEnabled
                    ? "开启 · 后续 ${_settings.prefetchCount} 首"
                    : "关闭",
              ),
              const SizedBox(height: 14),
              Text(tr("容量上限"), style: SonoraType.displayOf(14)),
              const SizedBox(height: 4),
              DropdownButton<int>(
                value: _settings.cacheMaxMb,
                items: const <int>[128, 256, 512, 1024, 2048]
                    .map(
                      (v) => DropdownMenuItem<int>(
                        value: v,
                        child: Text("$v MB"),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => _settings.cacheMaxMb = v);
                  unawaited(_applyCacheSettings());
                },
              ),
              const SizedBox(height: 14),
              Text(tr("过期周期"), style: SonoraType.displayOf(14)),
              const SizedBox(height: 4),
              DropdownButton<int>(
                value: _settings.cacheTtlDays,
                items: const <int>[1, 3, 7, 14, 30]
                    .map(
                      (v) => DropdownMenuItem<int>(
                        value: v,
                        child: Text("$v 天"),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => _settings.cacheTtlDays = v);
                  unawaited(_applyCacheSettings());
                },
              ),
              const SizedBox(height: 14),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr("自动预缓存后续曲目"), style: SonoraType.displayOf(14)),
                subtitle: const Text(
                  "当前曲目缓存完成后，按容量余量提前下载接下来的几首",
                  style: TextStyle(fontSize: 11, color: SonoraColors.text3),
                ),
                value: _settings.prefetchEnabled,
                onChanged: (v) {
                  setState(() => _settings.prefetchEnabled = v);
                  unawaited(_saveSettings());
                },
              ),
              const SizedBox(height: 6),
              Text(tr("预缓存数量"), style: SonoraType.displayOf(14)),
              const SizedBox(height: 4),
              DropdownButton<int>(
                value: _settings.prefetchCount,
                items: const <int>[1, 2, 3, 5]
                    .map(
                      (v) => DropdownMenuItem<int>(
                        value: v,
                        child: Text("$v 首"),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => _settings.prefetchCount = v);
                  unawaited(_saveSettings());
                },
              ),
              const Divider(height: 26),
              Text(tr("歌词缓存"), style: SonoraType.displayOf(17)),
              const SizedBox(height: 6),
              const Text(
                "只在歌词区点「下载歌词」时保存；下次播放同一首歌直接使用，不再联网搜索。",
                style: TextStyle(fontSize: 11, color: SonoraColors.text3),
              ),
              const SizedBox(height: 8),
              _lyricCacheSection(textStyle),
              const Divider(height: 26),
              Row(
                children: <Widget>[
                  Text(tr("曲库元数据镜像"), style: SonoraType.displayOf(17)),
                  const Spacer(),
                  OutlinedButton.icon(
                    onPressed: _showCacheDialog,
                    icon: const Icon(Icons.storage_outlined, size: 16),
                    label: Text(tr("查看 / 清理")),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                "只存曲库元数据，不存封面与音频；7 天过期、8 MiB 上限、按最近使用回收。"
                "按服务器保存专辑实体快照，扫描未变化时直接本地命中，有变化时自动对账更新。",
                style: TextStyle(fontSize: 11, color: SonoraColors.text3),
              ),
              const SizedBox(height: 8),
              FutureBuilder<LibraryDbStats>(
                future: libraryDb.stats(),
                builder: (context, snap) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    _statusRow(
                      tr("本地专辑 / 曲目"),
                      snap.hasData
                          ? "${snap.data!.albums} / ${snap.data!.songs} 条"
                          : "统计中…",
                    ),
                    _statusRow(
                      tr("数据库占用"),
                      snap.hasData
                          ? "${(snap.data!.bytes / 1024).toStringAsFixed(1)} KiB"
                          : "统计中…",
                    ),
                  ],
                ),
              ),
              FutureBuilder<LibrarySyncState?>(
                future: libraryDb.syncState(_settings.activeServerId),
                builder: (context, snap) => _statusRow(
                  tr("上次同步"),
                  snap.hasData ? librarySyncLabel(snap.data) : "统计中…",
                ),
              ),
              const SizedBox(height: 10),
              ElevatedButton.icon(
                onPressed: () => unawaited(_syncLibraryMirror()),
                icon: const Icon(Icons.sync, size: 16),
                label: Text(tr("立即同步元数据")),
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  OutlinedButton.icon(
                    onPressed: () =>
                        unawaited(_clearLibraryMirror(onlyActive: true)),
                    icon: const Icon(Icons.delete_outline, size: 16),
                    label: Text(tr("清理当前服务器")),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    onPressed: () => unawaited(_clearLibraryMirror()),
                    icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                    label: Text(tr("清理全部镜像")),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              ElevatedButton.icon(
                onPressed: () => unawaited(_clearCacheNow()),
                icon: const Icon(Icons.delete_sweep_outlined),
                label: Text(tr("立即清理缓存")),
              ),
              const SizedBox(height: 14),
              Text(
                "管理策略：超过容量上限时按最近访问时间淘汰最旧文件（保留当前播放曲目）；"
                "超过过期天数未使用的文件在启动时自动清理；手动清理不会删除正在播放的缓存。"
                "预缓存会先等当前曲目缓存完成，再按顺序下载后续曲目；容量不足时自动跳过。",
                style: textStyle,
              ),
            ],
          ),
        ),
      ),
    ];
  }

  Widget _lyricCacheSection(TextStyle textStyle) {
    final stats = lyricCache.stats();
    final entries = stats["entries"] as int;
    final bytes = stats["bytes"] as int;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _statusRow(
          tr("当前占用"),
          "$entries 首 · ${(bytes / 1024).toStringAsFixed(1)} KiB",
        ),
        _statusRow(tr("容量上限"), "${_settings.lyricCacheMaxMb} MB"),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Text(tr("容量上限"), style: SonoraType.displayOf(14)),
            const SizedBox(width: 12),
            DropdownButton<int>(
              value: _settings.lyricCacheMaxMb,
              items: const <int>[1, 2, 5, 10]
                  .map(
                    (v) => DropdownMenuItem<int>(
                      value: v,
                      child: Text("$v MB"),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                if (v == null) return;
                setState(() => _settings.lyricCacheMaxMb = v);
                unawaited(_applyCacheSettings());
              },
            ),
            const Spacer(),
            OutlinedButton.icon(
              onPressed: () => unawaited(_clearLyricCacheNow()),
              icon: const Icon(Icons.delete_outline, size: 16),
              label: Text(tr("清理歌词")),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          "超出上限时按最近使用顺序淘汰最旧歌词；手动清理不可恢复。",
          style: textStyle,
        ),
      ],
    );
  }

  Future<void> _clearLyricCacheNow() async {
    lyricCache.clear();
    if (!mounted) return;
    setState(() {});
    _log("已清理全部下载歌词");
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text("已清理全部下载歌词"),
        duration: Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _applyCacheSettings() async {
    _audioCache
      ..maxBytes = _settings.cacheMaxMb * 1024 * 1024
      ..ttl = Duration(days: _settings.cacheTtlDays);
    lyricCache.maxBytes = _settings.lyricCacheMaxMb * 1024 * 1024;
    lyricCache.prune();
    await _saveSettings();
    await _audioCache.expire(keepPath: _audio?.localPath);
    await _audioCache.trim(keepPath: _audio?.localPath);
    if (mounted) setState(() {});
  }

  Future<void> _syncLibraryMirror() async {
    if (!sonoraLibraryMirrorEnabled) return;
    await _ensureNavHost();
    if (_navidromeTarget() == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("请先配置并连接 Navidrome 服务器"),
          duration: Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    await _loadAlbums(force: true, quiet: true);
    if (!mounted) return;
    setState(() {});
    final state = _navMirrorState;
    final error = _navSyncError;
    final ok = state != null && error == null;
    _log(
      ok
          ? "元数据同步完成：${state.albumCount} 张专辑"
          : "元数据同步失败：${error ?? "服务器不可达或曲库为空"}",
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          error != null
              ? "同步失败：$error"
              : state == null
                  ? "同步失败，请检查服务器连接"
                  : "同步完成 · ${state.albumCount} 张专辑",
        ),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _clearLibraryMirror({bool onlyActive = false}) async {
    final removed = await libraryDb.clearMetadata(
      serverId: onlyActive ? _settings.activeServerId : null,
    );
    if (!mounted) return;
    setState(() {});
    _log("已清理 $removed 条曲库元数据镜像");
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text("已清理 $removed 条曲库元数据镜像"),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _clearCacheNow() async {
    final removed = await _audioCache.clear(keepPath: _audio?.localPath);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text("已清理 $removed 个缓存文件"),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}
