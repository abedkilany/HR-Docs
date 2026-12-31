import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'form_file_picker.dart';

Future<List<FormUploadFile>> pickFormUploadFiles({
  required bool multiple,
}) async {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = '.pdf,.jpg,.jpeg,.png'
    ..multiple = multiple;
  input.style.position = 'fixed';
  input.style.left = '-10000px';
  web.document.body?.append(input);

  final result = Completer<List<web.File>>();
  void completeSelection(web.Event _) {
    if (!result.isCompleted) {
      final files = input.files!;
      result.complete([
        for (var i = 0; i < files.length; i++)
          if (files.item(i) case final file?) file,
      ]);
    }
  }

  void cancelSelection(web.Event _) {
    if (!result.isCompleted) result.complete(const []);
  }

  final changeListener = completeSelection.toJS;
  final cancelListener = cancelSelection.toJS;
  input.addEventListener('change', changeListener);
  input.addEventListener('cancel', cancelListener);
  try {
    input.click();
    final selected = await result.future;
    final limited = multiple ? selected : selected.take(1);
    final files = <FormUploadFile>[];
    for (final file in limited) {
      if (file.size > 10 * 1024 * 1024) {
        throw StateError('Each file must be 10 MiB or smaller.');
      }
      files.add(
        FormUploadFile(name: file.name, bytes: await readBrowserFile(file)),
      );
    }
    return files;
  } finally {
    input.removeEventListener('change', changeListener);
    input.removeEventListener('cancel', cancelListener);
    input.remove();
  }
}

Future<Uint8List> readBrowserFile(web.File file) {
  final reader = web.FileReader();
  final result = Completer<Uint8List>();
  void onLoad(web.Event _) {
    if (result.isCompleted) return;
    final value = reader.result;
    final buffer = value as JSArrayBuffer;
    result.complete(buffer.toDart.asUint8List());
  }

  void onError(web.Event _) {
    if (!result.isCompleted) {
      result.completeError(StateError('Could not read the selected file.'));
    }
  }

  reader.addEventListener('load', onLoad.toJS);
  reader.addEventListener('error', onError.toJS);
  reader.readAsArrayBuffer(file);
  return result.future.whenComplete(() {
    reader.removeEventListener('load', onLoad.toJS);
    reader.removeEventListener('error', onError.toJS);
  });
}
