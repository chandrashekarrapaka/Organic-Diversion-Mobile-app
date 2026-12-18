import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import '../../core/platform/local_file_helper.dart';
import '../../models/route_stop.dart';

class PickedPhotoResult {
  const PickedPhotoResult({
    required this.localPath,
    required this.mimeType,
    required this.sizeBytes,
  });

  final String localPath;
  final String mimeType;
  final int sizeBytes;
}

abstract class PhotoPickerProvider {
  Future<PickedPhotoResult?> pickPhoto({bool fromCamera = true});
}

class ImagePickerPhotoProvider implements PhotoPickerProvider {
  ImagePickerPhotoProvider({ImagePicker? picker}) : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;

  static const int maxFileSizeBytes = 10 * 1024 * 1024; // Matches Catalyst attachmentService.js

  @override
  Future<PickedPhotoResult?> pickPhoto({bool fromCamera = true}) async {
    final file = await _picker.pickImage(
      source: fromCamera ? ImageSource.camera : ImageSource.gallery,
      imageQuality: 85,
    );
    if (file == null) return null;

    final ext = p.extension(file.path).toLowerCase();
    final normalizedExt = (ext == '.png' || ext == '.webp') ? ext : '.jpg';
    final mimeType = normalizedExt == '.png'
        ? 'image/png'
        : normalizedExt == '.webp'
            ? 'image/webp'
            : 'image/jpeg';

    final persisted = await persistPickedPhotoFile(file, ext: normalizedExt.replaceFirst('.', ''));
    final sizeBytes = persisted.sizeBytes;

    if (sizeBytes <= 0 || sizeBytes > maxFileSizeBytes) {
      throw StateError('Photo size ($sizeBytes bytes) exceeds 10 MB limit.');
    }

    return PickedPhotoResult(
      localPath: persisted.localPath,
      mimeType: mimeType,
      sizeBytes: sizeBytes,
    );
  }
}

typedef StopNavigationLauncher = Future<bool> Function(RouteStopItem stop);

Future<bool> launchNativeStopNavigation(RouteStopItem stop) async {
  final encodedAddress = Uri.encodeComponent(stop.address);
  final Uri targetUri;
  if (stop.siteLatitude != null && stop.siteLongitude != null) {
    final lat = stop.siteLatitude!;
    final lng = stop.siteLongitude!;
    targetUri = Uri.parse('https://www.google.com/maps/search/?api=1&query=$lat,$lng');
  } else {
    targetUri = Uri.parse('https://www.google.com/maps/search/?api=1&query=$encodedAddress');
  }
  return launchUrl(targetUri, mode: LaunchMode.externalApplication);
}
