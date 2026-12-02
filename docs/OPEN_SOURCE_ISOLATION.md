# Sonora 开源核心 / 商业模块隔离设计

## 1. 目标

保持现有仓库可完全开源，同时让未来的 Pro 功能商用时不污染开源代码、不被 GPL 类
协议传染、也不需要把闭源代码推到公开分支。

## 2. 依赖协议盘点（实证，读 pub-cache 的 LICENSE 文件）

| 依赖 | 协议 | 闭源商用 |
|---|---|---|
| Flutter / Dart（SDK） | BSD-3-Clause | 允许 |
| flutter_soloud 5.4.3 | MIT | 允许 |
| just_audio 0.10.6 | MIT | 允许 |
| http 1.6.0 | BSD-3 | 允许 |
| crypto 3.0.3 | BSD-3 | 允许 |
| lpinyin 2.0.3 | BSD-2 | 允许 |

结论：**当前依赖对闭源商业化全部友好，没有 GPL/LGPL 强传染依赖**。
注意：如果在 Pro 里引入 ffmpeg/某些滤镜库，需单独核对协议（GPL 版本不可用）。

## 3. 代码边界

```
lib/pro/contracts.dart   <- 开源：抽象契约 + 注册表（唯一越界入口）
pro/                     <- 闭源：具体实现，.gitignore 排除，不进公开仓库
```

- 开源核心只依赖 `contracts.dart`；Pro 实现依赖核心契约，**反向无依赖**。
- `ProRegistry.install()` 只在 Pro 构建入口调用一次；默认（社区版）不调用，
  所有 `isAvailable()` 返回 false，核心行为与现在完全一致。
- 这让同一份 `lib/` 源码可以构建两个产物：
  - 社区版：`flutter build`（默认），不含商业代码；
  - Pro 版：CI 里把私有 `pro/impl/` 复制进 `lib/pro/` 后构建，产物含商业逻辑。

## 4. 商业化切入点（建议顺序）

1. `advancedDsp`：EQ/响度，符合真正"专业播放器"卖点，可通过 SoLoud 的
   parametric eq / compressor 滤镜接入，改动集中。
2. `cloudSync`：歌单/歌词/设置云同步，需要服务端与账号，投入大但形成持续收入。
3. `premiumTheme`：主题包，成本最低但付费意愿弱，适合作为附赠。

不建议把现有基础功能（播放、缓存、刮削、歌词缓存）改为付费——那会破坏已建立的
用户信任，且这些代码已经公开，无法收回。

## 5. 授权校验边界

- 核心只看到 `LicenseProvider.allows(feature) -> bool`，不接触 key 格式与签名；
- 校验逻辑（RSA 验签、设备指纹、宽限期）全部在 `pro/` 内；
- 私钥永不入库、不入包；Pro 版可做代码混淆（`--obfuscate`）增加绕过成本，
  但不追求绝对防破解，重点是可升级与服务价值。

## 6. 落地检查清单

- [x] 依赖协议盘点无 GPL
- [x] 开源侧契约 `lib/pro/contracts.dart`
- [x] 私有目录 `pro/` 与 `.gitignore` 排除
- [ ] 首个 Pro 模块实现（建议 advancedDsp）
- [ ] Pro 构建脚本（CI 注入私有源码）
- [ ] 授权服务与 key 发放流程

## 7. 回归保护

`test/pro_isolation_test.dart` 守卫两条规则：核心不 import `pro/` 私有实现；
未注入时所有 Pro 功能不可用。这样任何"为了省事直接在 main.dart 写商业逻辑"的改动都会被测试拦下。
