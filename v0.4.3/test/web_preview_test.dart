import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:ali_baba_recruitment/main.dart';
import 'package:ali_baba_recruitment/forms_api.dart';
import 'package:ali_baba_recruitment/public_form_page.dart';
import 'package:ali_baba_recruitment/store.dart';
import 'package:ali_baba_recruitment/google_web.dart' as web_google;
import 'package:ali_baba_recruitment/workspace_storage_web.dart' as web_storage;

void main() {
  test('Hosted Web OAuth is bound to the compile-time Worker host', () async {
    Uri? opened;
    const host = web_google.GoogleSession.host;
    final g = web_google.GoogleSession(
      origin: Uri.https(host),
      openBrowser: (uri) async {
        opened = uri;
        return true;
      },
    );
    expect(g.hosted, isTrue);
    expect(g.clientId, 'server-managed');
    await g.signIn();
    expect(opened, Uri.https(host, '/auth/check'));
  });
  test(
    'Local Web preview fails closed and cannot read or change Google data',
    () async {
      final g = web_google.GoogleSession();
      expect(g.connected, isFalse);
      expect(g.clientId, isNull);
      expect(
        () => g.configure({
          'installed': {'client_id': 'fake'},
        }),
        throwsUnsupportedError,
      );
      await expectLater(g.signIn(), throwsUnsupportedError);
      await expectLater(g.applications(), throwsUnsupportedError);
      await expectLater(g.journal(), throwsUnsupportedError);
      await expectLater(g.appendEvent({}), throwsUnsupportedError);
      await expectLater(g.cv('fake-file'), throwsUnsupportedError);
      await expectLater(g.accountIdentity(), throwsUnsupportedError);
      await g.restoreSession();
      expect(g.connected, isFalse);
    },
  );
  test(
    'Hosted Web restores a cookie session and uses fixed authenticated endpoints',
    () async {
      final paths = <String>[];
      final g = web_google.GoogleSession(
        origin: Uri.https(web_google.GoogleSession.host),
        client: MockClient((r) async {
          paths.add(r.url.path);
          expect(r.url.host, web_google.GoogleSession.host);
          expect(r.headers['X-HR-Request'] ?? r.headers['x-hr-request'], '1');
          expect(
            r.headers.keys.map((k) => k.toLowerCase()),
            isNot(contains('authorization')),
          );
          if (r.url.path == '/api/journal/append') {
            expect(r.method, 'POST');
            expect(jsonDecode(r.body), {'id': 'example'});
          }
          if (r.url.path == '/api/cv/mockFile12345') {
            return http.Response.bytes(
              utf8.encode('%PDF-1.4'),
              200,
              headers: {
                'x-hr-filename': 'CV.pdf',
                'x-hr-mime': 'application/pdf',
              },
            );
          }
          final user = {'emailAddress': 'test@example.test'};
          final payload = switch (r.url.path) {
            '/auth/session' => {'connected': true, 'user': user},
            '/api/snapshot' => {
              'user': user,
              'applications': {
                'values': [
                  ['Timestamp'],
                ],
              },
              'journal': {
                'values': [
                  ['Event ID'],
                ],
              },
            },
            '/api/logout' => {'connected': false},
            '/api/journal/append' => {'appended': true, 'conflict': false},
            '/api/journal' => {
              'values': [
                ['Event ID'],
              ],
            },
            _ => throw StateError('Unexpected request'),
          };
          return http.Response(jsonEncode(payload), 200);
        }),
      );
      await g.restoreSession();
      expect(g.connected, isTrue);
      final snapshot = await g.readSnapshot();
      expect(snapshot['user'], {'emailAddress': 'test@example.test'});
      expect((await g.appendEvent({'id': 'example'}))['appended'], isTrue);
      expect((await g.journal())['values'], [
        ['Event ID'],
      ]);
      final cv = await g.cv('mockFile12345');
      expect(cv['name'], 'CV.pdf');
      expect(utf8.decode(base64Decode(cv['data'] as String)), '%PDF-1.4');
      await g.disconnectSession();
      expect(g.connected, isFalse);
      expect(paths, [
        '/auth/session',
        '/api/snapshot',
        '/api/journal/append',
        '/api/journal',
        '/api/cv/mockFile12345',
        '/api/logout',
      ]);
    },
  );
  test(
    'Web keeps pending events and conflicts only in the current memory instance',
    () {
      final storage = web_storage.WorkspaceStorage();
      expect(storage.readConfig(), isNull);
      expect(() => storage.writeConfig('{}'), throwsUnsupportedError);
      storage.writeState(
        '{"language":"ar","pending":[{"id":"one"}],"conflicts":[{"id":"two"}],"extra":"not retained"}',
      );
      expect(jsonDecode(storage.readState()!)['pending'], [
        {'id': 'one'},
      ]);
      expect(jsonDecode(storage.readState()!)['conflicts'], [
        {'id': 'two'},
      ]);
      expect(jsonDecode(storage.readState()!).containsKey('extra'), isFalse);
      expect(web_storage.WorkspaceStorage().readState(), isNull);
    },
  );
  testWidgets('Public form accepts a manually entered Arabic birth date', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final form = <String, dynamic>{
      'id': 'date-preview',
      'language': 'both',
      'title_ar': 'نموذج اختبار التاريخ',
      'title_en': 'Date test form',
      'sections': [
        {'id': 'one', 'title_ar': 'القسم الأول', 'title_en': 'First section'},
        {'id': 'two', 'title_ar': 'القسم الثاني', 'title_en': 'Second section'},
      ],
      'questions': [
        {
          'id': 'birth',
          'field_key': 'birth_date',
          'section_id': 'one',
          'type': 'date',
          'required': true,
          'label_ar': 'تاريخ الميلاد',
          'label_en': 'Date of birth',
        },
        {
          'id': 'next',
          'section_id': 'two',
          'type': 'text',
          'required': false,
          'label_ar': 'اسم إضافي',
          'label_en': 'Another name',
        },
      ],
    };
    await tester.pumpWidget(
      MaterialApp(
        home: PublicFormPage(
          formId: 'date-preview',
          api: FormsApi(enabled: false),
          previewForm: form,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final dateField = find.byType(TextFormField).first;
    await tester.enterText(dateField, '24/08/1995');
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextFormField>(dateField).controller!.text,
      '24/08/1995',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Answers do not leak between form sections', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final form = <String, dynamic>{
      'id': 'section-isolation-preview',
      'language': 'both',
      'title_ar': 'اختبار عزل الصفحات',
      'title_en': 'Section isolation test',
      'sections': [
        {'id': 'first', 'title_ar': 'الأولى', 'title_en': 'First'},
        {'id': 'second', 'title_ar': 'الثانية', 'title_en': 'Second'},
      ],
      'questions': [
        {
          'id': 'first-answer',
          'section_id': 'first',
          'type': 'text',
          'required': true,
          'label_ar': 'إجابة الصفحة الأولى',
          'label_en': 'First page answer',
        },
        {
          'id': 'second-answer',
          'section_id': 'second',
          'type': 'text',
          'required': false,
          'label_ar': 'إجابة الصفحة الثانية',
          'label_en': 'Second page answer',
        },
      ],
    };
    await tester.pumpWidget(
      MaterialApp(
        home: PublicFormPage(
          formId: 'section-isolation-preview',
          api: FormsApi(enabled: false),
          previewForm: form,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).first,
      'first page value',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    expect(find.text('الثانية'), findsOneWidget);
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).controller.text,
      isEmpty,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Long public questions and dropdown answers stay inside fields', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const longLabel =
        'أرسل المورد إشعار مدين بقيمة 500 دولار كحسم شهري وهو مورد رسمي مسجل في الضريبة على القيمة المضافة';
    const longOption =
        'إدخال القيد في التصريح الضريبي الحالي وإبلاغ المدير المالي ومتابعة التسوية قبل إقفال الفترة';
    final form = <String, dynamic>{
      'id': 'long-field-preview',
      'language': 'both',
      'title_ar': 'اختبار الحقول الطويلة',
      'title_en': 'Long fields test',
      'sections': [
        {'id': 'one', 'title_ar': 'القسم', 'title_en': 'Section'},
      ],
      'questions': [
        {
          'id': 'long-label',
          'section_id': 'one',
          'type': 'text',
          'required': false,
          'label_ar': longLabel,
          'label_en': longLabel,
        },
        {
          'id': 'long-option',
          'section_id': 'one',
          'type': 'select',
          'required': false,
          'label_ar': 'اختر الإجراء المناسب',
          'label_en': 'Choose an action',
          'options': [
            {'id': 'long', 'ar': longOption, 'en': longOption},
          ],
        },
        {
          'id': 'short-label',
          'section_id': 'one',
          'type': 'text',
          'required': false,
          'label_ar': 'الاسم',
          'label_en': 'Name',
        },
      ],
    };
    await tester.pumpWidget(
      MaterialApp(
        home: PublicFormPage(
          formId: 'long-field-preview',
          api: FormsApi(enabled: false),
          previewForm: form,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final longLabelWidth = tester
        .getSize(find.byKey(const ValueKey('public-question-long-label')))
        .width;
    final longOptionWidth = tester
        .getSize(find.byKey(const ValueKey('public-question-long-option')))
        .width;
    final shortLabelWidth = tester
        .getSize(find.byKey(const ValueKey('public-question-short-label')))
        .width;
    expect(longLabelWidth, greaterThan(shortLabelWidth));
    expect(longOptionWidth, greaterThan(shortLabelWidth));
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text(longOption).last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Actual browser launches a disconnected shared workspace without Desktop OAuth setup',
    (tester) async {
      tz.initializeTimeZones();
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = WorkspaceStore();
      await tester.pumpWidget(RecruitmentApp(store: store));
      await tester.pumpAndSettle();
      expect(store.ready, isTrue);
      expect(store.loaded, isFalse);
      expect(store.records, isEmpty);
      expect(find.byKey(const Key('sidebar-version')), findsOneWidget);
      expect(find.textContaining('0.4.5'), findsOneWidget);
      await tester.tap(find.text('فتح الإعدادات'));
      await tester.pumpAndSettle();
      expect(find.text('إعداد Google'), findsNothing);
      final connect = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'ربط Google'),
      );
      expect(connect.onPressed, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    skip: !kIsWeb,
  );
  testWidgets(
    'Arabic glyph family remains selected on actual mixed-language buttons',
    (tester) async {
      tz.initializeTimeZones();
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = WorkspaceStore();
      await tester.pumpWidget(RecruitmentApp(store: store));
      await tester.pumpAndSettle();
      // Local synthetic snapshot: no network or personal information.
      store.loaded = true;
      store.notifyListeners();
      await tester.pumpAndSettle();

      void expectFont(String label) {
        final text = find.text(label);
        expect(text, findsOneWidget);
        final rich = find.descendant(of: text, matching: find.byType(RichText));
        expect(rich, findsOneWidget);
        expect(
          tester.widget<RichText>(rich).text.style?.fontFamily,
          'NotoSansArabic',
        );
      }

      expectFont('العربية');
      expectFont('View applicants');
      await tester.tap(find.text('العربية'));
      await tester.pumpAndSettle();
      expect(store.ar, isTrue);
      expectFont('English');
      expectFont('عرض المتقدمين');
      final theme = Theme.of(tester.element(find.text('عرض المتقدمين')));
      expect(theme.textTheme.bodyMedium?.fontFamily, 'NotoSansArabic');
      expect(theme.textTheme.labelLarge?.fontFamily, 'NotoSansArabic');
      expect(
        theme.inputDecorationTheme.labelStyle?.fontFamily,
        'NotoSansArabic',
      );
      expect(
        theme.inputDecorationTheme.hintStyle?.fontFamily,
        'NotoSansArabic',
      );
      expect(
        theme.dataTableTheme.headingTextStyle?.fontFamily,
        'NotoSansArabic',
      );
      expect(theme.dataTableTheme.dataTextStyle?.fontFamily, 'NotoSansArabic');
      await tester.tap(find.text('English'));
      await tester.pumpAndSettle();
      expect(store.ar, isFalse);
      expectFont('العربية');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    skip: !kIsWeb,
  );
}
