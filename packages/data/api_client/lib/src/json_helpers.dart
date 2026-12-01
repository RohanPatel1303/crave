import 'package:core/core.dart';

// Shared by the API models. Not exported from the package.

/// Returns [code] if [Money] accepts it as a currency, so a malformed code
/// throws a FormatException like any other malformed field.
String checkCurrency(String code) {
  if (!Money.isValidCurrency(code)) {
    throw FormatException('Invalid currency code.', code);
  }
  return code;
}

/// Whether [a] and [b] hold equal elements in the same order.
bool listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
