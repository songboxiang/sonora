part of "main.dart";

/// LMS visualization lifecycle and settings widget.
///
/// Kept in its own part so main.dart stays below the split threshold. The
/// reader is pure observation: changing this switch only adds/removes
/// squeezelite's `-v` flag and never touches bit-perfect output parameters.
extension _SonoraHomeVisMethods on _SonoraHomeState {
  void _startLmsVis(String mac) {
    _lmsVis?.stop();
    _lmsVis = null;
    if (!_coreParams.visualization) {
      _spectrumBars.value = const <double>[];
      return;
    }
    _lmsVis = LmsVisReader(
      shmName: CoreRunner.visShmName(mac),
      onBars: (bars) {
        if (!mounted) return;
        _spectrumBars.value = bars ?? const <double>[];
      },
    );
    _lmsVis!.start();
  }

  void _detachLmsVis() {
    _lmsVis?.stop();
    _lmsVis = null;
  }

  List<Widget> _lmsQualityWidgets(String device) {
    final audio = _audioInfo;
    Widget row(String label, String value) => Row(
          children: <Widget>[
            SizedBox(
              width: 54,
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
        );
    return <Widget>[
      row("输出模式", lmsOutputModeLabel(_coreParams)),
      row("音质", audio == null ? "-" : audio.summary),
      row("无损", audio == null ? "-" : (audio.lossless ? "是" : "否 / 未知")),
      row("输出", device.isEmpty ? "-" : device),
      row("频谱", _coreParams.visualization ? "旁路实时可视化" : "关闭"),
      if (_coreParams.visualization) ...<Widget>[
        const SizedBox(height: 4),
        SpectrumBars(bars: _spectrumBars, height: 36),
      ],
    ];
  }

  void _stopLmsVis() {
    _lmsVis?.stop();
    _lmsVis = null;
    if (mounted) _spectrumBars.value = const <double>[];
  }

  Widget _lmsVisSwitch() {
    return SwitchListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: const Text("LMS 实时频谱"),
      subtitle: const Text(
        "通过 squeezelite -v 旁路读取 PCM，仅用于可视化；改变后需重启核心。",
      ),
      value: _coreParams.visualization,
      onChanged: (value) async {
        setState(
          () => _coreParams = _coreParams.copyWith(visualization: value),
        );
        await _saveSettings();
        if (!value) _stopLmsVis();
        final target = _target;
        if (_runner != null && _activeLibrary == "lms" && target != null) {
          await _stopCore();
          await _startCore(target);
        }
      },
    );
  }
}
