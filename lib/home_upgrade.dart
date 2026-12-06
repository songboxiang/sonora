part of "main.dart";

// Upgrade / release-management methods split out of the 7k-line home state.
// Part files share the library scope, so all private fields stay accessible
// and every call site keeps working unchanged.
extension _SonoraHomeUpgradeMethods on _SonoraHomeState {
  /// 升级页初始化：读取当前版本，检查远端版本源。
  Future<void> _initUpdates() async {
    _appCurrent = _readAppVersion();
    _ensureInstaller();
    _reloadCoreVersion();
    _refreshBackups();
    await _checkUpdates();
  }

  /// 升级服务惰性初始化；headless 可用环境变量注入假安装目标。
  UpdateInstaller _ensureInstaller() {
    final existing = _installer;
    if (existing != null) return existing;
    final created = UpdateInstaller(
      appTarget: Platform.environment["SONORA_APP_TARGET"],
      coreTarget: Platform.environment["SONORA_CORE_TARGET"],
      onLog: _log,
    );
    _installer = created;
    return created;
  }

  /// 用户目录的 manifest 优先于 bundle 内置清单，反映真实已装核心。
  void _reloadCoreVersion() {
    final user = readCoreManifest(userCoreManifestPath());
    final bundledPath =
        CoreRunner.bundledCorePath()?.replaceFirst(
          "/squeezelite",
          "/core-manifest.json",
        ) ??
        "";
    final m = user ?? readCoreManifest(bundledPath);
    if (m == null) {
      _coreCurrent = tr("未知");
      return;
    }
    final v = (m["version"] ?? tr("未知")).toString();
    final rev = m["revision"];
    _coreCurrent = rev == null ? v : "$v r$rev";
  }

  void _refreshBackups() {
    final ins = _ensureInstaller();
    final apps = ins.listBackups(UpdateTrack.app);
    final cores = ins.listBackups(UpdateTrack.core);
    if (!mounted) return;
    setState(() {
      _appBackups = apps;
      _coreBackups = cores;
      if (_appBackupId == null || !apps.any((b) => b.id == _appBackupId)) {
        _appBackupId = apps.isEmpty ? null : apps.first.id;
      }
      if (_coreBackupId == null || !cores.any((b) => b.id == _coreBackupId)) {
        _coreBackupId = cores.isEmpty ? null : cores.first.id;
      }
    });
  }

  Widget _backupSelector(
    List<BackupRecord> backups,
    String? value,
    ValueChanged<String?> onChanged,
  ) {
    final valid = value != null && backups.any((b) => b.id == value)
        ? value
        : null;
    return DropdownButton<String>(
      value: valid,
      hint: Text(tr("选择备份版本")),
      isExpanded: true,
      dropdownColor: SonoraColors.surface,
      style: const TextStyle(fontSize: 12, color: SonoraColors.text),
      items: backups.map((b) {
        final when = b.createdAt.length >= 19
            ? b.createdAt.substring(0, 19).replaceFirst("T", " ")
            : b.createdAt;
        return DropdownMenuItem<String>(
          value: b.id,
          child: Text(
            "${b.version} · $when",
            style: const TextStyle(fontSize: 12, color: SonoraColors.text),
          ),
        );
      }).toList(),
      onChanged: backups.isEmpty ? null : onChanged,
    );
  }

  String _readAppVersion() {
    // 优先从运行中的 bundle Info.plist 读取；开发态回退到 pubspec 常量。
    final exe = Platform.resolvedExecutable;
    final m = RegExp(r"(.*\.app)/Contents/MacOS/[^/]+$").firstMatch(exe);
    if (m != null) {
      try {
        final plist = File(
          "${m.group(1)}/Contents/Info.plist",
        ).readAsStringSync();
        final v = RegExp(
          r"<key>CFBundleShortVersionString</key>\s*<string>([^<]+)</string>",
        ).firstMatch(plist)?.group(1);
        if (v != null && v.isNotEmpty) return v;
      } catch (_) {}
    }
    return "2.3.0";
  }

  Future<void> _checkUpdates() async {
    if (!mounted) return;
    setState(() {
      _busy = true;
      _appCheckText = tr("正在检查…");
    });
    String? tag;
    try {
      final atom = await getText(
        "https://github.com/songboxiang/sonora/releases.atom",
      );
      final v = parseReleaseVersion(atom);
      tag = parseReleaseTag(atom);
      if (!mounted) return;
      final cmp = v == null ? null : compareUpdateVersions(v, _appCurrent);
      final status = v == null
          ? tr("检查失败：未解析到版本")
          : cmp! > 0
              ? tr("发现新版本 {0}", [v])
              : cmp == 0
                  ? tr("已是最新版本")
                  : tr("远端版本 {0} 落后于本地 {1}（Release 未同步）", [v, _appCurrent]);
      final stamp = DateTime.now().toLocal().toString().substring(11, 19);
      setState(() {
        _appLatest = v ?? tr("未知");
        _appNotes = parseReleaseNotes(atom);
        _appCheckText = tr("{0} · 检查于 {1}", [status, stamp]);
        // Auto-fill canonical release asset URLs only when the user has not
        // provided custom ones. A missing Release simply yields a 404 later.
        if (_appZipUrl.text.trim().isEmpty && tag != null) {
          final urls = appUrlsForTag(tag);
          _appZipUrl.text = urls.zip;
          _appSumsUrl.text = urls.sums;
        }
      });
      _log("主体最新版本：${v ?? '未知'}（$status）");
    } catch (e) {
      _log("主体版本检查失败 ${e.toString().split("\n").first}");
      if (mounted) {
        setState(() {
          _appLatest = tr("检查失败");
          _appCheckText = tr("检查失败：网络或源不可用");
        });
      }
    }
    try {
      final rss = await getText(
        "https://sourceforge.net/projects/lmsclients/rss?path=/squeezelite/osx/m1",
      );
      final asset = parseCoreRss(rss);
      if (!mounted) return;
      setState(() => _coreAsset = asset);
      _log(
        tr("核心最新版本：{0} {1}", [
          asset?.displayVersion ?? tr("未知"),
          asset != null && asset.md5.isNotEmpty ? tr("md5 可用") : tr("md5 缺失"),
        ]),
      );
    } catch (e) {
      _log("核心版本检查失败 ${e.toString().split("\n").first}");
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _verifyAppDownload() async {
    final zipUrl = _appZipUrl.text.trim();
    final sumsUrl = _appSumsUrl.text.trim();
    if (zipUrl.isEmpty) {
      _log("请填写主体 zip 下载地址");
      return;
    }
    setState(() {
      _busy = true;
      _appVerify = null;
    });
    _log("主体下载校验：$zipUrl");
    final r = await verifyAppArchive(
      zipUrl: zipUrl,
      sumsUrl: sumsUrl.isEmpty ? null : sumsUrl,
      onLog: _log,
    );
    if (!mounted) return;
    setState(() {
      _appVerify = r;
      _busy = false;
    });
    _log("主体校验${r.ok ? '通过' : '失败'}（${r.stage}）：${r.detail}");
  }

  Future<void> _verifyCoreDownload() async {
    final asset = _coreAsset;
    if (asset == null) {
      _log("请先检查更新以获取核心下载地址");
      return;
    }
    setState(() {
      _busy = true;
      _coreVerify = null;
    });
    _log("核心下载校验：${asset.filename}");
    final r = await verifyCoreArchive(release: asset, onLog: _log);
    if (!mounted) return;
    setState(() {
      _coreVerify = r;
      _busy = false;
    });
    _log("核心校验${r.ok ? '通过' : '失败'}（${r.stage}）：${r.detail}");
  }

  Future<void> _installApp() async {
    final v = _appVerify;
    if (v == null || !v.ok) {
      _log("请先下载并校验主体，再执行替换");
      return;
    }
    if (mounted) setState(() => _busy = true);
    final r = await _ensureInstaller().installApp(
      zipPath: v.path,
      expectedSha: v.sha256,
    );
    if (!mounted) return;
    setState(() {
      _appInstall = r;
      _busy = false;
    });
    _refreshBackups();
    _log("主体替换${r.ok ? '成功' : '失败'}（${r.stage}）：${r.detail}");
  }

  Future<void> _installCore() async {
    final v = _coreVerify;
    final asset = _coreAsset;
    if (v == null || !v.ok || v.binaryPath.isEmpty || asset == null) {
      _log("请先下载并校验核心，再执行替换");
      return;
    }
    final wasRunning = _runner?.isRunning ?? false;
    if (wasRunning) await _stopCore();
    if (mounted) setState(() => _busy = true);
    late final InstallResult r;
    try {
      r = await _ensureInstaller().installCore(
        verification: v,
        version: asset.version,
        revision: asset.revision,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (wasRunning && r.ok && _target != null) await _startCore(_target!);
    if (!mounted) return;
    setState(() => _coreInstall = r);
    _reloadCoreVersion();
    _refreshBackups();
    _log("核心替换${r.ok ? '成功' : '失败'}（${r.stage}）：${r.detail}");
  }

  Future<void> _rollbackApp() async {
    final id = _appBackupId;
    if (id == null) {
      _log("没有可回滚的主体备份");
      return;
    }
    if (mounted) setState(() => _busy = true);
    final r = await _ensureInstaller().rollback(
      track: UpdateTrack.app,
      backupId: id,
    );
    if (!mounted) return;
    setState(() {
      _appInstall = r;
      _busy = false;
    });
    _refreshBackups();
    _log("主体回滚${r.ok ? '成功' : '失败'}（${r.stage}）：${r.detail}");
  }

  Future<void> _rollbackCore() async {
    final id = _coreBackupId;
    if (id == null) {
      _log("没有可回滚的核心备份");
      return;
    }
    final wasRunning = _runner?.isRunning ?? false;
    if (wasRunning) await _stopCore();
    if (mounted) setState(() => _busy = true);
    late final InstallResult r;
    try {
      r = await _ensureInstaller().rollback(
        track: UpdateTrack.core,
        backupId: id,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (wasRunning && r.ok && _target != null) await _startCore(_target!);
    if (!mounted) return;
    setState(() => _coreInstall = r);
    _reloadCoreVersion();
    _refreshBackups();
    _log("核心回滚${r.ok ? '成功' : '失败'}（${r.stage}）：${r.detail}");
  }
}
