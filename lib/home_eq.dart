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
          setState(() => _settings.eqEnabled = value);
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
                  setState(() => _settings.eqBands = bands);
                  _audio?.configureEq(bands: bands);
                  await _saveSettings();
                },
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: () async {
                setState(() => _settings.eqBypass = !_settings.eqBypass);
                _audio?.configureEq(bypass: _settings.eqBypass);
                await _saveSettings();
              },
              child: Text(
                _settings.eqBypass ? tr("恢复 EQ") : tr("A/B 旁通"),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        for (var i = 0; i < _settings.eqBands.length; i++) _eqBandSlider(i),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () async {
              final bands = flatEqBands();
              setState(() => _settings.eqBands = bands);
              _audio?.configureEq(bands: bands);
              await _saveSettings();
            },
            icon: const Icon(Icons.restart_alt, size: 14),
            label: Text(tr("重置为平直")),
          ),
        ),
        const Text(
          "增益为线性幅度换算（1.0 = 0 dB）；A/B 旁通立即对比原始声音。",
          style: TextStyle(fontSize: 11, color: SonoraColors.text3),
        ),
      ] else
        const Text(
          "LMS 模式由 squeezelite 在服务器端解码，无法使用本机 PEQ；频谱可由 -v 旁路读取。",
          style: TextStyle(fontSize: 11, color: SonoraColors.text3),
        ),
    ];
  }

  Widget _eqBandSlider(int i) {
    final band = _settings.eqBands[i];
    final label = band.frequency >= 1000
        ? "${(band.frequency / 1000).toStringAsFixed(band.frequency >= 10000 ? 0 : 1)}k Hz"
        : "${band.frequency.round()} Hz";
    final gain =
        "${band.gainDb >= 0 ? '+' : ''}${band.gainDb.toStringAsFixed(1)} dB";
    return Row(
      children: <Widget>[
        SizedBox(
          width: 54,
          child: Text(
            label,
            style: const TextStyle(fontSize: 11, color: SonoraColors.text2),
          ),
        ),
        Expanded(
          child: Slider(
            value: band.gainDb,
            min: -eqMaxDb,
            max: eqMaxDb,
            divisions: 48,
            label: gain,
            onChanged: (value) {
              setState(
                () => _settings.eqBands[i] = band.copyWith(gainDb: value),
              );
              _audio?.configureEq(bands: _settings.eqBands);
            },
            onChangeEnd: (_) => unawaited(_saveSettings()),
          ),
        ),
        SizedBox(
          width: 48,
          child: Text(
            gain,
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 11, color: SonoraColors.text2),
          ),
        ),
      ],
    );
  }
}
