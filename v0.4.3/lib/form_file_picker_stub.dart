import 'package:file_selector/file_selector.dart';

import 'form_file_picker.dart';

Future<List<FormUploadFile>> pickFormUploadFiles({
  required bool multiple,
}) async {
  final files = await openFiles(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'PDF and images',
        extensions: ['pdf', 'jpg', 'jpeg', 'png'],
      ),
    ],
  );
  final selected = multiple ? files : files.take(1);
  return [
    for (final file in selected)
      FormUploadFile(name: file.name, bytes: await file.readAsBytes()),
  ];
}
