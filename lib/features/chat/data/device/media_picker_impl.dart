import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/constants/mesh_constants.dart';
import '../media/media_processor.dart';
import '../../domain/services/device_media.dart';

class MediaPickerImpl implements MediaPicker {
  final ImagePicker _images = ImagePicker();

  @override
  Future<PickedMedia?> pickImage({required bool fromCamera}) async {
    final x = await _images.pickImage(
      source: fromCamera ? ImageSource.camera : ImageSource.gallery,
      // The final size and quality, done natively (fast). MediaProcessor
      // sends an upright result as it is and only re-encodes the rest.
      maxWidth: MediaProcessor.imageMaxSide.toDouble(),
      maxHeight: MediaProcessor.imageMaxSide.toDouble(),
      imageQuality: MediaProcessor.imageQuality,
    );
    return x == null ? null : PickedMedia(path: x.path, name: x.name);
  }

  @override
  Future<PickedMedia?> pickVideo({required bool fromCamera}) async {
    final x = await _images.pickVideo(
      source: fromCamera ? ImageSource.camera : ImageSource.gallery,
      maxDuration: MeshConstants.maxVideoDuration,
    );
    return x == null ? null : PickedMedia(path: x.path, name: x.name);
  }

  @override
  Future<PickedMedia?> pickFile() async {
    final f = await FilePicker.pickFile();
    final path = f?.path;
    if (f == null || path == null) return null;
    return PickedMedia(path: path, name: f.name);
  }
}
