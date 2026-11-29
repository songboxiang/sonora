# Sonora v2 架构设计（草案）

状态：待评审。基于 2026-11-27 对 LMS 9.1.1 的实测，以及对 v1 失败原因的复盘。

## 1. 已验证的事实（不是推测）

环境：LMS 192.168.199.2:9000，Lyrion 9.1.1；VM macOS 27.2.1 / Flutter 3.35.7 / Xcode 27.2。

| 事实 | 证据 |
|---|---|
| LMS 启用 Basic Auth，空凭证被拒 | GET/POST 无 Authorization 均返回 401，头 `WWW-Authenticate: Basic realm="Lyrion Music Server"` |
| 旧版配置里有正确凭证 | `~/.squeezelite_gui/config.json`：`lms_user=songboxiang`、`lms_pass` 已设置、`lms_port=9000` |
| 带正确凭证 POST 可通 | version / players / serverstatus 均 HTTP 200 |
| v1 的 ping 判断字段错误 | version 返回 `result._version`，v1 检查 `containsKey("version")` → 永远 false → 连接必失败 |
| GET 与 POST 行为不同 | GET `/jsonrpc.js` 返回 401 HTML；POST 带凭证返回 JSON。v1 混淆了两者 |
| LMS 当前没有任何播放器 | `players 0 10` → `count:0`；`serverstatus` → `player count:0`，且无 `players_loop` 字段 |
| 旧播放器 ID 已失效 | 保存的 `02:00:00:00:00:00` 发 status → 服务端直接断开连接 |
| 旧版不内置播放器 | 旧版是 tkinter GUI，负责启动/管理独立的 squeezelite 进程；**v2 必须把核心打包进 app 并自动拉起**，不应让用户手动启动 |

结论：v1 连不上是**两个独立缺陷叠加**——协议字段判断错误（代码 bug）+ 无播放器可用（环境事实）。只修前者仍然连不上；只修后者也过不了连接页。

v2 的修正：出厂核心随 bundle 打包，首次启动自动复制到用户可写目录并拉起子进程。播放器注册失败属于核心启动/诊断链路问题，不再是「用户请手动启动 squeezelite」这种人工步骤。

## 2. 设计目标

1. **连接必须可诊断**：每一层失败给出明确原因，不允许"连接失败"这种笼统提示。
2. **播放器是一等公民**：没有播放器时给出可操作指引，而不是假装连上后静默失败。
3. **协议层可离线验证**：用真实响应做 fixture，单元测试不依赖 LMS 在线；同时提供实时 probe 工具，能在 SSH 里验证真实 LMS。
4. **进度条闭环**：拖动只本地预览，松手提交一次 seek，服务端 poll 负责校正；任何一步失败都不能让 UI 卡死或跳回。
5. **可回归**：所有踩过的坑固化为测试用例。
6. **核心自动执行**：squeezelite 随 app 打包，首次启动自动复制到用户目录并拉起；真机验证只验证「启动 app 后自动注册」，不允许人工启动核心。

## 3. 分层架构

```
lib/
  lms/
    transport.dart      HTTP + Basic Auth + 超时 + 错误分类（IO / HTTP / JSON-RPC）
    protocol.dart       命令构造 + 响应解析（纯函数，可测）
    models.dart         ServerInfo / PlayerInfo / PlaybackStatus / LmsConfig
    client.dart         组合 transport + protocol，暴露高层的 status/control
  state/
    connection.dart     连接状态机（见 §4）
    player.dart         播放器发现与选择
    playback.dart       播放状态 + 本地时间轴 + seek 协调（见 §5）
  ui/
    connect_screen.dart 地址/端口/账号/密码 + 逐层诊断输出
    player_screen.dart  封面/进度/控制/音量
  squeezelite/
    core_runner.dart     内置核心定位/复制/启动/停止（参数构造为纯函数，可测）
  main.dart
tool/
  probe.dart            命令行协议探针；--with-core 会自动拉起核心（见 §6）
```

关键约束：`protocol.dart` 是纯函数，不碰网络；`transport.dart` 不含业务解析。这样协议解析可以吃真实 fixture 做测试，网络问题也不会被误判成解析问题。

## 4. 连接状态机（取代 v1 的 bool connected）

```
disconnected
  → probing_server     （POST version?，带凭证）
  → server_ok          （得到 _version）
  → discovering_players（POST players 0 50）
      ├─ players_found    → 选择播放器 → ready
      └─ no_players       → 自动拉起内置核心并重试；仍无播放器则给诊断（阻塞，不进播放页）
```

每一层失败停在对应状态并给出具体原因：
- `auth_failed` — 401，检查账号密码
- `unreachable` — 超时/拒连，检查地址和端口
- `bad_response` — 2xx 但不是预期 JSON，附带原始片段
- `no_players` — 服务器正常但无播放器，这是**正常状态**不是错误

播放器选择策略（对齐旧版经验）：保存的 ID 优先 → 名称匹配 → 唯一播放器 → 让用户手选。`serverstatus` 的 `players_loop` 在当前版本**不存在**，不能依赖，必须用 `players` 命令。

## 5. 进度条协调（v1 最痛的点）

三套时间来源可能打架：服务端 poll（1Hz）、本地 tick（1Hz）、用户拖动。用单一规则解决：

- `authoritative` = 上次成功 poll 的 position 与时间戳
- `preview` = 拖动中的位置，非 null 时 UI 只显示 preview，本地 tick 停止
- 松手 → 发一次 seek → 成功则清 preview 并立即 refresh；失败则清 preview，保留服务端值（静默，下次 poll 自校正）
- poll 返回时若 preview 非 null，**更新 authoritative 但不覆盖 UI 的 preview**
- 拖动期间禁止自动跳曲：tick 到末尾时若 preview 非 null 则不触发 refresh 风暴

测试点：拖动中收到 poll、seek 失败、seek 成功、跨曲边界，各写一个用例。

## 6. 验证策略（针对"我看不到 GUI"这个长期痛点）

`tool/probe.dart` 命令行探针，给定 host/port/user/pass，依次打印：

```
[transport] POST /jsonrpc.js ... 200
[auth]      Authorization header sent ... ok
[server]    version.result._version = 9.1.1
[core]      bundled core copied to user dir ... auto-started pid=1234
[players]   count = 1  ← registered after core auto-start
[verdict]   server reachable; playback ready
```

`dart run tool/probe.dart --with-core --lms-creds=<路径>` 会自动完成核心复制与拉起，真机验证不需要你手动启动 squeezelite。这样我在 SSH 里就能对真实 LMS 验证协议层，不依赖截图。GUI 只验证"渲染与交互"，协议正确性由 probe 和单测保证。

## 7. 配置与凭证

沿用旧版 `~/.squeezelite_gui/config.json` 的语义：`lms_host` / `lms_port` / `lms_user` / `lms_pass` / `np_playerid`。v2 首次启动提供"从旧版导入"按钮，避免用户手输。凭证写入 `~/Library/Application Support/Sonora/config.json`，权限 600。不进 git。

## 8. 交付阶段（每阶段可独立验证）

| 阶段 | 内容 | 验证方式 |
|---|---|---|
| M0 | models + protocol + transport + fixture 单测 + probe.dart | `dart test` 全绿；probe 对真实 LMS 输出 verdict |
| P0（已完成） | 共享服务层 + 连接诊断页 + 自动拉起核心 + 播放控制/曲库只读列表 | `flutter analyze/test` 全绿；`probe --with-core` 与真实 UI 自动连接路径都显示在线播放器 1 个 |
| M1 | widget test 与更细的状态机边界 | probe + widget test；你在 VM 桌面确认页面 |
| M2 | 播放器选择持久化 + 无播放器指引 | probe 无在线播放器时 UI 有明确指引 |
| P1（已完成） | Navidrome `clientStream` 音频闭环：`NavidromeAudio` + `just_audio` + 曲库点歌播放 + 音源互斥 | CLI `/rest/stream` 返回 `audio/flac`；UI 自动播放加载 273s 流并 seek 到 136s，位置回读 136s |
| N1（已完成） | Navidrome 体验补齐：search3 服务端搜索、带 token 的封面、getAlbumInfo2/getArtistInfo2 简介、结构化歌词、当前曲目列表即播放队列与结束后自动下一首 | `flutter analyze/test`（51 项）全绿；`dart run tool/probe_navidrome_extras.dart` 打印搜索/封面/歌词/简介/队列计数与 verdict；UI 曲库页搜索、封面与简介，播放页封面、逐行歌词与可点击队列 |
| L1（已完成） | 连接/曲库重构：连接页集中 LMS+Navidrome 地址凭证与「修改配置」；曲库页分条显示 LMS/Navidrome 并一键切换，切到 LMS 自动拉起引擎、切走自动停止；输出设备扫描/命名与音质参数面板 | `lib/core/settings.dart` 持久化 `settings.json`（记住上次输出设备、账号、轨道）；`lib/lms/library.dart` 读取 LMS 专辑/曲目并走 LMS playlist 播放；修正 `CoreRunner` 把输出设备误写成 `-a` 的问题，改为 `-o`（`-a` 实际是延迟:重采样）；预设「完美码率直通 / 最佳音质 / DSD直通 / USB DAC 直连」并逐项提供 `-o/-n/-a/-r/-D/-b/-M` 帮助释意。`flutter analyze` 无问题、`flutter test` 63 项全绿；`dart run tool/probe_library_switch.dart` 真实服务验收：LMS 60 张专辑、首张 14 首、扫描到 1 个设备、完整参数启动后在线播放器 1 个，verdict=PASS |
| G1（已完成） | 通用 OpenSubsonic 多服务器曲库：服务器列表、自定义名称、增删与切换；曲库页按当前服务器拉数据，切 LMS 仍自动启停引擎；旧 Navidrome 配置自动迁移 | `lib/core/settings.dart` 增加 `servers` / `activeServerId` 并兼容旧 `navHost/navUser/navPassword/navCredsPath`；曲库页列出每台服务器，点切换会清空旧曲库、停止客户端流、关闭核心并重新加载；`flutter analyze` 无问题、`flutter test` 65 项全绿 |
| Q1（已完成） | 播放页新增「当前播放效果」面板：重采样/完美码率直通状态、输出设备、格式/采样率/位深/码率/声道 | LMS 用 `songinfo ... tags:rTIoQ` 读取码率/采样率/位深/格式，`OpenSubsonic` 用歌曲元数据中的 `bitRate/samplingRate/bitDepth/channelCount/suffix`；`flutter analyze` 无问题、`flutter test` 67 项全绿；`dart run tool/probe_audio_fields.dart` 真实服务 PASS：FLAC · 44.1 kHz · 16 bit · 815 kbps VBR |
| G2（已完成） | 统一服务器管理：连接页列出 LMS + 所有 OpenSubsonic 服务器，支持切换/添加/修改/删除；每台服务器下展示自己的配置；LMS 下直接提供命名、输出设备扫描与命名、完整参数配置；OpenSubsonic 下提供测试连接与状态；曲库页只保留曲库功能并显示当前服务器连接状态 | `AppSettings` 增加 `lmsName`，空凭证路径自动回退到默认凭证文件（修复切到 OpenSubsonic 后曲库为 0）；`flutter analyze` 无问题、`flutter test` 74 项全绿；`dart run tool/probe_server_settings.dart` 真实配置 PASS：Navidrome 0.55.2 可达、61 张专辑 |
| M5（已完成） | 服务端元数据与层级结构：两端专辑/曲目承载年份、曲风、曲目号、光盘号、时长、播放次数、路径；曲库页「全部/艺术家/流派/年份」索引与下钻；OpenSubsonic `getArtists` / `getGenres` / `getAlbumList2?type=byGenre,byYear` 服务端索引与过滤；LMS `artists` / `genres` 服务端索引，专辑曲风从 `tracks` 回填（album 接口不带 genre） | `lib/core/models.dart` 扩展 `AlbumInfo` / `SongInfo` 并新增 `ArtistInfo` / `GenreInfo` / `LibraryGrouping`；`lib/navidrome/subsonic.dart` + `lib/lms/library.dart` 纯解析；`lib/core/services.dart` 新增四个服务端索引/过滤函数；`flutter analyze` 无问题、`flutter test` 81 项全绿；`dart run tool/probe_library_metadata.dart` 真实服务 PASS：LMS 60 张/105 艺人/12 曲风（本地层级 32 艺人·12 曲风·1 年份），Navidrome 61 张/32 艺人/12 曲风、曲目号/光盘号/路径各 32/32，服务端曲风 Pop → 32 张、年份 2026 → 1 张 |
| M4（已完成） | release 打包 / adhoc 签名 / zip+dmg 归档 / 安装到 `/Applications` | `bash tool/package.sh` 一条命令：`flutter analyze/test/build --release` → 核心 sha256 校验 → 核心单独 adhoc 签名 → 签名后回写 manifest → `--deep` 签整包 → 去 quarantine → `dist/Sonora-<ver>.zip` + `.dmg` + `SHA256SUMS`；安装版实测首次启动时从 bundle 自动复制核心，播放器 `connected=1` |
| U1（已完成） | 升级页主体/核心两轨「下载 + 校验」，不自动替换 | `lib/core/updates.dart`：atom 版本/发布说明、SourceForge RSS（版本+md5+filesize+链接）纯解析 + 单测；`verifyAppArchive`（下载 zip → SHA256SUMS 校验 → zip 内含 `Sonora.app/Contents/Info.plist`）、`verifyCoreArchive`（下载 dmg → md5+size → 挂载 → 二进制 sha256）→ `VerifyResult`。UI 新增第 4 个「升级」页签，headless 钩子 `SONORA_AUTO_UPDATE=1` + `SONORA_APP_ZIP`/`SONORA_APP_SUMS`/`SONORA_CORE_VERIFY`。端到端实测：主体 19MB zip（SHA256+结构通过）、核心 2.3MB dmg（md5+size+sha256 通过）；篡改 zip 被 SHA256 拒绝停在 hash 阶段 |
| U2（已完成） | 主体/核心「替换 + 回滚」：`lib/core/installer.dart` 备份→暂存→同目录 rename 交换→健康检查→失败自动回滚；两轨均支持按备份 ID 手动回滚 | `dart run tool/probe_install.dart` 在临时目录模拟 `/Applications` 与用户核心目录：主体 2.0.18→2.1.0 替换成功、回滚回 2.0.18；核心 dmg 校验→签名→安装后 hash=`244e440d...`，手动回滚恢复原 hash=`46857580...`；模拟健康检查失败时 `rolledBack=true` 且旧二进制 hash 完整恢复。UI 第 4 页签新增「安装替换主体 / 核心」「回滚主体 / 核心」与备份选择器；headless 追加 `SONORA_APP_INSTALL` / `SONORA_CORE_INSTALL` / `SONORA_ROLLBACK` 与假目标路径注入 |

发布版本：与主线延续，v2 重写版首个正式包为 **2.3.0**（`pubspec.yaml` 的 `version: 2.3.0+5`）；`CFBundleShortVersionString=2.1.0`，高于远端 `v2.0.18`。归档输出到 `dist/`（已 gitignore）。

签名顺序要点：核心 `Resources/Core/squeezelite` 是裸 Mach-O，`codesign --deep` 不会自动签它，必须先单独 `codesign --force --sign -`；签名会改变文件 sha256，所以要在签整包**之前**用签名后 hash 回写 bundle 内的 `core-manifest.json`，否则 manifest 与实际分发核心不符、自检必然失败。

注意 P0/M3 依赖一个**真实在线播放器**，但不再依赖人工启动。app/probe 负责把打包核心复制到用户目录并拉起。LMS 的 `players count` 会把已断开的残留条目算进去，因此一律用 `connected == 1` 判定在线；若在线数为 0，按「core 启动日志 → LMS 凭证 → 音频设备」顺序诊断。

升级轨数据来源约束：`github.com/songboxiang/sonora` 只有 tag 没有正式 GitHub Release，Releases API 返回 404，`releases.atom` 只给版本号与 tag 链接、没有 asset 地址。因此主体下载 URL 由升级页手动填写（配合 `SHA256SUMS` 地址），校验逻辑不假设任何固定下载地址；远端确实发布 asset 后可直接填入。核心轨相反，SourceForge RSS 自带 md5/filesize/下载链接，全自动。两轨下载校验后可直接替换，见 U2。连接与曲库配置见 L1。

macOS 本地网络权限：app 已声明 `NSLocalNetworkUsageDescription` 并使用独立 bundle id `com.songboxiang.sonora.v2`。首次手动打开时若系统询问“是否允许访问本地网络”，必须点允许，否则 LMS/Navidrome 连接会以 `No route to host` 失败。SSH 下的无界面进程没有授权界面，因此该场景的验证以命令行探针和 root 授权进程为准。

构建约束：Xcode 27 不再接受 10.15 部署目标。`Runner.xcodeproj` 与 `macos/Podfile`（含 `post_install` 强制覆盖所有 Pod target）都设为 12.0；否则新增 `just_audio` / `audio_session` 后 CocoaPods 生成的工程会因为 10.15 而构建失败。

播放边界：`NavidromeAudio.playSong()` 对 `AudioPlayer.play()` 加 3 秒超时，避免无音频设备的无界面环境把控制路径卡死；`NavidromeAudio.streamUrl()` 只带 md5 token，绝不发明文密码，也不带对二进制流无意义的 `f=json`。LMS 与 Navidrome 音源互斥：开始客户端流会停止 squeezelite 核心，连接 LMS 会停止客户端音频。

## 9. 明确不做

- 不做 ASR 字幕（已定）
- 不用 WebView / Python bridge（旧版动作条的坑）
- 不做歌单/搜索/歌词等扩展，先把连接→发现→播放→拖动这条主干打通

## 10. 需要你拍板

1. 核心策略（已定）：squeezelite 随 app 打包并自动拉起；验证时不再需要你手动启动。
2. 凭证导入：是否允许 v2 读取旧版 `~/.squeezelite_gui/config.json`（只读）来自动填账号密码？
3. 产物位置：编译产物留在 VM，还是后续要传回宿主 Mac 使用？

## 11. 打包与升级（详见 UPGRADE.md）

Squeezelite 播放核心随程序打包，但运行时使用用户目录里的可升级副本（不修改自身签名 bundle）。
核心启动参数已实测定死：`-s <lms_host>:<slim_port>`（默认 3483，**不是** JSON-RPC 的 9000）、`-n <播放器名>`、`-m <稳定本地管理 MAC>`。
其中 `-m` 用来避开 LMS 上残留的 `02:00:00:00:00:00`（实测该 MAC 收 HELO 后不注册），MAC 由主机名/用户稳定派生。
升级体系分四条轨道：程序主体与 squeezelite 可自动升级；LMS 服务端与 Navidrome 只做版本校验、
展示更新内容并提示手动升级。四条轨道共用同一条升级流水线，差异只在数据源实现。

为免将来返工，M0 阶段就要定义 MusicLibrary 与 UpdateSource 两个接口：LMS 是第一个实现，
Navidrome 后接；升级页只依赖 updateInfo()，不写死任何 LMS 专属字段。

Navidrome 与 LMS 的播放模型不同：LMS 是外部播放器（squeezelite 注册后受控），Navidrome 是客户端
直接播放 HTTP 音频流，没有「播放器注册」概念。MusicLibrary 需要 playbackMode 字段区分
external_player / client_stream，播放页按模式走不同路径；这一条会影响 M3，需在编码前定死。
完整方案、数据源实测、校验/回滚/清理策略见 docs/UPGRADE.md。

## 12. 曲库元数据缓存策略（v2.5 起）

判断：**需要缓存**。启动与切服务器时，LMS 的逐专辑封面补全和 OpenSubsonic 的
`ping + getAlbumList2 + getArtists + getGenres` 是响应变慢的主要来源；这些结果
在短时间内几乎不变，适合本地复用。

- **缓存内容**：仅专辑/曲目/艺人/流派的元数据 JSON（`AlbumInfo` 等 `toJson`）。
  封面与音频一律不进缓存，仍走 Flutter 图片缓存与 HTTP 流。
- **位置与键**：`~/Library/Caches/Sonora/metadata/v1.json`；键含服务器 id
  （`nav:<serverId>:...`）或 LMS 标记（`lms:albums:<coverMode>`），切服务器不会串数据。
- **新鲜期**：15 分钟内命中缓存直接渲染，不发网络请求；超时则先展示缓存
  （stale-while-revalidate），后台拉取成功后覆盖。
- **保留时长**：7 天。超过 7 天（按写入时间与最近使用时间两者判断）的条目在启动时清理。
- **容量上限**：序列化 JSON 8 MiB；写入时超出即按 `usedAt` 从最久未使用条目开始淘汰，
  直到低于上限。艺人头像通常只有几十条，单独缓存 1 天、保留 30 天。
- **垃圾清理**：启动时 `prune()` 原子重写（临时文件 + rename），损坏文件直接忽略并重建；
  删除服务器后它的键会在 7 天内自然过期，不会留下孤儿数据。
- **手动入口**：设置 → 服务器 →「曲库元数据缓存 → 查看 / 清理」，显示条目数、体积、
  最旧天数，可一键清空。
- **失败策略**：缓存读写全程 best effort，任何 IO 异常都不影响曲库加载与播放。

## 13. 大屏模式（v2.5.1 起，独立视觉设计）

大屏不再复用播放器页面全屏，而是独立的 `lib/ui/big_screen.dart`：

- **环境层**：封面全幅模糊底图 + 径向暗角，保证亮封面下文字仍清晰；`RepaintBoundary` 隔离模糊，轮询不重复栅格化。
- **主舞台**：超大封面（按窗口宽高自适应 250–520px）配薄荷色光晕，曲目名 40px、艺人与专辑合并展示，右下音质胶囊显示格式/采样率/位深/无损。
- **歌词焦点**：右侧独立歌词卷轴，当前行 22px 薄荷色加粗并自动居中，已唱行与未唱行分级变暗；无歌词/隐藏时给出明确占位。
- **控制坞**：底部半透明玻璃条承载进度、时间、播放控制、音量与播放模式；轻触封面或右上角「沉浸模式」隐藏全部控件，只留封面与歌词，再轻触即可恢复。
- **资料面板**：歌手、专辑与播放列表以玻璃卡片挂在歌词区下方，开关沿用播放器页的四向按钮，状态共享。
- **响应式**：宽屏左右分栏，窄屏改为上下布局；面板与音量在窄屏自动收起，避免溢出。

### v2.5.2 交互微调

- 大屏控制坞默认只保留细进度条与播放/暂停键，顶栏「展开控制」开关才显示时间、上一首/下一首、音量与播放模式；沉浸模式下仍整体隐藏。
- 普通播放器底部「当前播放效果 / 曲目资料」默认收起，新增「曲目资料」开关，与歌词、歌手、专辑、播放列表并列；大屏同样可通过该开关把资料作为卡片打开。
- 进度条滑块半径缩到 5px 并降低金色不透明度，轨道减细；全局滑块默认半径同步缩到 6px。

## 14. 在线歌词与双地址服务器（v2.6.0）

### 歌词来源策略

- 默认只读音乐服务器歌词：LMS 走 `songinfo tags:wlc` → Music & Artist Information 插件；OpenSubsonic 走 `getLyricsBySongId`。不再自动联网覆盖服务器歌词。
- 用户主动点歌词区「更换歌词」才联网：`lib/lyrics/online.dart` 并行搜索内置 QQ 音乐、网易云音乐、酷狗音乐，以及设置里手动添加的自定义歌词服务器；结果按来源列出，点选后下载 LRC 并应用。
- 酷狗返回 base64 LRC，统一解码；三家接口均用 `tool/verify_lyrics_online.dart` 做过真实联网验证（不进 CI，避免外部接口导致测试不稳定）。
- 歌词时间微调：`-0.5s / +0.5s` 按钮，正值表示歌词延后；高亮计算使用 `position - offset`，换歌词后自动归零。普通播放器与大屏歌词区共用同一组工具。

### 自定义歌词服务器

设置 → 服务器页底部「歌词服务器（自定义）」可增/改/删。每条配置保存名称、搜索 URL 模板与歌词 URL 模板，支持 `{query}` / `{id}` / `{accesskey}` 占位符；搜索约定返回 `songs` 数组（id/title/artist/album），歌词约定返回 `lyric` / `lrc` / `content` 或纯 LRC 文本。

### OpenSubsonic 内外网双地址

`OpenSubsonicServer` 增加 `externalHost`。连接/切服务器/加载曲库/播放前用 3 秒 ping 依次探测内网与外网，命中即缓存该服务器实际使用的地址；host 允许 `https://域名[:端口]`，`NavidromeTarget.baseUrl` 保留 scheme。修改地址会清掉缓存强制重探。

### v2.6.1 歌词自动滚动

- 普通播放器歌词列表绑定独立 `ScrollController`，以固定行高 32px 布局；高亮行变化时通过 `postFrame` 把该行滚到视窗中央，切歌与换歌词会重置定位。
- 大屏歌词改用独立控制器，避免与播放器列表同时挂载冲突；进入大屏时立即定位当前行，歌词内容/行数/可见性变化时重新居中。
- 居中与边界钳制抽为 `lyricCenteredOffset()` 纯函数，由 `test/lyrics_scroll_test.dart` 覆盖；大屏补充「进入即定位」组件测试。

### v2.8.1 专注舞台编辑化与大屏状态同步

专注模式重做为编辑式非对称舞台：封面锚定左侧、64px 大标题跨界压住封面边缘、右上角发丝
竖排标识与顶部 NOW FOCUSING 呼吸点，控制条为无玻璃发丝线；标题层不参与命中测试，封面
仍可完整轻触退出。大屏是独立 Navigator 路由，主界面 setState 原本不会重建它，导致空格
播放后图标停留旧值；现在主界面状态更新后经 postFrame 通知独立 revision，路由内控制与
面板跟随刷新，并加回归测试验证音量键改变大屏滑块值。

### v2.8.0 专注聆听室与全局快捷键

专注模式不再是「大屏页隐藏控件」，而是独立的聆听室：暖薄荷径向光晕背景、呼吸封面光圈、
46px 标题与单句焦点歌词、发丝级进度/控制条，并保留轻触封面与 ESC 两种退出方式。
键盘层新增全局快捷键：空格播放/暂停（输入框与已聚焦按钮不劫持），MacBook 媒体键
（播放/暂停、上一首/下一首、音量、静音）由 AppKit 层桥接，因为系统媒体键是
system-defined 事件而非普通 keyDown。专注模式下 Escape 在原生层被吞掉，只退出专注
模式，不退出 macOS 全屏；再次按 Escape 才退出全屏。

### v2.7.0 UI 精修与性能整理

视觉定调为「克制深色音乐专注风」：深青玻璃为底、薄荷绿单点强调、暖金只用于进度与收藏；
封面是唯一中心，层级靠精确字号/字距/留白建立。主题层统一玻璃微描边与两级阴影、圆形控制键
加入克制的悬停抬升；大屏界面统一 24/12/8 间距节奏、标题收紧字距、歌词焦点加柔光、滚动改
240ms 缓动；主界面把浅灰信息卡改为主题玻璃卡并修正 9/10px 小字。

性能侧合并了 LMS 曲库加载中重复的全量 3000 曲目拉取（一次网络请求同时补流派与封面），
缓存 key 加入 host:port 防止多服务器串数据，日志改为独立 ValueNotifier 避免每行日志重建整棵
播放树，日志绘制去除 O(n²) 反转 LMS 曲目增强逻辑抽为纯函数并加回归测试。

### v2.6.3 曲库切换非阻塞

Navidrome → LMS 切换改为「先切可见状态、后台加载」：点击后立即切换曲库/音源并给出
「正在切换到 LMS…」提示，停止播放设 2 秒上限；LMS 探测、squeezelite 启动（含最长
15 秒播放器注册等待）与曲库增强全部移出切换关键路径，切换后自动返回主界面，避免
设置页假死。此前 v2.6.2 仅优化了 Navidrome 服务器间切换。

### v2.6.2 专注模式与服务器切换

- 大屏「专注模式」（沉浸模式）隐藏顶栏与控制坞后，底部居中保留上一首 / 播放暂停 / 下一首三个圆形按钮，轻触封面仍可恢复全部控件。
- 服务器切换：点击后立刻显示「正在切换到 X」并刷新设置页；切服务器/切曲库/改地址都会清除内外网解析缓存；探测结果按服务器复用，判定不可达时直接保留缓存曲库，不再对同一死地址重复发三轮请求；切换完成（含失败）自动退出设置页回到曲库。
