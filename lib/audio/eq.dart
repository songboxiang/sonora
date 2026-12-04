import "dart:math" as math;

/// Ten-band parametric EQ model.
///
/// SoLoud's parametric EQ takes a *linear amplitude* gain in 0..4 where 1.0 is
/// 0 dB. The UI works in dB, so +/-12 dB is the usable slider range:
/// -12 dB -> 0.25 and +12 dB -> 3.98, both inside the native range.
const int eqBandCount = 10;

/// Geometric centre frequencies of the display bands (Hz).
const List<double> eqBandFrequencies = <double>[
  31.5,
  63,
  125,
  250,
  500,
  1000,
  2000,
  4000,
  8000,
  16000,
];

const double eqMaxDb = 12.0;

double dbToLinearGain(double db) =>
    math.pow(10.0, db.clamp(-eqMaxDb, eqMaxDb) / 20.0).toDouble();

double linearGainToDb(double gain) {
  final safe = gain.isFinite && gain > 0 ? gain : 1e-4;
  return 20.0 * math.log(safe) / math.ln10;
}

double _readDouble(dynamic value, double fallback) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? "") ?? fallback;
}

/// One user-editable EQ band. Frequency and Q are fixed in the UI but kept in
/// the model so presets and persisted settings stay self-describing.
class EqBand {
  const EqBand({
    required this.frequency,
    required this.q,
    required this.gainDb,
  });

  final double frequency;
  final double q;
  final double gainDb;

  EqBand copyWith({double? frequency, double? q, double? gainDb}) => EqBand(
        frequency: frequency ?? this.frequency,
        q: q ?? this.q,
        gainDb: gainDb ?? this.gainDb,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        "frequency": frequency,
        "q": q,
        "gainDb": gainDb,
      };

  static EqBand fromJson(Map<String, dynamic> m, int index) => EqBand(
        frequency: _readDouble(m["frequency"], eqBandFrequencies[index])
            .clamp(10, 24000)
            .toDouble(),
        q: _readDouble(m["q"], 1.0).clamp(0.1, 20).toDouble(),
        gainDb: _readDouble(m["gainDb"], 0)
            .clamp(-eqMaxDb, eqMaxDb)
            .toDouble(),
      );
}

List<EqBand> flatEqBands() => <EqBand>[
      for (var i = 0; i < eqBandCount; i++)
        EqBand(frequency: eqBandFrequencies[i], q: 1.0, gainDb: 0),
    ];

class EqPreset {
  const EqPreset({
    required this.name,
    required this.gains,
    this.builtin = false,
  });

  final String name;
  final List<double> gains;
  final bool builtin;

  List<EqBand> bands() => <EqBand>[
        for (var i = 0; i < eqBandCount; i++)
          EqBand(
            frequency: eqBandFrequencies[i],
            q: 1.0,
            gainDb: gains[i],
          ),
      ];
}

const List<EqPreset> builtinEqPresets = <EqPreset>[
  EqPreset(
    name: "平直",
    builtin: true,
    gains: <double>[0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  ),
  EqPreset(
    name: "流行",
    builtin: true,
    gains: <double>[3, 2, 0, -1, -1, 0, 1, 2, 3, 2],
  ),
  EqPreset(
    name: "摇滚",
    builtin: true,
    gains: <double>[4, 3, 1, -1, -2, 0, 2, 3, 3, 2],
  ),
  EqPreset(
    name: "爵士",
    builtin: true,
    gains: <double>[2, 1, 0, 1, 2, 2, 1, 1, 0, -1],
  ),
  EqPreset(
    name: "古典",
    builtin: true,
    gains: <double>[2, 1, 0, -1, -1, 0, 1, 2, 2, 1],
  ),
  EqPreset(
    name: "人声",
    builtin: true,
    gains: <double>[-2, -1, 0, 1, 3, 4, 3, 1, 0, -1],
  ),
  EqPreset(
    name: "低音增强",
    builtin: true,
    gains: <double>[5, 4, 2, 0, -1, -1, 0, 0, 0, 0],
  ),
  EqPreset(
    name: "电子",
    builtin: true,
    gains: <double>[4, 3, 1, -1, 0, 1, 1, 2, 3, 4],
  ),
];

EqPreset? findEqPreset(String name) {
  for (final preset in builtinEqPresets) {
    if (preset.name == name) return preset;
  }
  return null;
}

/// Name shown in the preset dropdown. A hand-tuned curve becomes "自定义"
/// so the dropdown value always matches one of its items.
String presetLabelFor(List<EqBand> bands) {
  for (final preset in builtinEqPresets) {
    if (bands.length != eqBandCount) continue;
    var same = true;
    for (var i = 0; i < eqBandCount; i++) {
      if ((bands[i].gainDb - preset.gains[i]).abs() > 0.01) {
        same = false;
        break;
      }
    }
    if (same) return preset.name;
  }
  return "自定义";
}

List<EqBand> eqBandsFromJson(dynamic raw) {
  if (raw is! List) return flatEqBands();
  return <EqBand>[
    for (var i = 0; i < eqBandCount; i++)
      i < raw.length && raw[i] is Map<String, dynamic>
          ? EqBand.fromJson(raw[i] as Map<String, dynamic>, i)
          : EqBand(frequency: eqBandFrequencies[i], q: 1.0, gainDb: 0),
  ];
}

List<Map<String, dynamic>> eqBandsToJson(List<EqBand> bands) =>
    <Map<String, dynamic>>[for (final band in bands) band.toJson()];

/// dB values converted to the linear amplitude gains SoLoud expects.
List<double> eqLinearGains(List<EqBand> bands) =>
    <double>[for (final band in bands) dbToLinearGain(band.gainDb)];
