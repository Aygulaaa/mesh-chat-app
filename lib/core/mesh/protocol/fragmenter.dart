import 'dart:typed_data';

import '../../constants/mesh_constants.dart';

/// Splits packets into frames that fit one BLE write/indication and puts them
/// back together on the other side.
///
/// BLE can only move `ATT_MTU - 3` bytes per operation (20 bytes by default,
/// up to ~509 after MTU negotiation), but an encrypted packet is usually
/// larger. Frame layout:
///
/// ```
/// fragmentGroupId(2) || index(1) || count(1) || chunk
/// ```
class Fragmenter {
  static const int frameHeaderLength = 4;
  static const int maxFragments = 255;

  int _nextGroupId = DateTime.now().microsecondsSinceEpoch & 0xFFFF;

  /// [maxFrameSize] is the largest frame the link can carry in one go.
  List<Uint8List> split(Uint8List packet, int maxFrameSize) {
    final chunkSize = maxFrameSize - frameHeaderLength;
    if (chunkSize <= 0) {
      throw ArgumentError.value(maxFrameSize, 'maxFrameSize', 'too small');
    }
    final count = (packet.length / chunkSize).ceil().clamp(1, 1 << 30);
    if (count > maxFragments) {
      throw ArgumentError(
        'Packet of ${packet.length} bytes needs $count '
        'fragments (max $maxFragments)',
      );
    }
    final groupId = _nextGroupId;
    _nextGroupId = (_nextGroupId + 1) & 0xFFFF;

    final frames = <Uint8List>[];
    for (var i = 0; i < count; i++) {
      final start = i * chunkSize;
      final end = (start + chunkSize).clamp(0, packet.length);
      final frame = Uint8List(frameHeaderLength + (end - start));
      frame[0] = (groupId >> 8) & 0xFF;
      frame[1] = groupId & 0xFF;
      frame[2] = i;
      frame[3] = count;
      frame.setRange(frameHeaderLength, frame.length, packet, start);
      frames.add(frame);
    }
    return frames;
  }
}

class _PartialPacket {
  _PartialPacket(this.count) : chunks = List<Uint8List?>.filled(count, null);

  final int count;
  final List<Uint8List?> chunks;
  int received = 0;
  int bytes = 0;
  DateTime lastUpdate = DateTime.now();
}

/// Reassembles frames per link. Lost frames simply cause the partial packet
/// to expire; end-to-end retries at the chat layer recover from it.
class Reassembler {
  Reassembler({DateTime Function()? clock}) : _now = clock ?? DateTime.now;

  final DateTime Function() _now;
  final Map<String, _PartialPacket> _partials = {};

  /// Returns the full packet once its last frame arrives, otherwise `null`.
  Uint8List? addFrame(String linkId, Uint8List frame) {
    if (frame.length < Fragmenter.frameHeaderLength) return null;
    final groupId = (frame[0] << 8) | frame[1];
    final index = frame[2];
    final count = frame[3];
    if (count == 0 || index >= count) return null;

    final chunk = Uint8List.sublistView(frame, Fragmenter.frameHeaderLength);

    // Fast path: unfragmented packet.
    if (count == 1) return Uint8List.fromList(chunk);

    _evictStale();
    final key = '$linkId:$groupId';
    var partial = _partials[key];
    if (partial == null || partial.count != count) {
      partial = _PartialPacket(count);
      _partials[key] = partial;
    }
    if (partial.chunks[index] == null) {
      partial.chunks[index] = Uint8List.fromList(chunk);
      partial.received++;
      partial.bytes += chunk.length;
    }
    partial.lastUpdate = _now();

    if (partial.bytes > MeshConstants.maxPacketBytes) {
      _partials.remove(key);
      return null;
    }
    if (partial.received < partial.count) return null;

    _partials.remove(key);
    final out = BytesBuilder(copy: false);
    for (final c in partial.chunks) {
      out.add(c!);
    }
    return out.toBytes();
  }

  /// Drop everything buffered for a link that went away.
  void clearLink(String linkId) => _partials.removeWhere((k, _) => k.startsWith('$linkId:'));

  void _evictStale() {
    final limit = _now().subtract(MeshConstants.reassemblyTimeout);
    _partials.removeWhere((_, p) => p.lastUpdate.isBefore(limit));
  }
}
