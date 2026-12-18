import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

bool localFileExists(String path) => File(path).existsSync();

Future<Uint8List?> readLocalFileBytes(String path) async {
  final file = File(path);
  if (!await file.exists()) return null;
  return file.readAsBytes();
}

Widget buildLocalPhotoPreview(
  String path, {
  double width = 56,
  double height = 56,
  BoxFit fit = BoxFit.cover,
}) {
  return Image.file(
    File(path),
    width: width,
    height: height,
    fit: fit,
  );
}

Future<({String localPath, int sizeBytes})> persistPickedPhotoFile(
  XFile file, {
  required String ext,
}) async {
  final docsDir = await getApplicationDocumentsDirectory();
  final photosDir = Directory(p.join(docsDir.path, 'stop_photos'));
  if (!await photosDir.exists()) {
    await photosDir.create(recursive: true);
  }
  final filename = 'photo_${DateTime.now().toUtc().millisecondsSinceEpoch}.$ext';
  final persistedPath = p.join(photosDir.path, filename);
  final copied = await File(file.path).copy(persistedPath);
  final sizeBytes = await copied.length();
  return (localPath: copied.path, sizeBytes: sizeBytes);
}
