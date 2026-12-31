import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ali_baba_recruitment/form_file_picker_web.dart';
import 'package:web/web.dart' as web;

void main() {
  test(
    'Reads selected browser file bytes without a temporary Blob URL',
    () async {
      final source = Uint8List.fromList([37, 80, 68, 70, 45, 49, 46, 55]);
      final file = web.File([source.toJS].toJS, 'resume.pdf');

      expect(await readBrowserFile(file), source);
    },
  );
}
