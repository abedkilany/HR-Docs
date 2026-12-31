import 'dart:typed_data';

import 'form_file_picker_stub.dart'
    if (dart.library.js_interop) 'form_file_picker_web.dart'
    as platform;

class FormUploadFile {
  const FormUploadFile({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;
}

Future<List<FormUploadFile>> pickFormUploadFiles({required bool multiple}) =>
    platform.pickFormUploadFiles(multiple: multiple);
