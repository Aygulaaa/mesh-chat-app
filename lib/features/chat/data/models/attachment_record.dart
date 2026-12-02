import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../../../core/storage/media_store.dart';
import '../../domain/entities/chat_message.dart';

/// Data-layer view of a transfer: everything the domain [Attachment] has,
/// plus the bookkeeping needed to resume it (hash, chunk bitmap).
class AttachmentRecord {
  AttachmentRecord({
    required this.transferId,
    required this.messageId,
    required this.contactId,
    required this.outgoing,
    required this.kind,
    required this.mime,
    required this.fileName,
    required this.size,
    required this.chunkSize,
    required this.chunkCount,
    required this.sha256,
    required this.localPath,
    required this.status,
    required this.createdAt,
    this.doneCount = 0,
    Uint8List? bitmap,
    this.durationMs = 0,
    this.width = 0,
    this.height = 0,
    this.thumbnail,
    this.waveform,
  }) : bitmap = bitmap ?? Uint8List((chunkCount + 7) ~/ 8);

  final String transferId;
  final String messageId;
  final String contactId;
  final bool outgoing;
  final AttachmentKind kind;
  final String mime;
  final String fileName;
  final int size;
  final int chunkSize;
  final int chunkCount;
  final Uint8List sha256;
  final String localPath;
  AttachmentStatus status;
  final DateTime createdAt;

  /// Outgoing: chunks pushed in the first pass. Incoming: chunks received.
  int doneCount;

  /// Incoming: one bit per chunk received.
  final Uint8List bitmap;
  final int durationMs;
  final int width;
  final int height;
  final Uint8List? thumbnail;
  final Uint8List? waveform;

  bool hasChunk(int i) => (bitmap[i >> 3] & (1 << (i & 7))) != 0;

  void setChunk(int i) => bitmap[i >> 3] |= 1 << (i & 7);

  void clearBitmap() {
    bitmap.fillRange(0, bitmap.length, 0);
    doneCount = 0;
  }

  double get progress => chunkCount == 0 ? 1 : doneCount / chunkCount;

  /// Missing chunk ranges, as `(start, count)`, up to [maxChunks] chunks.
  List<(int, int)> missingRanges({required int maxChunks}) {
    final out = <(int, int)>[];
    var budget = maxChunks;
    var i = 0;
    while (i < chunkCount && budget > 0) {
      if (hasChunk(i)) {
        i++;
        continue;
      }
      final start = i;
      while (i < chunkCount && !hasChunk(i) && i - start < budget) {
        i++;
      }
      out.add((start, i - start));
      budget -= i - start;
    }
    return out;
  }

  Attachment toEntity() => Attachment(
        transferId: transferId,
        kind: kind,
        mime: mime,
        fileName: fileName,
        sizeBytes: size,
        status: status,
        progress: status == AttachmentStatus.complete ? 1 : progress,
        localPath: localPath,
        durationMs: durationMs,
        width: width,
        height: height,
        thumbnail: thumbnail,
        waveform: waveform,
      );

  Map<String, Object?> toRow() => {
        'transfer_id': transferId,
        'message_id': messageId,
        'contact_id': contactId,
        'outgoing': outgoing ? 1 : 0,
        'kind': kind.index,
        'mime': mime,
        'file_name': fileName,
        'size': size,
        'chunk_size': chunkSize,
        'chunk_count': chunkCount,
        'sha256': sha256,
        // Only the name: see [MediaStore.resolveIn].
        'local_path': p.basename(localPath),
        'status': status.index,
        'done_count': doneCount,
        'bitmap': bitmap,
        'duration_ms': durationMs,
        'width': width,
        'height': height,
        'thumbnail': thumbnail,
        'waveform': waveform,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static Uint8List? _blob(Object? v) =>
      v == null ? null : Uint8List.fromList(v as List<int>);

  /// [mediaDir] is the current media folder; the stored path is re-rooted
  /// into it (see [MediaStore.resolveIn]).
  static AttachmentRecord fromRow(
    Map<String, Object?> r, {
    required String mediaDir,
    String prefix = '',
  }) =>
      AttachmentRecord(
        transferId: r['${prefix}transfer_id']! as String,
        messageId: r['${prefix}message_id']! as String,
        contactId: r['${prefix}contact_id']! as String,
        outgoing: (r['${prefix}outgoing']! as int) == 1,
        kind: AttachmentKind.values[r['${prefix}kind']! as int],
        mime: r['${prefix}mime']! as String,
        fileName: r['${prefix}file_name']! as String,
        size: r['${prefix}size']! as int,
        chunkSize: r['${prefix}chunk_size']! as int,
        chunkCount: r['${prefix}chunk_count']! as int,
        sha256: _blob(r['${prefix}sha256'])!,
        localPath: MediaStore.resolveIn(
          mediaDir,
          r['${prefix}local_path']! as String,
        ),
        status: AttachmentStatus.values[r['${prefix}status']! as int],
        doneCount: r['${prefix}done_count']! as int,
        bitmap: _blob(r['${prefix}bitmap']),
        durationMs: r['${prefix}duration_ms']! as int,
        width: r['${prefix}width']! as int,
        height: r['${prefix}height']! as int,
        thumbnail: _blob(r['${prefix}thumbnail']),
        waveform: _blob(r['${prefix}waveform']),
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          r['${prefix}created_at']! as int,
        ),
      );
}
