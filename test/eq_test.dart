import "package:flutter_test/flutter_test.dart";
import "package:sonora/audio/eq.dart";

void main() {
  group("参数均衡器数值换算", () {
    test("0 dB 等于线性增益 1，正负 dB 对称", () {
      expect(dbToLinearGain(0), closeTo(1.0, 1e-9));
      expect(dbToLinearGain(6), closeTo(2, 0.01));
      expect(linearGainToDb(2), closeTo(6, 0.05));
      expect(dbToLinearGain(-6), closeTo(0.5, 0.01));
      expect(linearGainToDb(dbToLinearGain(4.5)), closeTo(4.5, 1e-9));
    });

    test("增益限制在 SoLoud 0..4 范围内", () {
      expect(dbToLinearGain(100), lessThanOrEqualTo(4.0));
      expect(dbToLinearGain(-100), greaterThanOrEqualTo(0.0));
      expect(dbToLinearGain(eqMaxDb), lessThan(4.0));
      expect(dbToLinearGain(-eqMaxDb), greaterThan(0.0));
    });
  });

  group("预设与持久化", () {
    test("内置预设都是十段且可还原为频带", () {
      expect(builtinEqPresets.length, greaterThan(3));
      for (final preset in builtinEqPresets) {
        expect(preset.gains.length, eqBandCount);
        final bands = preset.bands();
        expect(bands.length, eqBandCount);
        expect(presetLabelFor(bands), preset.name);
      }
    });

    test("手调曲线显示为自定义", () {
      final bands = flatEqBands();
      bands[3] = bands[3].copyWith(gainDb: 2.5);
      expect(presetLabelFor(bands), "自定义");
    });

    test("JSON 往返保留增益，坏数据回退到安全默认", () {
      final bands = findEqPreset("人声")!.bands();
      final restored = eqBandsFromJson(eqBandsToJson(bands));
      expect(restored.length, eqBandCount);
      for (var i = 0; i < eqBandCount; i++) {
        expect(restored[i].gainDb, closeTo(bands[i].gainDb, 1e-9));
        expect(restored[i].frequency, closeTo(bands[i].frequency, 1e-9));
      }
      final broken = eqBandsFromJson(<dynamic>[
        <String, dynamic>{"gainDb": 99, "frequency": -1, "q": 0},
      ]);
      expect(broken.length, eqBandCount);
      expect(broken.first.gainDb, eqMaxDb);
      expect(broken.first.frequency, 10);
      expect(broken.first.q, 0.1);
      expect(eqBandsFromJson(null).every((b) => b.gainDb == 0), isTrue);
    });

    test("线性增益列表顺序与频带顺序一致", () {
      final bands = findEqPreset("低音增强")!.bands();
      final gains = eqLinearGains(bands);
      expect(gains.length, eqBandCount);
      expect(gains.first, greaterThan(gains.last));
    });
  });
}
