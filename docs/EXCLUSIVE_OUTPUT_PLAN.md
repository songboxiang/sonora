# Sonora 真独占（bit-perfect）输出方案路径

> 目标：让 Sonora 在支持的用户机上做到「音频数据不经系统 SRC / 不被系统混音改写，
> 按曲目原始采样率与位深送达 DAC」，并提供可验证的诊断证据。
> 本文只给路径与分期，不含对播放核心的改动。

## 0. 现状（基于代码与包的实证）

| 路径 | 输出后端 | 独占能力 | 结论 |
|---|---|---|---|
| LMS 模式 | squeezelite 核心（独立进程） | `-a <latency>:0` 时禁止 macOS 重采样，直接对接 CoreAudio 设备 | **已经接近独占/bit-perfect**，`lib/audio/diagnostics.dart` 已有 30+ 项评分与日志证据 |
| Navidrome 模式 | flutter_soloud 5.4.3 → SoLoud → miniaudio → 系统默认设备 | Dart 层只能设 `sampleRate` / `bufferSize` / `device` / `lowLatency`；**没有 exclusive flag**，macOS 走共享设备 | **无法保证 bit-perfect**，诊断报告里已明确写「经系统混音」 |

关键点：SoLoud 的 C++ 源码里 macOS 走 miniaudio 的 CoreAudio 后端（`src.cmake:192`），
Dart 的 `init()` 没有暴露 `ma_device` 的独占/格式协商参数。所以"给 SoLoud 加个开关"
这条路在现版本不存在，必须分轨处理。

## 1. 总体策略：分轨而非一刀切

1. **LMS 轨**：保留 squeezelite 作为专业输出的"黄金路径"。补齐方向是把已有的
   `-a n:0` 配置 + 诊断报告做成设置页一键开启/验证，让用户有明确的"独占模式"开关与证据。
   这是**最低成本、最高确定性**的真独占。
2. **Navidrome 轨**：分平台处理。macOS 上通过 miniaudio 的设备格式协商尽量贴近 bit-perfect；
   Windows 上 miniaudio 原生支持 WASAPI 独占，是最容易拿到真独占的平台；
   iOS 受系统限制只能做到"无 SRC 路径"，无法独占。
3. **统一抽象**：新增 `AudioOutputCapability` 概念（能力探测 + 模式选择 + 证据报告），
   两条轨共用同一套 UI 与诊断，避免用户理解两套逻辑。

## 2. 分平台路径

### 2.1 macOS（主力平台）

- **路径 A（推荐，LMS 轨）**：squeezelite + `-a 10:0`，独占 DAC。
  落地动作：设置页增加"独占输出（LMS）"开关，映射到 `CoreParams.allowResample=false`；
  诊断按钮输出当前是否锁定到曲目采样率、有无 resample 字样。已有代码，只差 UI 串联。
- **路径 B（Navidrome 轨，尽力而为）**：miniaudio 在 macOS 用 CoreAudio 共享设备，
  它能协商设备格式，但**系统混音器仍可能重采样**。可行性做法：
  1. 用 `listPlaybackDevices()` 让用户选固定 DAC（不跟随系统默认）；
  2. 用 `SoLoud.init(sampleRate: 曲目采样率)` 在切歌时按源采样率重建引擎，
     减少一次 SRC（代价：重建引擎会短暂中断，需与切歌时序合并）；
  3. 在诊断里如实标注"格式已对齐但未独占"，**不向用户谎称 bit-perfect**。
- **不建议**：自己 fork miniaudio 改 CoreAudio 后端去拿 `kAudioHardwareProperty` 独占——
  macOS 的 CoreAudio 本身没有 Windows 那种独占模式，投入大且收益不确定。

### 2.2 Windows

- miniaudio 原生支持 WASAPI exclusive。路径：`ma_device` 指定 `wasapi.exclusive = true`，
  并把设备格式设为源格式（16/24/32 bit, 采样率）。
- Sonora 需要：把flutter_soloud的 Windows 原生后端打上开关补丁（或等待上游支持），
  在 Dart 层加 `exclusive: true` 参数透传；设置页在检测到 Windows 时才显示独占开关。
- 这是三端里**技术收益最明确**的一端，但需要先做 Windows 移植（见第 4 节路线）。

### 2.3 iOS / Android

- iOS：系统不允许独占，AudioSession 只有 category/route；能做的最好是关闭混音重写、
  使用源采样率，诊断标注"系统路径，非独占"。不要承诺 bit-perfect。
- Android：AAudio 的 MMAP 低延迟路径（`lowLatency: true`）接近直通但已被 SoLoud 使用；
  "exclusive"概念不适用，重点转为"无 DSP 处理 + 采样率对齐"。
- 结论：移动端只做能力探测与如实标注，不追求独占开关。

## 3. 需要新增的抽象（设计，不实现）

```
enum OutputMode { systemMix, formatMatched, exclusive }
class AudioOutputCapability {
  final bool canExclusive;       // 平台+后端决定
  final bool canMatchRate;       // 能否按源采样率重建
  final OutputMode selected;
  final String evidence;         // 诊断文本
}
```

- 数据源：LMS 轨读 squeezelite 日志（已有 `parseLoggedRates` / `parseResampleEvidence`）；
  Navidrome 轨读当前 `AudioInfo.sampleRate` + 引擎实际 `sampleRate` + 平台能力表。
- UI：设置→音频输出，显示"当前模式 / 是否独占 / 证据"；诊断按钮复用 `AudioDiagnostic`。

## 4. 分期路线（按投入产出排序）

| 期 | 内容 | 交付物 | 风险 |
|---|---|---|---|
| P0 | LMS 轨独占开关 + 诊断一键验证；UI 串联现有 `allowResample` | 设置页开关、诊断报告增强 | 低（已有代码） |
| P1 | Navidrome 轨设备选择 + 按源采样率重建引擎；能力探测与如实标注 | `AudioOutputCapability`、设置页模式显示 | 中（切歌时序要小心） |
| P2 | Windows 移植 + miniaudio WASAPI exclusive 开关 | Windows 版独占模式 | 中高（需平台移植） |
| P3 | 移动端能力标注与采样率对齐 | 统一诊断 UI | 低 |

## 5. 验收标准（怎么证明"真的独占"）

1. LMS 轨：诊断报告显示采样率与曲目一致、核心日志无 resample/convert/SRC 字样、
   `allowResample=false`。三项全过才标"bit-perfect"。
2. Windows 轨：设备属性显示独占模式、抽样率=源采样率、播放中其他应用无法打开同一设备。
3. Navidrome/macOS 轨：只标"格式匹配"，**永不标 bit-perfect**。
4. 所有模式：切换输出模式后不出现音轨叠加、进度条错乱（需要回归现有播放测试）。

## 6. 明确不做的事

- 不把 SoLoud 换成 AVAudioPlayer/AVPlayer（已证明 FLAC 时长与完成事件不可靠）。
- 不为 macOS 写自定义 CoreAudio 独占后端（系统不支持，投入无回报）。
- 不在诊断里把"格式匹配"包装成"独占"，避免误导用户付费。
