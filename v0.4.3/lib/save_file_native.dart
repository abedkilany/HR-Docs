import 'dart:io';
import 'dart:typed_data';
import 'package:file_selector/file_selector.dart';

Future<bool> saveBytes(String name, Uint8List bytes, {String mimeType = 'application/octet-stream', List<XTypeGroup> types = const []}) async {
  final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  final location = await getSaveLocation(suggestedName: safe, acceptedTypeGroups: types);
  if (location == null) {
    return false;
  }
  await File(location.path).writeAsBytes(bytes, flush: true);
  return true;
}
