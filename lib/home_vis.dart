part of "main.dart";

/// LMS visualization lifecycle and settings widget.
///
/// Kept in its own part so main.dart stays below the split threshold. The
/// reader is pure observation: changing this switch only adds/removes
/// squeezelite's `-v` flag and never touches bit-perfect output parameters.
extension _SonoraHomeVisMethods on _SonoraHomeState {
  void _startLmsVis(String mac) {
    final shmName = CoreRunner.visShmName(mac);
    // Idempotent: switching libraries may re-enter here while the reader is
    // already attached. Restarting it would blank the bars for a beat.
    if (_lmsVis != null && _lmsVis!.shmName == shmName) return;
    _lmsVis?.stop();
    _lmsVis = null;
    if (!_coreParams.visualization) {
      _spectrumBars.value = const <double>[];
      return;
    }
    _lmsVis = LmsVisReader(
      shmName: shmName,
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
      row(tr("输出模式"), lmsOutputModeLabel(_coreParams)),
      row(tr("音质"), audio == null ? "-" : audio.summary),
      row(tr("无损"), audio == null ? "-" : (audio.lossless ? tr("是") : tr("否 / 未知"))),
      row(tr("输出"), device.isEmpty ? "-" : device),
      row(tr("频谱"), _coreParams.visualization ? tr("旁路实时可视化") : tr("关闭")),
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
      title: Text(tr("LMS 实时频谱")),
      subtitle: Text(
        tr("核心加 -v 旁路导出；在「音质」页或播放器实时频谱入口查看。"),
      ),
      value: _coreParams.visualization,
      onChanged: (value) async {
        _applySetting(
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
