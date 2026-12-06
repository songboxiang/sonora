part of "main.dart";

// Audio quality / DSP page plus the full-screen spectrum view.
// Kept in a part so main.dart stays below the split threshold.

extension _SonoraHomeDspMethods on _SonoraHomeState {
  /// The settings screen is a pushed route that rebuilds from _settingsRevision.
  /// setState() alone only rebuilds the home route underneath it, so audio
  /// controls must bump the revision to repaint immediately.
  void _applySetting(void Function() mutate) {
    setState(mutate);
    _settingsRevision.value++;
  }

  List<Widget> _dspSettingsWidgets() {
    return <Widget>[
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(tr("音质与 DSP"), style: SonoraType.displayOf(17)),
              const SizedBox(height: 6),
              const Text(
                "输出设备、采样率、均衡器与频谱集中在这里；服务器页只负责连接与曲库。",
                style: TextStyle(fontSize: 12, color: SonoraColors.text3),
              ),
              const Divider(height: 24),
              Text("LMS · squeezelite", style: SonoraType.displayOf(14)),
              SizedBox(height: 6),
              _statusRow(tr("核心状态"), _coreStatus),
              _statusRow(
                tr("输出设备"),
                _coreParams.deviceName.isEmpty ? tr("默认") : _coreParams.deviceName,
              ),
              _lmsVisSwitch(),
              if (_coreParams.visualization) ...<Widget>[
                SpectrumBars(bars: _spectrumBars, height: 52),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _openSpectrumScreen,
                    icon: const Icon(Icons.graphic_eq, size: 15),
                    label: Text(tr("查看全屏频谱")),
                  ),
                ),
              ],
              const Divider(height: 24),
              Text("Navidrome · SoLoud", style: SonoraType.displayOf(14)),
              const SizedBox(height: 6),
              ..._navAudioSettingsWidgets(),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _openSpectrumScreen,
                  icon: const Icon(Icons.graphic_eq, size: 15),
                  label: Text(tr("查看全屏频谱")),
                ),
              ),
              const Divider(height: 24),
              const Text(
                "频谱取自旁路 16-bit 副本，只用于可视化；不能做 bit-perfect 或 SRC 诊断。",
                style: TextStyle(fontSize: 11, color: SonoraColors.text3),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    ];
  }

  bool get _spectrumEnabled => _source == "navidrome"
      ? _settings.navVisualization
      : _coreParams.visualization;

  String get _spectrumLinkName =>
      _source == "navidrome" ? "Navidrome · SoLoud" : "LMS · squeezelite 旁路";

  void _openSpectrumScreen() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _SpectrumPage(
          bars: _spectrumBars,
          linkName: _spectrumLinkName,
          enabled: _spectrumEnabled,
        ),
      ),
    );
  }

  BigScreenToggle _spectrumToggle() {
    return BigScreenToggle(
      icon: Icons.graphic_eq,
      tooltip: tr("实时频谱"),
      active: _spectrumEnabled,
      onTap: _openSpectrumScreen,
    );
  }

  Widget _smallSpectrumToggle() {
    return _smallToggle(
      Icons.graphic_eq,
      "实时频谱",
      _spectrumEnabled,
      _openSpectrumScreen,
    );
  }
}

class _SpectrumPage extends StatelessWidget {
  const _SpectrumPage({
    required this.bars,
    required this.linkName,
    required this.enabled,
  });

  final ValueNotifier<List<double>> bars;
  final String linkName;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    // Fill the available viewport; only keep a readable minimum. The old
    // 640px cap left a large dead band at the bottom on tall windows.
    final available = MediaQuery.sizeOf(context).height - 208;
    final spectrumHeight = available > 260 ? available : 260.0;
    return Scaffold(
      appBar: AppBar(
        leading: sonoraBackLeading(),
        title: Text(tr("实时频谱"), style: SonoraType.displayOf(17)),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _SpectrumInfoRow("播放链路", linkName),
            _SpectrumInfoRow("频谱状态", enabled ? tr("已启用") : tr("未启用")),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: SonoraColors.surface,
                borderRadius: BorderRadius.circular(12),
              ),
              child: ValueListenableBuilder<List<double>>(
                valueListenable: bars,
                builder: (context, values, _) => SizedBox(
                  height: spectrumHeight,
                  width: double.infinity,
                  child: values.isEmpty
                      ? Center(
                          child: Text(
                            enabled
                                ? "等待音频数据，开始播放后显示频谱"
                                : "频谱未开启：到 设置 → 音质 打开对应链路的频谱开关",
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 12,
                              color: SonoraColors.text3,
                            ),
                          ),
                        )
                      : SpectrumBars(
                          bars: bars,
                          height: spectrumHeight,
                          showScale: true,
                          showResponseCurve: true,
                        ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              "琥珀曲线是频响包络，底部刻度为近似频率（40 Hz–20 kHz 对数轴）。"
              "LMS 走 squeezelite -v 旁路共享内存；Navidrome 走 SoLoud FFT，"
              "两者都是 16-bit 可视化副本，不影响音频输出与码率直通。",
              style: TextStyle(fontSize: 11, color: SonoraColors.text3),
            ),
          ],
        ),
      ),
    );
  }
}

class _SpectrumInfoRow extends StatelessWidget {
  const _SpectrumInfoRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 76,
            child: Text(
              "$label：",
              style: const TextStyle(fontSize: 11, color: SonoraColors.text3),
            ),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: SonoraColors.text2),
            ),
          ),
        ],
      ),
    );
  }
}
