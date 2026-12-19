import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:ali_baba_hr_platform/session_vault.dart';
void main(){
  test('DEV Credential Manager bridge isolated target roundtrip and removal',(){
    final path=Platform.environment['ALI_BABA_VAULT_TEST_DLL'];
    expect(path,isNotNull);
    final vault=WindowsSessionVault(target:'AliBabaHR/V050/DEV/SyntheticTest/${DateTime.now().microsecondsSinceEpoch}',libraryPath:path);
    try{expect(vault.read(),isNull);vault.write('synthetic-test-only');expect(vault.read(),'synthetic-test-only');vault.clear();expect(vault.read(),isNull);}finally{vault.clear();}
  });
}
