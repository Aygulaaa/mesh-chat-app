import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_chat_app/core/mesh/protocol/message_content.dart';
import 'package:mesh_chat_app/core/storage/media_store.dart';
import 'package:mesh_chat_app/core/utils/bytes.dart';
import 'package:mesh_chat_app/features/chat/data/models/attachment_record.dart';
import 'package:mesh_chat_app/features/chat/domain/entities/chat_message.dart';

void main() {
  group('MessageContent codec', () {
    test('text round trip (with emoji)', () {
      final c = MessageContent.decode(const TextContent('hi 👋 ünïcode').encode());
      expect((c! as TextContent).text, 'hi 👋 ünïcode');
    });

    test('sticker round trip', () {
      final c = MessageContent.decode(const StickerContent(
        packId: 'blobs',
        stickerId: '1f970',
        emoji: '🥰',
      ).encode()) as StickerContent;
      expect((c.packId, c.stickerId, c.emoji), ('blobs', '1f970', '🥰'));
    });

    test('attachment manifest round trip', () {
      final m = AttachmentManifest(
        kind: AttachmentWireKind.audio,
        transferId: randomBytes(16),
        sizeBytes: 90123,
        chunkSize: 2048,
        chunkCount: 45,
        sha256: randomBytes(32),
        mime: 'audio/mp4',
        fileName: 'voice.m4a',
        durationMs: 30500,
        waveform: Uint8List.fromList(List.generate(48, (i) => i * 5)),
        thumbnail: randomBytes(1500),
        caption: 'listen 🎧',
      );
      final d = MessageContent.decode(m.encode())! as AttachmentManifest;
      expect(d.kind, AttachmentWireKind.audio);
      expect(bytesToHex(d.transferId), bytesToHex(m.transferId));
      expect(d.sizeBytes, 90123);
      expect(d.chunkCount, 45);
      expect(d.durationMs, 30500);
      expect(d.waveform, m.waveform);
      expect(d.thumbnail, m.thumbnail);
      expect(d.caption, 'listen 🎧');
      // Must fit in one mesh packet even with a max-size thumbnail.
      expect(m.encode().length, lessThan(3000));
    });

    test('garbage decodes to null instead of throwing', () {
      expect(MessageContent.decode(Uint8List.fromList([3, 1, 2])), isNull);
      expect(MessageContent.decode(Uint8List.fromList([99])), isNull);
    });
  });

  group('AttachmentRecord', () {
    AttachmentRecord rec(int chunks) => AttachmentRecord(
          transferId: 't',
          messageId: 'm',
          contactId: 'c',
          outgoing: false,
          kind: AttachmentKind.file,
          mime: 'x',
          fileName: 'f',
          size: chunks * 10,
          chunkSize: 10,
          chunkCount: chunks,
          sha256: Uint8List(32),
          localPath: '/tmp/x',
          status: AttachmentStatus.receiving,
          createdAt: DateTime.now(),
        );

    test('missingRanges compresses gaps into (start, count)', () {
      final r = rec(10);
      for (final i in [0, 1, 4, 5, 9]) {
        r.setChunk(i);
      }
      expect(r.missingRanges(maxChunks: 100), [(2, 2), (6, 3)]);
      expect(r.missingRanges(maxChunks: 3), [(2, 2), (6, 1)]);
    });
  });

  test('MediaStore writes chunks at random offsets', () async {
    final dir = await Directory.systemTemp.createTemp('media_store_test');
    final store = MediaStore(dir);
    final path = '${dir.path}/f.bin';
    await store.allocate(path);
    await store.writeChunk(path, 2, 4, Uint8List.fromList([9, 9, 9, 9]));
    await store.writeChunk(path, 0, 4, Uint8List.fromList([1, 1, 1, 1]));
    await store.writeChunk(path, 1, 4, Uint8List.fromList([5, 5, 5, 5]));
    expect(await File(path).readAsBytes(), [1, 1, 1, 1, 5, 5, 5, 5, 9, 9, 9, 9]);
    expect(await store.readChunk(path, 1, 4), [5, 5, 5, 5]);
    await dir.delete(recursive: true);
  });

  test('every bundled Blobmoji SVG parses', () async {
    final files = Directory('assets/stickers/blobs')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.svg'));
    expect(files, isNotEmpty);
    for (final f in files) {
      // flutter_svg ignores CSS: styled shapes would render black.
      final text = f.readAsStringSync();
      expect(text.contains('<style') || text.contains('class='), isFalse,
          reason: '${f.path} uses CSS; run tool/fetch_assets.py');
      final loader = SvgStringLoader(f.readAsStringSync());
      await expectLater(
        vg.loadPicture(loader, null),
        completes,
        reason: f.path,
      );
    }
  });
}
