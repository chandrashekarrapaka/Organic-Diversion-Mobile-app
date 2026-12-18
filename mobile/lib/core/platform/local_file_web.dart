import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

bool localFileExists(String path) => false;

Future<Uint8List?> readLocalFileBytes(String path) async => null;

Widget buildLocalPhotoPreview(
  String path, {
  double width = 56,
  double height = 56,
  BoxFit fit = BoxFit.cover,
}) {
  return Container(
    width: width,
    height: height,
    color: const Color(0xFFE2E8F0),
    alignment: Alignment.center,
    child: const Icon(Icons.photo_outlined, color: Color(0xFF475569)),
  );
}

Future<({String localPath, int sizeBytes})> persistPickedPhotoFile(
  XFile file, {
  required String ext,
}) async {
  final sizeBytes = await file.length();
  return (localPath: file.path, sizeBytes: sizeBytes);
}
