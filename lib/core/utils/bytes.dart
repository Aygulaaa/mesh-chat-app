import 'dart:math';
import 'dart:typed_data';

final Random _secureRandom = Random.secure();

/// Cryptographically secure random bytes.
Uint8List randomBytes(int length) {
  final out = Uint8List(length);
  for (var i = 0; i < length; i++) {
    out[i] = _secureRandom.nextInt(256);
  }
  return out;
}

String bytesToHex(List<int> bytes) {
  final sb = StringBuffer();
  for (final b in bytes) {
    sb.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

Uint8List hexToBytes(String hex) {
  if (hex.length.isOdd) {
    throw const FormatException('Hex string must have an even length');
  }
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

/// Constant-time comparison (avoids timing side channels for key checks).
bool bytesEqual(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

/// Lexicographic comparison, used for deterministic tie-breaking.
int compareBytes(List<int> a, List<int> b) {
  final n = min(a.length, b.length);
  for (var i = 0; i < n; i++) {
    if (a[i] != b[i]) return a[i] - b[i];
  }
  return a.length - b.length;
}

/// Groups node ids for display: `a1b2 c3d4 e5f6 0718`.
String formatFingerprint(String hex) {
  final parts = <String>[];
  for (var i = 0; i < hex.length; i += 4) {
    parts.add(hex.substring(i, min(i + 4, hex.length)));
  }
  return parts.join(' ').toUpperCase();
}
