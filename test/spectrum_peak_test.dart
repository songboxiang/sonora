import "package:flutter_test/flutter_test.dart";

import "package:sonora/ui/spectrum.dart";

void main() {
  test("gold peak tip rides the bar until the bar falls away", () {
    expect(peakRidesBar(0.42, 0.42), isTrue);
    expect(
      peakRidesBar(0.42, 0.4215),
      isTrue,
      reason: "frame-rate noise must not split the tip from its bar",
    );
    expect(peakRidesBar(0.42, 0.43), isFalse);
    expect(peakRidesBar(0.42, 0.05), isTrue);
  });
}
