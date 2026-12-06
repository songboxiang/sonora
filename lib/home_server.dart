part of "main.dart";

// Server / settings management methods, split from the home state.
extension _SonoraHomeServerMethods on _SonoraHomeState {
  void _loadActiveServerIntoControllers() {
    final key = _selectedServerKey;
    OpenSubsonicServer? s;
    if (key != "lms") {
      for (final item in _settings.servers) {
        if (item.id == key) {
          s = item;
          break;
        }
      }
      s ??= _activeServer;
    }
    final creds = s?.credsPath ?? "";
    _navName.text = s?.name ?? tr("我的音乐服务器");
    _navHost.text = s?.host ?? "";
    _navExternalHost.text = s?.externalHost ?? "";
    _navUser.text = s?.user ?? "";
    _navPass.text = s?.password ?? "";
    _navCreds.text = creds.isEmpty && (s?.user ?? "").isEmpty
        ? defaultNavCredsPath
        : creds;
  }

  void _syncActiveServerFromControllers() {
    final key = _selectedServerKey;
    if (key == "lms" || key.isEmpty) return;
    final name = _navName.text.trim().isEmpty
        ? tr("我的音乐服务器")
        : _navName.text.trim();
    final host = _navHost.text.trim();
    final user = _navUser.text.trim();
    final password = _navPass.text;
    var credsPath = _navCreds.text.trim();
    if (credsPath.isEmpty && user.isEmpty && password.isEmpty) {
      credsPath = defaultNavCredsPath;
      _navCreds.text = credsPath;
    }
    final index = _settings.servers.indexWhere((item) => item.id == key);
    if (index >= 0) {
      final s = _settings.servers[index];
      // Defensive guard: a controller that was never loaded must not erase
      // an existing server address during an unrelated settings save.
      final controllersEmpty = host.isEmpty &&
          _navExternalHost.text.trim().isEmpty &&
          user.isEmpty &&
          password.isEmpty;
      if (controllersEmpty && s.host.isNotEmpty) return;
      if (s.host != host || s.externalHost != _navExternalHost.text.trim()) {
        _navResolvedHost = "";
        _navResolvedServerId = "";
        _navLastProbe = null;
      }
      _settings.servers[index] = s.copyWith(
        name: name,
        host: host,
        externalHost: _navExternalHost.text.trim(),
        user: user,
        password: password,
        credsPath: credsPath,
      );
    }
  }

  Future<String?> _pickServerType() async {
    if (!mounted) return null;
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: SonoraColors.surface,
        title: Text(tr("添加服务器"), style: SonoraType.displayOf(17)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              tr("选择服务器类型"),
              style: TextStyle(fontSize: 12, color: SonoraColors.text3),
            ),
            SizedBox(height: 10),
            Card(
              child: ListTile(
                leading: Icon(Icons.dns_outlined),
                title: Text(
                  serverTypeTitles[SonoraServerType.lms] ?? tr("LMS 音乐服务器"),
                ),
                subtitle: Text(
                  tr("Lyrion / Logitech Media Server · squeezelite 播放"),
                  style: TextStyle(fontSize: 11),
                ),
                onTap: () => Navigator.of(context).pop(SonoraServerType.lms),
              ),
            ),
            Card(
              child: ListTile(
                leading: Icon(Icons.cloud_outlined),
                title: Text(
                  serverTypeTitles[SonoraServerType.subsonic] ??
                      tr("Subsonic REST 服务器"),
                ),
                subtitle: Text(
                  tr("Navidrome / OpenSubsonic REST · 应用内播放"),
                  style: TextStyle(fontSize: 11),
                ),
                onTap: () =>
                    Navigator.of(context).pop(SonoraServerType.subsonic),
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr("取消")),
          ),
        ],
      ),
    );
  }

  TextField _draftField(
    String label,
    TextEditingController controller, {
    bool obscure = false,
  }) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      decoration: InputDecoration(labelText: label, isDense: true),
    );
  }

  Future<String> _testServerDraft({
    required String type,
    required TextEditingController name,
    required TextEditingController host,
    required TextEditingController port,
    required TextEditingController slim,
    required TextEditingController user,
    required TextEditingController pass,
    required TextEditingController creds,
    required TextEditingController external,
  }) async {
    if (type == SonoraServerType.lms) {
      final target = LmsTarget(
        host: host.text.trim(),
        port: int.tryParse(port.text.trim()) ?? 9000,
        slimPort: int.tryParse(slim.text.trim()) ?? 3483,
        user: user.text.trim().isEmpty ? null : user.text.trim(),
        pass: pass.text.isEmpty ? null : pass.text,
      );
      final info = await probeLms(target, onError: (_) {});
      if (info.reachable) {
        return tr("连接成功 · {0}", [info.version.isEmpty ? tr("版本未知") : info.version]);
      }
      return tr("连接失败 · {0}", [info.error ?? tr("请检查地址与端口")]);
    }

    var u = user.text.trim();
    var pw = pass.text;
    if ((u.isEmpty || pw.isEmpty) && creds.text.trim().isNotEmpty) {
      final c = readCreds(creds.text.trim());
      u = c["user"] ?? c["lms_user"] ?? "";
      pw = c["password"] ?? c["pass"] ?? "";
    }
    if (u.isEmpty || pw.isEmpty) return tr("凭证不完整，请填写账号密码或凭证路径");
    final address = host.text.trim().isNotEmpty
        ? host.text.trim()
        : external.text.trim();
    if (address.isEmpty) return tr("请先填写服务器地址");
    final info = await probeNavidrome(
      NavidromeTarget(
        host: address,
        auth: SubsonicAuth(
          user: u,
          password: pw,
          salt: DateTime.now().microsecondsSinceEpoch.toString(),
        ),
      ),
      onError: (_) {},
    );
    if (info.reachable) {
      return tr("连接成功 · {0}", [info.version.isEmpty ? tr("版本未知") : info.version]);
    }
    return tr("连接失败 · {0}", [info.error ?? tr("请检查地址与账号")]);
  }

  void _applyLmsToControllers(LmsServer server) {
    _lmsNameCtrl.text = server.name;
    _host.text = server.host;
    _port.text = server.port;
    _slim.text = server.slimPort;
    _user.text = server.user;
    _pass.text = server.password;
    _lmsCreds.text = server.credsPath;
  }

  void _syncActiveLmsFromControllers() {
    var index = _settings.lmsServers.indexWhere(
      (s) => s.id == _settings.activeLmsId,
    );
    if (index < 0) {
      _settings.lmsServers.add(
        LmsServer(
          id: _settings.activeLmsId,
          name: _lmsNameCtrl.text.trim(),
          host: _host.text.trim(),
        ),
      );
      index = _settings.lmsServers.length - 1;
    }
    final old = _settings.lmsServers[index];
    final host = _host.text.trim();
    // Never erase an existing address from an unloaded controller.
    if (host.isEmpty && old.host.isNotEmpty) return;
    final name = _lmsNameCtrl.text.trim().isEmpty
        ? tr("我的 LMS 服务器")
        : _lmsNameCtrl.text.trim();
    _settings.lmsServers[index] = old.copyWith(
      name: name,
      host: host,
      port: _port.text.trim(),
      slimPort: _slim.text.trim(),
      user: _user.text.trim(),
      password: _pass.text,
      credsPath: _lmsCreds.text.trim(),
    );
  }

  Future<void> _showServerEditor({String? editKey}) async {
    String? type;
    String? editingId;
    if (editKey != null) {
      final cut = editKey.indexOf(":");
      if (cut > 0) {
        type = editKey.substring(0, cut);
        editingId = editKey.substring(cut + 1);
      }
    } else {
      type = await _pickServerType();
    }
    if (type != SonoraServerType.lms &&
        type != SonoraServerType.subsonic) {
      return;
    }
    if (!mounted) return;

    final lms = type == SonoraServerType.lms && editingId != null
        ? _settings.lmsServers.firstWhere(
            (s) => s.id == editingId,
            orElse: () => _settings.lmsServers.first,
          )
        : null;
    final sub = type == SonoraServerType.subsonic && editingId != null
        ? _settings.servers.firstWhere(
            (s) => s.id == editingId,
            orElse: () => _settings.servers.first,
          )
        : null;

    final nameCtrl = TextEditingController(
      text: lms?.name ?? sub?.name ?? tr("我的音乐服务器"),
    );
    final hostCtrl = TextEditingController(
      text: type == SonoraServerType.lms
          ? (lms?.host ?? "")
          : (sub?.host ?? ""),
    );
    final portCtrl = TextEditingController(
      text: lms?.port ?? "9000",
    );
    final slimCtrl = TextEditingController(
      text: lms?.slimPort ?? "3483",
    );
    final userCtrl = TextEditingController(
      text: type == SonoraServerType.lms ? (lms?.user ?? "") : (sub?.user ?? ""),
    );
    final passCtrl = TextEditingController(
      text: type == SonoraServerType.lms
          ? (lms?.password ?? "")
          : (sub?.password ?? ""),
    );
    final credsCtrl = TextEditingController(
      text: type == SonoraServerType.lms
          ? (lms?.credsPath ?? "")
          : (sub?.credsPath ?? ""),
    );
    final externalCtrl = TextEditingController(text: sub?.externalHost ?? "");
    final status = ValueNotifier<String>("");
    final testing = ValueNotifier<bool>(false);

    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: SonoraColors.surface,
        title: Text(
          "${editingId == null ? tr("添加") : tr("修改")}${serverTypeTitles[type] ?? tr("服务器")}",
          style: SonoraType.displayOf(17),
        ),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _draftField(tr("服务器名称"), nameCtrl),
                SizedBox(height: 8),
                if (type == SonoraServerType.lms) ...<Widget>[
                  _draftField(tr("主机（IP 或域名）"), hostCtrl),
                  SizedBox(height: 8),
                  _draftField(tr("JSON-RPC 端口"), portCtrl),
                  SizedBox(height: 8),
                  _draftField(tr("slimproto 端口"), slimCtrl),
                  SizedBox(height: 8),
                ] else ...<Widget>[
                  _draftField(tr("内网地址（IP:端口）"), hostCtrl),
                  SizedBox(height: 8),
                  _draftField(tr("外网地址（域名，可选）"), externalCtrl),
                  SizedBox(height: 8),
                ],
                _draftField(tr("账号"), userCtrl),
                SizedBox(height: 8),
                _draftField(tr("密码"), passCtrl, obscure: true),
                SizedBox(height: 8),
                _draftField(
                  type == SonoraServerType.lms
                      ? tr("旧配置路径（只读导入，可选）")
                      : tr("凭证路径（账号密码为空时读取）"),
                  credsCtrl,
                ),
                const SizedBox(height: 10),
                ValueListenableBuilder<String>(
                  valueListenable: status,
                  builder: (context, text, _) => Text(
                    text,
                    style: TextStyle(
                      fontSize: 12,
                      color: text.startsWith("连接成功")
                          ? Colors.green.shade700
                          : SonoraColors.text3,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr("取消")),
          ),
          ValueListenableBuilder<bool>(
            valueListenable: testing,
            builder: (context, busy, _) => TextButton(
              onPressed: busy
                  ? null
                  : () async {
                      testing.value = true;
                      status.value = tr("正在测试连接…");
                      final text = await _testServerDraft(
                        type: type!,
                        name: nameCtrl,
                        host: hostCtrl,
                        port: portCtrl,
                        slim: slimCtrl,
                        user: userCtrl,
                        pass: passCtrl,
                        creds: credsCtrl,
                        external: externalCtrl,
                      );
                      testing.value = false;
                      status.value = text;
                      _log("测试 $type 服务器：$text");
                    },
              child: Text(tr("测试连接")),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr("保存")),
          ),
        ],
      ),
    );
    if (saved != true || !mounted) return;

    _syncActiveServerFromControllers();
    _syncActiveLmsFromControllers();
    final id = editingId ?? DateTime.now().microsecondsSinceEpoch.toString();
    if (type == SonoraServerType.lms) {
      final draft = LmsServer(
        id: id,
        name: nameCtrl.text.trim().isEmpty ? tr("我的 LMS 服务器") : nameCtrl.text.trim(),
        host: hostCtrl.text.trim(),
        port: portCtrl.text.trim(),
        slimPort: slimCtrl.text.trim(),
        user: userCtrl.text.trim(),
        password: passCtrl.text,
        credsPath: credsCtrl.text.trim(),
      );
      final i = _settings.lmsServers.indexWhere((s) => s.id == id);
      setState(() {
        if (i >= 0) {
          _settings.lmsServers[i] = draft;
        } else {
          _settings.lmsServers.add(draft);
        }
        _settings.activeLmsId = id;
        _selectedServerKey = "lms";
        _applyLmsToControllers(draft);
      });
      await _saveSettings();
      _settingsRevision.value++;
      if (_activeLibrary == "lms") {
        await _connect();
        await _loadLmsAlbums(force: true);
      } else {
        await _switchLibrary("lms");
      }
      _log("${editingId == null ? tr("添加") : tr("修改")} LMS 服务器：${draft.name}");
    } else {

    final draft = OpenSubsonicServer(
      id: id,
      name: nameCtrl.text.trim().isEmpty ? tr("我的音乐服务器") : nameCtrl.text.trim(),
      host: hostCtrl.text.trim(),
      externalHost: externalCtrl.text.trim(),
      user: userCtrl.text.trim(),
      password: passCtrl.text,
      credsPath: credsCtrl.text.trim(),
    );
    final i = _settings.servers.indexWhere((s) => s.id == id);
    setState(() {
      if (i >= 0) {
        _settings.servers[i] = draft;
      } else {
        _settings.servers.add(draft);
      }
      _settings.activeServerId = id;
      _selectedServerKey = id;
    });
    _navResolvedHost = "";
    _navResolvedServerId = "";
    _navLastProbe = null;
    _loadActiveServerIntoControllers();
    await _saveSettings();
    await _switchServer(id);
    _settingsRevision.value++;
    _log("${editingId == null ? tr("添加") : tr("修改")} Subsonic REST 服务器：${draft.name}");
    }

    for (final c in <TextEditingController>[
      nameCtrl,
      hostCtrl,
      portCtrl,
      slimCtrl,
      userCtrl,
      passCtrl,
      credsCtrl,
      externalCtrl,
    ]) {
      c.dispose();
    }
    status.dispose();
    testing.dispose();
  }

  Future<void> _switchLmsServer(String id) async {
    _syncActiveLmsFromControllers();
    final wanted = _settings.lmsServers.firstWhere(
      (s) => s.id == id,
      orElse: () => _settings.lmsServers.first,
    );
    if (mounted) {
      setState(() {
        _settings.activeLmsId = wanted.id;
        _selectedServerKey = "lms";
      });
    } else {
      _settings.activeLmsId = wanted.id;
      _selectedServerKey = "lms";
    }
    _applyLmsToControllers(wanted);
    await _saveSettings();
    _settingsRevision.value++;
    if (_activeLibrary == "lms") {
      await _stopCore();
      await _connect();
      await _loadLmsAlbums(force: true);
    } else {
      await _switchLibrary("lms");
    }
    _log("已切换到 LMS 服务器：${wanted.name}");
  }

  Future<void> _deleteLmsServer(String id) async {
    if (_settings.lmsServers.length <= 1) {
      _log("至少保留一台 LMS 服务器");
      return;
    }
    _syncActiveLmsFromControllers();
    final removed = _settings.lmsServers.firstWhere(
      (s) => s.id == id,
      orElse: () => _settings.lmsServers.first,
    );
    setState(() {
      _settings.lmsServers.removeWhere((s) => s.id == id);
      if (_settings.activeLmsId == id) {
        _settings.activeLmsId = _settings.lmsServers.first.id;
      }
      _selectedServerKey = "lms";
    });
    _applyLmsToControllers(_settings.activeLms ?? _settings.lmsServers.first);
    await _saveSettings();
    if (_activeLibrary == "lms") {
      await _stopCore();
      await _connect();
      await _loadLmsAlbums(force: true);
    }
    _settingsRevision.value++;
    _log("已删除 LMS 服务器：${removed.name}");
  }

  Future<void> _deleteServer(String id) async {
    if (_settings.servers.length <= 1) {
      _log("至少保留一台服务器");
      return;
    }
    _syncActiveServerFromControllers();
    final removed = _settings.servers.firstWhere(
      (s) => s.id == id,
      orElse: () => _settings.servers.first,
    );
    if (mounted) {
      setState(() {
        _settings.servers.removeWhere((s) => s.id == id);
        if (_settings.activeServerId == id) {
          _settings.activeServerId = _settings.servers.first.id;
        }
        if (_selectedServerKey == id) {
          _selectedServerKey = _settings.servers.first.id;
        }
      });
    } else {
      _settings.servers.removeWhere((s) => s.id == id);
      if (_settings.activeServerId == id) {
        _settings.activeServerId = _settings.servers.first.id;
      }
      if (_selectedServerKey == id) {
        _selectedServerKey = _settings.servers.first.id;
      }
    }
    _loadActiveServerIntoControllers();
    await _saveSettings();
    if (_activeLibrary == "navidrome") await _loadAlbums();
    _log("已删除服务器：${removed.name}");
  }

  Future<void> _saveSettings() async {
    _coreParams = _collectParamsFromFields();
    _syncActiveServerFromControllers();
    _syncActiveLmsFromControllers();
    _settings
      ..lmsName = _lmsNameCtrl.text.trim().isEmpty
          ? tr("我的 LMS 服务器")
          : _lmsNameCtrl.text.trim()
      ..lmsHost = _host.text.trim()
      ..lmsPort = _port.text.trim()
      ..slimPort = _slim.text.trim()
      ..lmsUser = _user.text.trim()
      ..lmsPassword = _pass.text
      ..lmsCredsPath = _lmsCreds.text.trim()
      ..activeLibrary = _activeLibrary
      ..appZipUrl = _appZipUrl.text.trim()
      ..appSumsUrl = _appSumsUrl.text.trim()
      ..coreParams = _coreParams;
    try {
      if (!sonoraHeadless) await _settingsStore.save(_settings);
      _log(
        tr("配置已保存（上次输出设备：{0}）", [_coreParams.device.isEmpty ? tr("默认") : _coreParams.device]),
      );
    } catch (e) {
      _log("配置保存失败 ${e.toString().split("\n").first}");
    }
  }
}
