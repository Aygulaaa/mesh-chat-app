import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:cryptography/dart.dart';
import 'package:path/path.dart' as p;

/// Owns the app's file folders and the low-level file I/O for transfers.
///
/// ```
/// <documents>/media/     sent and received attachments
/// <documents>/stickers/  stickers imported by the user
/// ```
/// Everything stays inside the app sandbox.
class MediaStore {
  MediaStore(this.root);

  final Directory root;

  Directory get mediaDir => Directory(p.join(root.path, 'media'));
  Directory get stickersDir => Directory(p.join(root.path, 'stickers'));

  Future<void> ensureDirs() async {
    await mediaDir.create(recursive: true);
    await stickersDir.create(recursive: true);
  }

  /// Stable on-disk location of a transfer. The original extension is kept so
  /// players and "open with" apps recognise the type.
  String pathForTransfer(String transferIdHex, String fileName) {
    var ext = p.extension(fileName).toLowerCase();
    if (ext.length > 8 || !RegExp(r'^\.[a-z0-9]+$').hasMatch(ext)) ext = '';
    return p.join(mediaDir.path, '$transferIdHex$ext');
  }

  /// Where a stored attachment path lives **now**.
  ///
  /// The database only needs the file name: on iOS the app's container
  /// folder changes on every install or update, so an absolute path saved
  /// yesterday may point nowhere today. Older rows hold absolute paths;
  /// taking the base name re-roots those too.
  static String resolveIn(String mediaDirPath, String storedPath) =>
      p.join(mediaDirPath, p.basename(storedPath));

  Future<File> copyInto(String sourcePath, String destPath) async {
    await Directory(p.dirname(destPath)).create(recursive: true);
    return File(sourcePath).copy(destPath);
  }

  /// SHA-256 of a whole file, computed off the UI thread.
  Future<Uint8List> sha256OfFile(String path) => Isolate.run(() {
        final bytes = File(path).readAsBytesSync();
        return Uint8List.fromList(const DartSha256().hashSync(bytes).bytes);
      });

  /// Creates (or truncates) the file a download is written into.
  Future<void> allocate(String path) async {
    await Directory(p.dirname(path)).create(recursive: true);
    await File(path).writeAsBytes(const [], flush: false);
  }

  Future<Uint8List> readChunk(String path, int index, int chunkSize) async {
    final raf = await File(path).open();
    try {
      await raf.setPosition(index * chunkSize);
      return await raf.read(chunkSize);
    } finally {
      await raf.close();
    }
  }

  /// Random-access write: chunks may arrive in any order.
  /// (Dart's `FileMode.append` opens read/write and allows seeking.)
  Future<void> writeChunk(
    String path,
    int index,
    int chunkSize,
    Uint8List data,
  ) async {
    final raf = await File(path).open(mode: FileMode.append);
    try {
      await raf.setPosition(index * chunkSize);
      await raf.writeFrom(data);
    } finally {
      await raf.close();
    }
  }

  Future<void> delete(String path) async {
    final f = File(path);
    if (await f.exists()) await f.delete();
  }
}
