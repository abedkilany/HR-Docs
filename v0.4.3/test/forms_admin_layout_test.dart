import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ali_baba_recruitment/forms_api.dart';
import 'package:ali_baba_recruitment/forms_page.dart';
import 'package:ali_baba_recruitment/form_builder_page.dart';
import 'package:ali_baba_recruitment/store.dart';

void main() {
  testWidgets(
    'forms and inbox remain scrollable across window sizes with many records',
    (tester) async {
      final forms = List.generate(
        240,
        (index) => {
          'form_id': 'synthetic-form-$index',
          'form': {
            'title_en':
                'Synthetic recruitment form ${index.toString().padLeft(3, '0')}',
            'title_ar': 'نموذج توظيف اصطناعي $index',
            'updated_at': DateTime.utc(
              2026,
              1,
              1,
            ).add(Duration(days: index)).toIso8601String(),
          },
          'active': index.isEven,
          'submission_count': index * 3,
          'latest_published_at': index.isEven
              ? '2026-01-01T00:00:00.000Z'
              : null,
          'has_unpublished_changes': index % 5 == 0,
          'archived': index % 17 == 0,
          'deleted': index % 29 == 0,
        },
      );
      final api = FormsApi(
        enabled: true,
        origin: Uri.parse('https://hr-layout.example.test'),
        authorizationToken: () async => 'synthetic-token',
        client: MockClient((request) async {
          final payload = request.url.path.endsWith('/staff/forms')
              ? {'status': 'PASS', 'items': forms}
              : {'status': 'PASS', 'items': <Object>[]};
          return http.Response(
            jsonEncode(payload),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final store = WorkspaceStore()
        ..ready = true
        ..loaded = true;
      addTearDown(() {
        store.dispose();
        api.close();
      });

      final sizes = [
        const Size(320, 568),
        const Size(390, 640),
        const Size(768, 900),
        const Size(1440, 900),
      ];
      for (var i = 0; i < sizes.length; i++) {
        final size = sizes[i];
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = size.width == 390 ? 1.4 : 1;
        if (i == 0) {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: FormsAdminPage(ar: false, store: store, api: api),
              ),
            ),
          );
        } else {
          await tester.pump();
          final formsTab = find.text('Forms');
          await tester.ensureVisible(formsTab);
          await tester.tap(formsTab);
        }
        await tester.pumpAndSettle();
        final layoutError = tester.takeException();
        expect(
          layoutError,
          isNull,
          reason: 'Layout overflow at $size: $layoutError',
        );
        expect(find.byType(ListView), findsWidgets);
        await tester.drag(find.byType(ListView).first, const Offset(0, -900));
        await tester.pumpAndSettle();
        final builderError = tester.takeException();
        expect(builderError, isNull, reason: 'Scrolling overflow at $size');
        final inboxTab = find.text('Incoming applications');
        await tester.ensureVisible(inboxTab);
        await tester.tap(inboxTab);
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Inbox overflow at $size',
        );
      }
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    },
  );

  testWidgets(
    'builder and shared preview stay usable on compact and wide windows',
    (tester) async {
      final questions = List.generate(
        80,
        (index) => {
          'id': '00000000-0000-4000-8000-${index.toString().padLeft(12, '0')}',
          'type': index == 1 ? 'choice' : 'text',
          'label_en': 'Synthetic question ${index.toString().padLeft(3, '0')}',
          'label_ar': 'سؤال اصطناعي $index',
          'required': index == 0 ? null : true,
          'field_key': 'custom',
          if (index == 1) 'options': <Object>[],
        },
      );
      final savedForms = <Map<String, dynamic>>[];
      final api = FormsApi(
        enabled: true,
        origin: Uri.parse('https://hr-builder-layout.example.test'),
        authorizationToken: () async => 'synthetic-token',
        client: MockClient((request) async {
          if (request.method == 'POST' &&
              request.url.path.endsWith('/staff/forms')) {
            savedForms.add(jsonDecode(request.body) as Map<String, dynamic>);
          }
          return http.Response('{"status":"PASS"}', 200);
        }),
      );
      addTearDown(api.close);
      for (final size in [
        const Size(390, 640),
        const Size(900, 700),
        const Size(1440, 900),
      ]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = size.width == 390 ? 1.4 : 1;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: FormBuilderPage(
                api: api,
                ar: false,
                initial: {
                  'id': '11111111-1111-4111-8111-111111111111',
                  'language': 'both',
                  'title_en': 'Synthetic form',
                  'title_ar': 'نموذج اصطناعي',
                  'image_url': 'ش',
                  'questions': questions,
                  'sections': const <Object>[],
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final builderError = tester.takeException();
        expect(builderError, isNull, reason: 'Builder overflow at $size');
        if (size.width == 390) {
          final informationTab = find.text('Form information');
          await tester.ensureVisible(informationTab);
          await tester.tap(informationTab);
          await tester.pumpAndSettle();
          expect(savedForms, isEmpty);
          await tester.enterText(
            find.byType(TextField).first,
            'Synthetic form updated',
          );
          await tester.enterText(
            find.byKey(
              const ValueKey(
                'image-image_url-11111111-1111-4111-8111-111111111111',
              ),
            ),
            'رابط غير مكتمل',
          );
          await tester.pump(const Duration(seconds: 1));
          await tester.pumpAndSettle();
          expect(savedForms, isEmpty);
          await tester.tap(find.byTooltip('Save draft'));
          await tester.pumpAndSettle();
          expect(savedForms, isNotEmpty);
          final savedForm = savedForms.last['form'] as Map;
          expect(savedForm.containsKey('image_url'), isFalse);
          expect((savedForm['questions'] as List)[0]['required'], isTrue);
          expect((savedForm['questions'] as List)[1]['options'], isEmpty);
          expect(
            tester.takeException(),
            isNull,
            reason: 'Invalid image URL should not block draft saving',
          );
          final imageField = find.byKey(
            const ValueKey(
              'image-image_url-11111111-1111-4111-8111-111111111111',
            ),
          );
          final titleField = find.byType(TextField).first;
          final titleTop = tester.getTopLeft(titleField).dy;
          await tester.enterText(
            imageField,
            'https://images.example.test/logo.png',
          );
          await tester.pump(const Duration(seconds: 1));
          await tester.pumpAndSettle();
          expect(savedForms.length, 1);
          await tester.tap(find.byTooltip('Save draft'));
          await tester.pumpAndSettle();
          expect(
            (savedForms.last['form'] as Map)['image_url'],
            'https://images.example.test/logo.png',
          );
          expect(tester.getTopLeft(titleField).dy, closeTo(titleTop, 0.5));
          final editable = tester.widget<EditableText>(
            find.descendant(
              of: imageField,
              matching: find.byType(EditableText),
            ),
          );
          expect(editable.focusNode.hasFocus, isTrue);
          expect(
            editable.controller.text,
            'https://images.example.test/logo.png',
          );
          final firstQuestion = find.text('Synthetic question 000');
          if (firstQuestion.evaluate().isNotEmpty)
            await tester.tap(firstQuestion);
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Compact editor overflow',
          );
        }
        final previewToggle = find.byTooltip('Preview form');
        if (previewToggle.evaluate().isNotEmpty) {
          await tester.tap(previewToggle);
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Preview overflow at $size',
          );
        }
      }
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    },
  );

  testWidgets('job routes validate and shared role questions save manually', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 760);
    tester.view.devicePixelRatio = 1;
    final savedForms = <Map<String, dynamic>>[];
    final api = FormsApi(
      enabled: true,
      origin: Uri.parse('https://hr-job-layout.example.test'),
      authorizationToken: () async => 'synthetic-token',
      client: MockClient((request) async {
        if (request.method == 'POST' &&
            request.url.path.endsWith('/staff/forms')) {
          savedForms.add(jsonDecode(request.body) as Map<String, dynamic>);
        }
        return http.Response('{"status":"PASS"}', 200);
      }),
    );
    addTearDown(api.close);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FormBuilderPage(
            api: api,
            ar: false,
            initial: const {
              'id': '22222222-2222-4222-8222-222222222222',
              'language': 'both',
              'title_en': 'Synthetic role form',
              'title_ar': 'نموذج وظيفة اصطناعي',
              'sections': <Object>[
                {
                  'id': '33333333-3333-4333-8333-333333333333',
                  'kind': 'shared',
                  'title_en': 'Shared information',
                  'title_ar': 'المعلومات المشتركة',
                },
              ],
              'questions': <Object>[
                {
                  'id': '44444444-4444-4444-8444-444444444444',
                  'type': 'choice',
                  'field_key': 'department',
                  'section_id': '33333333-3333-4333-8333-333333333333',
                  'label_en': 'Which job?',
                  'label_ar': 'ما الوظيفة؟',
                  'options': <Object>[],
                },
              ],
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final addJob = find.text('Add job').first;
    await tester.ensureVisible(addJob);
    await tester.tap(addJob);
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(fields.evaluate().length - 2), 'Cashier');
    await tester.enterText(fields.last, 'كاشير');
    await tester.tap(find.text('Add job').last);
    await tester.pumpAndSettle();
    expect(find.text('Cashier'), findsWidgets);
    await tester.tap(find.text('Add job').first);
    await tester.pumpAndSettle();
    final secondFields = find.byType(TextField);
    await tester.enterText(
      secondFields.at(secondFields.evaluate().length - 2),
      'Data Entry',
    );
    await tester.enterText(secondFields.last, 'إدخال البيانات');
    await tester.tap(find.text('Add job').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add question').first);
    await tester.pumpAndSettle();
    expect(savedForms, isEmpty);
    await tester.tap(find.byTooltip('Save draft'));
    await tester.pumpAndSettle();
    expect(savedForms, hasLength(1));
    final form = savedForms.single['form'] as Map<String, dynamic>;
    final sections = (form['sections'] as List).cast<Map>();
    final questions = (form['questions'] as List).cast<Map>();
    final selector = questions.singleWhere(
      (q) => q['field_key'] == 'department',
    );
    final routes =
        (sections.firstWhere(
                  (section) => section['kind'] == 'shared',
                )['transitions']
                as List)
            .cast<Map>();
    final roleRoutes = routes
        .where((route) => route['question_id'] == selector['id'])
        .toList();
    expect(roleRoutes, hasLength(2));
    expect(
      roleRoutes.map((route) => route['target_section_id']).toSet(),
      hasLength(1),
    );
    final jobGroup = sections.singleWhere(
      (section) => section['kind'] == 'job_group',
    );
    expect(roleRoutes.first['target_section_id'], jobGroup['id']);
    expect(jobGroup['transitions'], isEmpty);
    final roleQuestion = questions.last;
    expect(roleQuestion['section_id'], jobGroup['id']);
    expect(
      (roleQuestion['conditions'] as List).single,
      containsPair('question_id', selector['id']),
    );
    expect(
      roleRoutes.map((route) => route['equals']).toSet(),
      (selector['options'] as List).map((option) => option['id']).toSet(),
    );

    Future<void> chooseJobAction(int index, String action) async {
      final menu = find.byTooltip('Job actions').at(index);
      await tester.ensureVisible(menu);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text(action).last);
      await tester.pumpAndSettle();
    }

    await chooseJobAction(1, 'Duplicate');
    expect(find.byTooltip('Job actions'), findsNWidgets(3));
    await chooseJobAction(2, 'Rename');
    final renameFields = find.byType(TextField);
    await tester.enterText(
      renameFields.at(renameFields.evaluate().length - 2),
      'Data Entry Plus',
    );
    await tester.enterText(renameFields.last, 'إدخال البيانات الممتدة');
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();
    await chooseJobAction(1, 'Remove');
    await tester.tap(find.text('Remove job').last);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Job actions'), findsNWidgets(2));
    expect(savedForms, hasLength(1));
    await tester.tap(find.byTooltip('Save draft'));
    await tester.pumpAndSettle();
    expect(savedForms, hasLength(2));
    final edited = savedForms.last['form'] as Map<String, dynamic>;
    final editedQuestions = (edited['questions'] as List).cast<Map>();
    final editedSections = (edited['sections'] as List).cast<Map>();
    final editedSelector = editedQuestions.singleWhere(
      (q) => q['field_key'] == 'department',
    );
    final editedOptions = (editedSelector['options'] as List).cast<Map>();
    expect(editedOptions.map((option) => option['en']).toSet(), {
      'Cashier',
      'Data Entry Plus',
    });
    final editedGroup = editedSections.singleWhere(
      (section) => section['kind'] == 'job_group',
    );
    final editedRoleQuestions = editedQuestions
        .where((question) => question['section_id'] == editedGroup['id'])
        .toList();
    expect(editedRoleQuestions, hasLength(1));
    expect(
      (editedRoleQuestions.single['conditions'] as List).single['equals'],
      editedOptions.singleWhere(
        (option) => option['en'] == 'Data Entry Plus',
      )['id'],
    );
    expect(tester.takeException(), isNull);
  });
}
