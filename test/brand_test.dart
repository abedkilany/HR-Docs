import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ali_baba_hr_platform/brand.dart';
void main(){
  test('Original V0.4.3 primary and surfaces are retained',(){
    for(final ar in [true,false]){
      final theme=aliBabaTheme(ar);
      expect(theme.colorScheme.primary,const Color(0xffe91e2b));
      expect(theme.scaffoldBackgroundColor,const Color(0xfff5f6f8));
      expect(theme.colorScheme.surface,Colors.white);
    }
  });
}
