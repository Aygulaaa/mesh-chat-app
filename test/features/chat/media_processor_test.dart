import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mesh_chat_app/core/storage/media_store.dart';
import 'package:mesh_chat_app/features/chat/data/media/media_processor.dart';
import 'package:mesh_chat_app/features/chat/domain/entities/chat_message.dart';

/// A JPEG with an EXIF block holding [orientation] and a GPS position.
Uint8List _jpeg(int w, int h, {int orientation = 1, int quality = 72}) {
  final image = img.Image(width: w, height: h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      image.setPixelRgb(x, y, x % 256, y % 256, 128);
    }
  }
  image.exif.imageIfd.orientation = orientation;
  image.exif.gpsIfd['GPSLatitude'] = img.IfdValueRational(52, 1);
  return img.encodeJpg(image, quality: quality);
}

/// True if the JPEG still has an APP1 (EXIF/XMP) segment.
bool _hasApp1(Uint8List b) {
  var i = 2;
  while (i + 4 <= b.length && b[i] == 0xFF) {
    final m = b[i + 1];
    if (m == 0xDA) return false;
    if (m == 0xE1) return true;
    i += 2 + ((b[i + 2] << 8) | b[i + 3]);
  }
  return false;
}

void main() {
  late Directory tmp;
  late MediaProcessor processor;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('media_test');
    final store = MediaStore(tmp);
    await store.ensureDirs();
    processor = MediaProcessor(store);
  });

  tearDown(() => tmp.delete(recursive: true));

  Future<PreparedMedia> prepare(Uint8List bytes, String id) async {
    final src = File('${tmp.path}/$id.jpg')..writeAsBytesSync(bytes);
    return processor.prepare(
      AttachmentDraft(path: src.path, kind: AttachmentKind.image),
      id,
    );
  }

  test('an upright, already small JPEG is sent as it is, minus metadata', () async {
    final source = _jpeg(1000, 750);
    expect(_hasApp1(source), isTrue);

    final out = await prepare(source, 'aa');
    final sent = File(out.path).readAsBytesSync();

    expect(_hasApp1(sent), isFalse);
    expect((out.width, out.height), (1000, 750));
    expect(out.thumbnail, isNotNull);
    // Not re-encoded: only the metadata segment is gone.
    expect(sent.length, lessThan(source.length));
    expect(sent.sublist(sent.length - 2000), source.sublist(source.length - 2000));
  });

  test('a large photo is shrunk to the mesh size and loses its metadata', () async {
    final out = await prepare(_jpeg(2000, 1000), 'bb');
    expect((out.width, out.height), (MediaProcessor.imageMaxSide, 640));
    expect(_hasApp1(File(out.path).readAsBytesSync()), isFalse);
  });

  test('a rotated photo (EXIF orientation 6) is turned upright', () async {
    final out = await prepare(_jpeg(800, 600, orientation: 6), 'cc');
    expect((out.width, out.height), (600, 800));
    expect(_hasApp1(File(out.path).readAsBytesSync()), isFalse);
  });

  test('stripJpegMetadata rejects data that is not a JPEG', () {
    expect(MediaProcessor.stripJpegMetadata(Uint8List.fromList([1, 2, 3, 4, 5])), isNull);
    expect(MediaProcessor.stripJpegMetadata(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE1, 0xFF, 0xFF])), isNull);
  });
}
