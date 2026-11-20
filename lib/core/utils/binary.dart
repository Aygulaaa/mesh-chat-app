import 'dart:convert';
import 'dart:typed_data';

/// Minimal big-endian binary writer used by the wire protocol.
/// Binary (not JSON) because every byte costs airtime over BLE.
class ByteWriter {
  final BytesBuilder _b = BytesBuilder(copy: false);

  void u8(int v) => _b.addByte(v & 0xFF);

  void u16(int v) => _b.add([(v >> 8) & 0xFF, v & 0xFF]);

  void u32(int v) =>
      _b.add([(v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF]);

  void raw(List<int> bytes) => _b.add(bytes);

  /// Length-prefixed (u8) string, truncated to 255 bytes.
  void str8(String s) {
    var bytes = utf8.encode(s);
    if (bytes.length > 255) bytes = bytes.sublist(0, 255);
    u8(bytes.length);
    raw(bytes);
  }

  /// Length-prefixed (u16) string.
  void str16(String s) {
    var bytes = utf8.encode(s);
    if (bytes.length > 0xFFFF) bytes = bytes.sublist(0, 0xFFFF);
    u16(bytes.length);
    raw(bytes);
  }

  /// Length-prefixed (u16) byte blob.
  void bytes16(List<int> bytes) {
    u16(bytes.length);
    raw(bytes);
  }

  Uint8List toBytes() => _b.toBytes();
}

/// Reader counterpart. Throws [FormatException] on truncated input; callers
/// decoding network data must catch it.
class ByteReader {
  ByteReader(this._data);

  final Uint8List _data;
  int _pos = 0;

  int get remaining => _data.length - _pos;

  void _need(int n) {
    if (_pos + n > _data.length) {
      throw const FormatException('Unexpected end of data');
    }
  }

  int u8() {
    _need(1);
    return _data[_pos++];
  }

  int u16() {
    _need(2);
    final v = (_data[_pos] << 8) | _data[_pos + 1];
    _pos += 2;
    return v;
  }

  int u32() {
    _need(4);
    final v = (_data[_pos] << 24) |
        (_data[_pos + 1] << 16) |
        (_data[_pos + 2] << 8) |
        _data[_pos + 3];
    _pos += 4;
    return v;
  }

  Uint8List raw(int n) {
    _need(n);
    final out = Uint8List.fromList(_data.sublist(_pos, _pos + n));
    _pos += n;
    return out;
  }

  Uint8List rest() => raw(remaining);

  String str8() => utf8.decode(raw(u8()), allowMalformed: true);

  String str16() => utf8.decode(raw(u16()), allowMalformed: true);

  Uint8List bytes16() => raw(u16());
}
