// Open-source side of the Sonora core/pro isolation boundary.
//
// The core may depend ONLY on these abstract contracts and the tiny registry.
// Commercial implementations live in `pro/` (git-ignored) and are wired in at
// build time via `ProRegistry.install(...)`. No closed-source file is ever
// imported by a path under `lib/`, so the public repository stays clean.

/// Identity of an optional, commercially licensed capability.
enum ProFeature {
  advancedDsp,
  cloudSync,
  premiumTheme,
  remoteControl,
}

/// Result of a license check. Kept intentionally minimal so the core never
/// needs to know how a license is stored, signed or validated.
class LicenseStatus {
  const LicenseStatus({
    required this.active,
    this.plan = "",
    this.detail = "",
  });

  final bool active;
  final String plan;
  final String detail;
}

/// Contract implemented by the closed-source licensing module.
abstract class LicenseProvider {
  LicenseStatus status();
  bool allows(ProFeature feature);
}

/// Contract for an optional DSP implementation injected by a Pro package.
abstract class DspProcessor {
  String get name;

  /// Applies processing to interleaved stereo float samples.
  /// The core passes a copy; implementations must not retain the buffer.
  List<double> process(List<double> samples, int sampleRate);
}

/// A single registered Pro capability.
class ProFeatureBinding {
  const ProFeatureBinding({
    required this.feature,
    this.dsp,
  });

  final ProFeature feature;
  final DspProcessor? dsp;
}

/// Build-time injection point. Open-source builds simply never call install(),
/// in which case every Pro feature reports unavailable and the core behaves
/// exactly as before.
class ProRegistry {
  ProRegistry._();

  static LicenseProvider? _license;
  static final Map<ProFeature, ProFeatureBinding> _bindings =
      <ProFeature, ProFeatureBinding>{};

  static LicenseStatus get licenseStatus =>
      _license?.status() ??
      const LicenseStatus(active: false, plan: "community", detail: "未安装 Pro 模块");

  static bool isAvailable(ProFeature feature) {
    final license = _license;
    if (license == null || !license.allows(feature)) return false;
    return _bindings.containsKey(feature);
  }

  static DspProcessor? dsp(ProFeature feature) =>
      isAvailable(feature) ? _bindings[feature]?.dsp : null;

  /// Called by the Pro entrypoint during app startup. Core code never calls it.
  static void install({
    required LicenseProvider license,
    List<ProFeatureBinding> bindings = const <ProFeatureBinding>[],
  }) {
    _license = license;
    for (final binding in bindings) {
      _bindings[binding.feature] = binding;
    }
  }

  /// Test-only reset. Not used in production builds.
  static void resetForTest() {
    _license = null;
    _bindings.clear();
  }
}
