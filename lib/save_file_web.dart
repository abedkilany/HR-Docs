import 'dart:typed_data';
import 'package:file_selector/file_selector.dart';

Future<bool> saveBytes(String name, Uint8List bytes, {String mimeType = 'application/octet-stream', List<XTypeGroup> types = const []}) async {
  final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  final file = XFile.fromData(bytes, name: safe, mimeType: mimeType);
  await file.saveTo(safe);
  return true;
}
