/// Glucose unit helpers for Home (mg/dL ↔ mmol/L).
class GlucoseUnitConverter {
  GlucoseUnitConverter._();

  static const mgPerMmol = 18.0182;

  static bool prefersMmol(String preferredUnit) =>
      preferredUnit.toLowerCase().contains('mmol');

  /// Normalize a raw sample value to mg/dL.
  /// Values ≤ 30 are treated as mmol/L.
  static double? toMgDl(double? raw) {
    if (raw == null) return null;
    return raw > 30 ? raw : raw * mgPerMmol;
  }

  static int? toMgDlRounded(double? raw) {
    final mg = toMgDl(raw);
    return mg?.round();
  }

  static double toMmol(double mgDl) => mgDl / mgPerMmol;
}
