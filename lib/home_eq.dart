part of "main.dart";

// Parametric EQ entry points plus the dedicated tuning page. The settings tab
// only keeps a switch and a link: fine fader work needs a full route.
extension _SonoraHomeEqMethods on _SonoraHomeState {
  String _eqStatusText() {
    if (!_settings.eqEnabled) return tr("未启用");
    final name = tr(presetLabelFor(_settings.eqBands));
    return _settings.eqBypass ? "$name · ${tr('旁通')}" : "$name · ${tr('已启用')}";
  }

  List<Widget> _eqSummaryWidgets() {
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
      Padding(
        padding: const EdgeInsets.only(left: 16, bottom: 6),
        child: Text(
          "当前：${_eqStatusText()}",
          style: const TextStyle(fontSize: 11, color: SonoraColors.text3),
        ),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: _openEqScreen,
          icon: const Icon(Icons.tune, size: 15),
          label: Text(tr("打开 EQ 调音台")),
        ),
      ),
      const Text(
        "LMS 模式由 squeezelite 在服务器端解码，无法使用本机 PEQ；频谱可由 -v 旁路读取。",
        style: TextStyle(fontSize: 11, color: SonoraColors.text3),
      ),
    ];
  }

  void _openEqScreen() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _EqStudioPage(
          bands: List<EqBand>.from(_settings.eqBands),
          enabled: _settings.eqEnabled,
          bypass: _settings.eqBypass,
          onBandsChanged: (bands) {
            _applySetting(() => _settings.eqBands = bands);
            _audio?.configureEq(bands: bands);
          },
          onCommit: () => unawaited(_saveSettings()),
          onEnabledChanged: (value) async {
            _applySetting(() => _settings.eqEnabled = value);
            _audio?.configureEq(enabled: value);
            await _saveSettings();
          },
          onBypassChanged: (value) async {
            _applySetting(() => _settings.eqBypass = value);
            _audio?.configureEq(bypass: value);
            await _saveSettings();
          },
        ),
      ),
    );
  }
}

const double _eqFaderHeight = 320;
const double _eqFaderPad = 14;
const double _eqBandWidth = 76;
const double _eqRulerWidth = 44;
const double _eqBoardGap = 8;
const double _eqHeaderHeight = 44;
const double _eqFooterHeight = 40;
const List<double> _eqTicks = <double>[12, 9, 6, 3, 0, -3, -6, -9, -12];

String _eqFrequencyLabel(double hz) => hz >= 1000
    ? "${(hz / 1000).toStringAsFixed(hz >= 10000 ? 0 : 1)}k"
    : "${hz.round()}";

/// A full-page graphic EQ: long travel, 0.25 dB steps, a dB ruler and a
/// per-band numeric readout. All changes go straight to the audio engine and
/// are persisted when a drag ends or a preset is chosen.
class _EqStudioPage extends StatefulWidget {
  const _EqStudioPage({
    required this.bands,
    required this.enabled,
    required this.bypass,
    required this.onBandsChanged,
    required this.onEnabledChanged,
    required this.onBypassChanged,
    required this.onCommit,
  });

  final List<EqBand> bands;
  final bool enabled;
  final bool bypass;
  final ValueChanged<List<EqBand>> onBandsChanged;
  final ValueChanged<bool> onEnabledChanged;
  final ValueChanged<bool> onBypassChanged;
  final VoidCallback onCommit;

  @override
  State<_EqStudioPage> createState() => _EqStudioPageState();
}

class _EqStudioPageState extends State<_EqStudioPage> {
  late List<EqBand> _bands = List<EqBand>.from(widget.bands);
  late bool _enabled = widget.enabled;
  late bool _bypass = widget.bypass;

  double get _boardLeft => _eqRulerWidth + _eqBoardGap;
  double get _faderAreaWidth => _bands.length * _eqBandWidth;

  double _yForDb(double db) =>
      _eqFaderPad +
      (eqMaxDb - db) / (2 * eqMaxDb) * (_eqFaderHeight - 2 * _eqFaderPad);

  double _dbForY(double dy) {
    final t =
        ((_eqFaderHeight - _eqFaderPad - dy) /
                (_eqFaderHeight - 2 * _eqFaderPad))
            .clamp(0.0, 1.0)
            .toDouble();
    final raw = -eqMaxDb + t * 2 * eqMaxDb;
    return ((raw * 4).round() / 4).clamp(-eqMaxDb, eqMaxDb).toDouble();
  }

  void _setGain(int index, double db) {
    final next = List<EqBand>.from(_bands);
    next[index] = next[index].copyWith(gainDb: db);
    setState(() => _bands = next);
    widget.onBandsChanged(next);
  }

  void _applyPreset(String name) {
    final preset = findEqPreset(name);
    if (preset == null) return;
    final next = preset.bands();
    setState(() => _bands = next);
    widget.onBandsChanged(next);
    widget.onCommit();
  }

  String get _statusText {
    final name = tr(presetLabelFor(_bands));
    if (!_enabled) return "$name · ${tr('未启用')}";
    return _bypass ? "$name · ${tr('旁通')}" : "$name · ${tr('已启用')}";
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: sonoraBackLeading(),
        title: Text(tr("均衡器调音台"), style: SonoraType.displayOf(17)),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(tr("10 段图形均衡器"), style: SonoraType.displayOf(17)),
                const SizedBox(height: 6),
                const Text(
                  "上下拖动推子微调，每格 0.25 dB；左侧刻度与推子上的数值显示实际增益。",
                  style: TextStyle(fontSize: 12, color: SonoraColors.text3),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr("参数均衡器")),
                  subtitle: const Text("仅作用于 Navidrome 播放链路。"),
                  value: _enabled,
                  onChanged: (value) {
                    setState(() => _enabled = value);
                    widget.onEnabledChanged(value);
                  },
                ),
                Row(
                  children: <Widget>[
                    const SizedBox(width: 64, child: Text("预设")),
                    Expanded(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        value: presetLabelFor(_bands),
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
                        onChanged: (value) {
                          if (value != null) _applyPreset(value);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: () {
                        setState(() => _bypass = !_bypass);
                        widget.onBypassChanged(_bypass);
                      },
                      child: Text(_bypass ? tr("恢复 EQ") : tr("A/B 旁通")),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: () => _applyPreset("平直"),
                      child: const Text("重置"),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  "当前：$_statusText",
                  style: const TextStyle(
                    fontSize: 11,
                    color: SonoraColors.text2,
                  ),
                ),
                const SizedBox(height: 10),
                _bandBoard(),
                const SizedBox(height: 10),
                const Text(
                  "量程 ±12 dB，0 dB 为平直；A/B 旁通可立即对比原始声音。LMS 由服务器端解码，EQ 对其无效。",
                  style: TextStyle(fontSize: 11, color: SonoraColors.text3),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _bandBoard() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: SonoraColors.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: _boardLeft + _faderAreaWidth,
          height: _eqHeaderHeight + _eqFaderHeight + _eqFooterHeight,
          child: Stack(
            children: <Widget>[
              Positioned(
                left: 0,
                top: _eqHeaderHeight,
                width: _eqRulerWidth,
                height: _eqFaderHeight,
                child: Stack(
                  children: <Widget>[
                    for (final db in _eqTicks) ...<Widget>[
                      Positioned(
                        top: _yForDb(db) - 6,
                        left: 0,
                        width: _eqRulerWidth - 12,
                        height: 12,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            db > 0 ? "+${db.round()}" : "${db.round()}",
                            style: const TextStyle(
                              fontSize: 9,
                              color: SonoraColors.text3,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: _yForDb(db),
                        left: _eqRulerWidth - 10,
                        width: db == 0 ? 10 : 6,
                        height: 1,
                        child: Container(
                          color: db == 0
                              ? SonoraColors.gold.withValues(alpha: 0.6)
                              : SonoraColors.text3,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Positioned(
                left: _boardLeft,
                top: _eqHeaderHeight,
                width: _faderAreaWidth,
                height: _eqFaderHeight,
                child: CustomPaint(painter: _EqGridPainter(yForDb: _yForDb)),
              ),
              Positioned(
                left: _boardLeft,
                top: 0,
                width: _faderAreaWidth,
                height: _eqHeaderHeight,
                child: Row(
                  children: <Widget>[
                    for (var i = 0; i < _bands.length; i++)
                      SizedBox(
                        width: _eqBandWidth,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: <Widget>[
                            Text(
                              "${_bands[i].gainDb >= 0 ? '+' : ''}${_bands[i].gainDb.toStringAsFixed(2)}",
                              style: const TextStyle(
                                fontSize: 13,
                                color: SonoraColors.gold,
                              ),
                            ),
                            const Text(
                              "dB",
                              style: TextStyle(
                                fontSize: 9,
                                color: SonoraColors.text3,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              Positioned(
                left: _boardLeft,
                top: _eqHeaderHeight,
                width: _faderAreaWidth,
                height: _eqFaderHeight,
                child: Row(
                  children: <Widget>[
                    for (var i = 0; i < _bands.length; i++)
                      _EqFader(
                        key: ValueKey<int>(i),
                        gainDb: _bands[i].gainDb,
                        onDy: (dy) => _setGain(i, _dbForY(dy)),
                        onCommit: widget.onCommit,
                      ),
                  ],
                ),
              ),
              Positioned(
                left: _boardLeft,
                top: _eqHeaderHeight + _eqFaderHeight,
                width: _faderAreaWidth,
                height: _eqFooterHeight,
                child: Row(
                  children: <Widget>[
                    for (var i = 0; i < _bands.length; i++)
                      SizedBox(
                        width: _eqBandWidth,
                        child: Column(
                          children: <Widget>[
                            Text(
                              _eqFrequencyLabel(_bands[i].frequency),
                              style: const TextStyle(
                                fontSize: 11,
                                color: SonoraColors.text2,
                              ),
                            ),
                            const Text(
                              "Hz",
                              style: TextStyle(
                                fontSize: 9,
                                color: SonoraColors.text3,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EqGridPainter extends CustomPainter {
  const _EqGridPainter({required this.yForDb});

  final double Function(double) yForDb;

  @override
  void paint(Canvas canvas, Size size) {
    for (final db in _eqTicks) {
      final paint = Paint()
        ..color = db == 0
            ? SonoraColors.gold.withValues(alpha: 0.24)
            : SonoraColors.line.withValues(alpha: 0.75)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1;
      final y = yForDb(db);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _EqGridPainter oldDelegate) => false;
}

class _EqFader extends StatelessWidget {
  const _EqFader({
    super.key,
    required this.gainDb,
    required this.onDy,
    required this.onCommit,
  });

  final double gainDb;
  final ValueChanged<double> onDy;
  final VoidCallback onCommit;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (details) => onDy(details.localPosition.dy),
      onVerticalDragUpdate: (details) => onDy(details.localPosition.dy),
      onVerticalDragEnd: (_) => onCommit(),
      onTapDown: (details) => onDy(details.localPosition.dy),
      onTapUp: (_) => onCommit(),
      // CustomPaint has no child, so it needs explicit tight constraints from
      // the Row; otherwise it collapses to zero width and nothing is drawn.
      child: SizedBox(
        width: _eqBandWidth,
        height: _eqFaderHeight,
        child: CustomPaint(painter: _EqFaderPainter(gainDb: gainDb)),
      ),
    );
  }
}

class _EqFaderPainter extends CustomPainter {
  const _EqFaderPainter({required this.gainDb});

  final double gainDb;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final cx = size.width / 2;
    final top = _eqFaderPad;
    final bottom = size.height - _eqFaderPad;
    final travel = size.height - 2 * _eqFaderPad;

    canvas.drawLine(
      Offset(cx, top),
      Offset(cx, bottom),
      Paint()
        ..color = SonoraColors.surface2
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..strokeCap = StrokeCap.round,
    );

    final zeroY = _eqFaderPad + travel / 2;
    final thumbY = _eqFaderPad + (eqMaxDb - gainDb) / (2 * eqMaxDb) * travel;
    final low = thumbY < zeroY ? thumbY : zeroY;
    final high = thumbY < zeroY ? zeroY : thumbY;
    canvas.drawLine(
      Offset(cx, zeroY),
      Offset(cx, thumbY),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[SonoraColors.primary, SonoraColors.primaryDark],
        ).createShader(Rect.fromLTWH(cx - 3, low, 6, high - low))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round,
    );

    final thumb = RRect.fromRectAndRadius(
      Rect.fromLTWH(cx - 26, thumbY - 11, 52, 22),
      const Radius.circular(6),
    );
    canvas.drawRRect(
      thumb.shift(const Offset(0, 1)),
      Paint()..color = Colors.black.withValues(alpha: 0.35),
    );
    canvas.drawRRect(thumb, Paint()..color = SonoraColors.surface2);
    canvas.drawRRect(
      thumb,
      Paint()
        ..color = SonoraColors.gold.withValues(alpha: 0.9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    canvas.drawLine(
      Offset(cx - 12, thumbY),
      Offset(cx + 12, thumbY),
      Paint()
        ..color = SonoraColors.gold.withValues(alpha: 0.9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(covariant _EqFaderPainter oldDelegate) =>
      oldDelegate.gainDb != gainDb;
}
