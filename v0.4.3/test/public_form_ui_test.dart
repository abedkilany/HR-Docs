import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ali_baba_recruitment/forms_api.dart';
import 'package:ali_baba_recruitment/forms_page.dart';

http.Response jsonResponse(Object value, int status) => http.Response(
  jsonEncode(value),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  testWidgets(
    'long Arabic public form scrolls and retry keeps answers and request key',
    (tester) async {
      tester.view.physicalSize = const Size(390, 650);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final questions = List.generate(
        24,
        (i) => {
          'id': 'question-$i',
          'type': 'text',
          'label_en': i == 0 ? 'Candidate full name' : 'Question $i',
          'label_ar': i == 0 ? 'الاسم الكامل' : 'سؤال $i',
          'required': i == 0,
          'field_key': i == 0 ? 'full_name' : 'custom',
        },
      );
      final form = {
        'id': 'form-synthetic',
        'title_en': 'Application',
        'title_ar': 'طلب توظيف',
        'questions': questions,
      };
      final bodies = <Map<String, dynamic>>[];
      var submissions = 0;
      final api = FormsApi(
        enabled: true,
        client: MockClient((request) async {
          if (request.method == 'GET')
            return jsonResponse({
              'status': 'PASS',
              'version_id': 'version-1',
              'form': form,
            }, 200);
          bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          submissions++;
          if (submissions == 1)
            return jsonResponse({
              'status': 'FAIL',
              'error': 'synthetic network failure',
            }, 503);
          return jsonResponse({
            'status': 'PASS',
            'reference': 'HR-SYNTHETIC-01',
          }, 201);
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: PublicFormPage(formId: 'form-synthetic', api: api),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('طلب توظيف'), findsOneWidget);
      expect(find.byType(SingleChildScrollView), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w is Directionality && w.textDirection == TextDirection.rtl,
        ),
        findsAtLeastNWidgets(1),
      );
      await tester.tap(find.text('English'));
      await tester.pump();
      expect(
        find.byWidgetPredicate(
          (w) => w is Directionality && w.textDirection == TextDirection.ltr,
        ),
        findsAtLeastNWidgets(1),
      );
      await tester.tap(find.text('العربية'));
      await tester.pump();
      await tester.enterText(
        find.byType(TextFormField).first,
        'Synthetic Applicant',
      );
      await tester.scrollUntilVisible(
        find.text('إرسال الطلب'),
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('إرسال الطلب'));
      await tester.pumpAndSettle();
      expect(
        submissions,
        1,
        reason: 'answers=${bodies.map((b) => b['answers']).toList()}',
      );
      expect(find.textContaining('synthetic network failure'), findsOneWidget);
      expect(bodies.first['answers']['question-0'], 'Synthetic Applicant');
      final requestKey = bodies.first['request_key'];
      await tester.scrollUntilVisible(
        find.text('إرسال الطلب'),
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('إرسال الطلب'));
      await tester.pumpAndSettle();
      expect(bodies.last['request_key'], requestKey);
      expect(bodies.last['answers']['question-0'], 'Synthetic Applicant');
      expect(find.text('HR-SYNTHETIC-01'), findsOneWidget);
    },
  );

  testWidgets(
    'conditional section routing skips pages and keeps the route answer',
    (tester) async {
      final form = {
        'id': 'form-routed',
        'title_en': 'Routed application',
        'title_ar': 'طلب بمسارات',
        'sections': [
          {
            'id': 'start',
            'title_en': 'Start',
            'title_ar': 'البداية',
            'transitions': [
              {
                'question_id': 'route-q',
                'equals': 'direct',
                'target_section_id': 'finish',
              },
            ],
          },
          {'id': 'middle', 'title_en': 'Middle', 'title_ar': 'الوسط'},
          {'id': 'finish', 'title_en': 'Finish', 'title_ar': 'النهاية'},
        ],
        'questions': [
          {
            'id': 'route-q',
            'section_id': 'start',
            'type': 'choice',
            'label_en': 'Choose path',
            'label_ar': 'اختر المسار',
            'required': true,
            'options': [
              {'id': 'direct', 'en': 'Skip ahead', 'ar': 'تجاوز'},
              {'id': 'normal', 'en': 'Continue', 'ar': 'متابعة'},
            ],
          },
          {
            'id': 'middle-q',
            'section_id': 'middle',
            'type': 'text',
            'label_en': 'Middle answer',
            'label_ar': 'إجابة الوسط',
            'required': true,
          },
          {
            'id': 'finish-q',
            'section_id': 'finish',
            'type': 'text',
            'label_en': 'Final answer',
            'label_ar': 'الإجابة الأخيرة',
            'required': true,
          },
        ],
      };
      final bodies = <Map<String, dynamic>>[];
      final api = FormsApi(
        enabled: true,
        client: MockClient((request) async {
          if (request.method == 'GET')
            return jsonResponse({
              'status': 'PASS',
              'version_id': 'v1',
              'form': form,
            }, 200);
          bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return jsonResponse({
            'status': 'PASS',
            'reference': 'HR-ROUTE-01',
          }, 201);
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: PublicFormPage(formId: 'form-routed', api: api),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('تجاوز').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('متابعة'));
      await tester.pumpAndSettle();
      expect(find.text('النهاية'), findsOneWidget);
      expect(find.text('إجابة الوسط'), findsNothing);
      await tester.enterText(
        find.byType(TextFormField).first,
        'Synthetic answer',
      );
      await tester.tap(find.text('إرسال الطلب'));
      await tester.pumpAndSettle();
      expect(
        bodies,
        isNotEmpty,
        reason: 'Public submit did not reach the mocked API',
      );
      expect(find.text('HR-ROUTE-01'), findsOneWidget);
      expect(bodies.single['answers']['route-q'], 'direct');
      expect(bodies.single['answers']['finish-q'], 'Synthetic answer');
      expect(bodies.single['answers'].containsKey('middle-q'), isFalse);
    },
  );
}
