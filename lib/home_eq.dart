part of "main.dart";

// Parametric EQ controls, split from the home state so main.dart stays small.
extension _SonoraHomeEqMethods on _SonoraHomeState {
  String _eqStatusText() {
    if (!_settings.eqEnabled) return tr("未启用");
    final name = tr(presetLabelFor(_settings.eqBands));
    return _settings.eqBypass
        ? "$name · ${tr('旁通')}"
        : "$name · ${tr('已启用')}";
  }

  List<Widget> _eqSettingsWidgets() {
    return <Widget>[
      const Divider(height: 18),
      SwitchListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: Text(tr("参数均衡器")),
        subtitle: Text(tr("10 段 PEQ，仅作用于 Navidrome 播放链路。")),
        value: _settings.eqEnabled,
        onChanged: (value) async {
          _applySetting(() => _settings.eqEnabled = value);
          _audio?.configureEq(enabled: value);
          await _saveSettings();
        },
      ),
      if (_settings.eqEnabled) ...<Widget>[
        Row(
          children: <Widget>[
            const SizedBox(width: 90, child: Text("预设")),
            Expanded(
              child: DropdownButton<String>(
                isExpanded: true,
                value: presetLabelFor(_settings.eqBands),
                items: <DropdownMenuItem<String>>[
                  for (final preset in builtinEqPresets)
                    DropdownMenuItem<String>(
                      value: preset.name,
                      child: Text(tr(preset.name)),
                    ),
                  DropdownMenuItem<String>(
                    value: "自定义",
                    child: Text(tr("自定义")),
                  ),
                ],
                onChanged: (value) async {
                  if (value == null) return;
                  final preset = findEqPreset(value);
                  if (preset == null) return;
                  final bands = preset.bands();
                  _applySetting(() => _settings.eqBands = bands);
                  _audio?.configureEq(bands: bands);
                  await _saveSettings();
                },
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: () async {
                _applySetting(() => _settings.eqBypass = !_settings.eqBypass);
                _audio?.configureEq(bypass: _settings.eqBypass);
                await _saveSettings();
              },
              child: Text(
                _settings.eqBypass ? tr("恢复 EQ") : tr("A/B 旁通"),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              for (var i = 0; i < _settings.eqBands.length; i++)
                _eqBandSlider(i),
            ],
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () async {
              final bands = flatEqBands();
              _applySetting(() => _settings.eqBands = bands);
              _audio?.configureEq(bands: bands);
              await _saveSettings();
            },
            icon: const Icon(Icons.restart_alt, size: 14),
            label: Text(tr("重置为平直")),
          ),
        ),
        const Text(
          "横轴为频率、纵轴为增益（1.0 = 0 dB 线性幅度）；A/B 旁通立即对比原始声音。",
          style: TextStyle(fontSize: 11, color: SonoraColors.text3),
        ),
      ] else
        const Text(
          "LMS 模式由 squeezelite 在服务器端解码，无法使用本机 PEQ；频谱可由 -v 旁路读取。",
          style: TextStyle(fontSize: 11, color: SonoraColors.text3),
        ),
    ];
  }

  /// Conventional graphic-EQ layout: one vertical fader per frequency band,
  /// bands arranged left to right along the frequency axis.
  Widget _eqBandSlider(int i) {
    final band = _settings.eqBands[i];
    final label = band.frequency >= 1000
        ? "${(band.frequency / 1000).toStringAsFixed(band.frequency >= 10000 ? 0 : 1)}k"
        : "${band.frequency.round()}";
    final gain =
        "${band.gainDb >= 0 ? '+' : ''}${band.gainDb.toStringAsFixed(1)}";
    return SizedBox(
      width: 52,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            height: 18,
            child: Text(
              gain,
              style: const TextStyle(fontSize: 9, color: SonoraColors.text2),
            ),
          ),
          RotatedBox(
            quarterTurns: 3,
            child: SizedBox(
              width: 120,
              height: 34,
              child: Slider(
                value: band.gainDb,
                min: -eqMaxDb,
                max: eqMaxDb,
                divisions: 48,
                label: "$gain dB",
                onChanged: (value) {
                  _applySetting(
                    () => _settings.eqBands[i] = band.copyWith(gainDb: value),
                  );
                  _audio?.configureEq(bands: _settings.eqBands);
                },
                onChangeEnd: (_) => unawaited(_saveSettings()),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: const TextStyle(fontSize: 10, color: SonoraColors.text2),
          ),
          Text(
            "Hz",
            style: const TextStyle(fontSize: 8, color: SonoraColors.text3),
          ),
        ],
      ),
    );
  }
}
