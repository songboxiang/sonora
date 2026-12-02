import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:sonora/pro/contracts.dart";

class _StubLicense implements LicenseProvider {
  const _StubLicense({this.active = false, this.allowed = const <ProFeature>{}});

  final bool active;
  final Set<ProFeature> allowed;

  @override
  LicenseStatus status() => LicenseStatus(
        active: active,
        plan: active ? "pro" : "community",
      );

  @override
  bool allows(ProFeature feature) => active && allowed.contains(feature);
}

class _StubDsp implements DspProcessor {
  const _StubDsp();

  @override
  String get name => "stub";

  @override
  List<double> process(List<double> samples, int sampleRate) => samples;
}

void main() {
  setUp(() => ProRegistry.resetForTest());
  tearDown(() => ProRegistry.resetForTest());

  test("community build has no active Pro features", () {
    expect(ProRegistry.licenseStatus.active, isFalse);
    for (final f in ProFeature.values) {
      expect(ProRegistry.isAvailable(f), isFalse);
    }
    expect(ProRegistry.dsp(ProFeature.advancedDsp), isNull);
  });

  test("features require both a license and a registered binding", () {
    ProRegistry.install(license: const _StubLicense(active: true));
    expect(ProRegistry.isAvailable(ProFeature.advancedDsp), isFalse);

    ProRegistry.install(
      license: const _StubLicense(
        active: true,
        allowed: <ProFeature>{ProFeature.advancedDsp},
      ),
      bindings: const <ProFeatureBinding>[
        ProFeatureBinding(
          feature: ProFeature.advancedDsp,
          dsp: _StubDsp(),
        ),
      ],
    );
    expect(ProRegistry.isAvailable(ProFeature.advancedDsp), isTrue);
    expect(ProRegistry.dsp(ProFeature.advancedDsp), isNotNull);

    ProRegistry.install(
      license: const _StubLicense(active: false),
      bindings: const <ProFeatureBinding>[
        ProFeatureBinding(
          feature: ProFeature.advancedDsp,
          dsp: _StubDsp(),
        ),
      ],
    );
    expect(ProRegistry.isAvailable(ProFeature.advancedDsp), isFalse);
  });

  test("core never imports private pro implementations", () {
    final files = Directory("lib")
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith(".dart"));
    for (final file in files) {
      if (file.path.replaceAll(r"\", "/").contains("/pro/impl/")) {
        fail("private implementation under lib: ${file.path}");
      }
      final text = file.readAsStringSync();
      expect(
        text.contains('import "pro/impl/'),
        isFalse,
        reason: "${file.path} imports a private Pro implementation",
      );
      expect(
        text.contains("package:sonora/pro/impl/"),
        isFalse,
        reason: "${file.path} imports a private Pro implementation",
      );
    }
  });
}
