import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:ali_baba_recruitment/profile.dart';
import 'package:ali_baba_recruitment/store.dart';
import 'package:ali_baba_recruitment/main.dart' show Workspace;
void main(){
 testWidgets('Sidebar version fits its fixed-width card at desktop sizes and larger text', (tester) async {
  tz.initializeTimeZones();
  tester.view.physicalSize=const Size(1100,900);tester.view.devicePixelRatio=1;
  addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
  final dir=Directory.systemTemp.createTempSync('hr-sidebar-test');
  final store=WorkspaceStore(directory:dir)..ready=true;
  addTearDown((){store.dispose();dir.deleteSync(recursive:true);});
  await tester.pumpWidget(MaterialApp(home:MediaQuery(data:const MediaQueryData(size:Size(1100,900),textScaler:TextScaler.linear(1.3)),child:Workspace(store:store))));
  await tester.pump();
  final version=find.byKey(const Key('sidebar-version'));
  expect(version,findsOneWidget);
  expect(tester.getSize(version).width,lessThanOrEqualTo(178.0));
  expect(tester.takeException(),isNull);
  await tester.pumpWidget(const SizedBox());
 });
 testWidgets('Native fields and dropdowns stay editable during sync, error and language change',(tester)async{
  tz.initializeTimeZones();tester.view.resetPhysicalSize();tester.view.physicalSize=const Size(1440,1000);tester.view.devicePixelRatio=1;addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
  final dir=Directory.systemTemp.createTempSync('hr-widget-test');final store=WorkspaceStore(directory:dir)..ready=true..loaded=true;addTearDown((){store.dispose();dir.deleteSync(recursive:true);});
  final p=<String,dynamic>{'id':'M-test','en':'Test','dep':'data','date':'2026-12-13','state':'new','source':'manual'};
  await tester.pumpWidget(MaterialApp(localizationsDelegates:GlobalMaterialLocalizations.delegates,supportedLocales:const [Locale('en'),Locale('ar')],home:Scaffold(body:Builder(builder:(context)=>TextButton(onPressed:()=>showDialog<void>(context:context,builder:(_)=>ProfileEditor(store:store,record:p,revision:'')),child:const Text('Open'))))));await tester.tap(find.text('Open'));await tester.pumpAndSettle();
  final phone=find.byKey(const ValueKey('field-phone'));await tester.ensureVisible(phone);await tester.enterText(phone,'03123456');await tester.pump();
  store.busy=true;store.notifyListeners();await tester.pump();
  final department=find.byKey(const ValueKey('editor-dep'));await tester.ensureVisible(department);await tester.tap(department);await tester.pump(const Duration(milliseconds:300));await tester.tap(find.text('Cashier').last);await tester.pump(const Duration(milliseconds:300));expect(tester.widget<DropdownButtonFormField<String>>(department).initialValue,'cash');
  store.busy=false;store.error='403';store.notifyListeners();await tester.pumpAndSettle();expect(tester.widget<TextField>(phone).controller!.text,'03123456');
  await tester.enterText(phone,'70123456');store.ar=true;store.notifyListeners();await tester.pumpAndSettle();expect(tester.widget<TextField>(phone).controller!.text,'70123456');
  final date=find.byKey(const ValueKey('field-date'));await tester.ensureVisible(date);await tester.tap(date);await tester.pumpAndSettle();expect(find.byType(DatePickerDialog),findsOneWidget);await tester.tap(find.text('Cancel').last);await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('save-record')));await tester.pumpAndSettle();expect(store.pending.length,1);expect(store.pending.single['record']['dep'],'cash');expect(store.pending.single['record']['phone'],'70123456');
  await tester.pumpWidget(const SizedBox());
 });
 testWidgets('Workspace uses an inline profile and preserves edits during sync and navigation', (tester) async {
  tz.initializeTimeZones();tester.view.physicalSize=const Size(1600,1000);tester.view.devicePixelRatio=1;addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
  final dir=Directory.systemTemp.createTempSync('hr-inline-test');final store=WorkspaceStore(directory:dir)..ready=true..loaded=true;addTearDown((){store.dispose();dir.deleteSync(recursive:true);});
  await tester.pumpWidget(MaterialApp(localizationsDelegates:GlobalMaterialLocalizations.delegates,supportedLocales:const [Locale('en'),Locale('ar')],home:Workspace(store:store)));
  await tester.tap(find.text('Applicants').first);await tester.pumpAndSettle();
  await tester.tap(find.text('Add applicant'));await tester.pumpAndSettle();
  expect(find.byType(Dialog),findsNothing);expect(find.byType(ProfileEditor),findsOneWidget);
  final name=find.byKey(const ValueKey('field-en'));await tester.ensureVisible(name);await tester.enterText(name,'Example applicant');
  final phone=find.byKey(const ValueKey('field-phone'));await tester.ensureVisible(phone);await tester.enterText(phone,'03123456');
  store.busy=true;store.notifyListeners();await tester.pump(const Duration(milliseconds:100));
  expect(tester.widget<TextField>(phone).controller!.text,'03123456');
  final dep=find.byKey(const ValueKey('editor-dep'));await tester.ensureVisible(dep);await tester.tap(dep);await tester.pump(const Duration(milliseconds:300));await tester.tap(find.text('Cashier').last);await tester.pump(const Duration(milliseconds:300));
  expect(tester.widget<DropdownButtonFormField<String>>(dep).initialValue,'cash');
  store.busy=false;store.error='403';store.notifyListeners();await tester.pumpAndSettle();
  await tester.tap(find.text('Settings').first);await tester.pumpAndSettle();expect(find.text('Discard unsaved changes?'),findsOneWidget);await tester.tap(find.text('Cancel').last);await tester.pumpAndSettle();expect(tester.widget<TextField>(phone).controller!.text,'03123456');
  final save=find.byKey(const Key('save-record'));await tester.ensureVisible(save);await tester.tap(save);await tester.pumpAndSettle();expect(store.pending.single['record']['dep'],'cash');expect(store.pending.single['record']['phone'],'03123456');expect(find.byType(ProfileEditor),findsNothing);await tester.pumpWidget(const SizedBox());
 });
}
