// ignore_for_file: invalid_use_of_protected_member
part of 'form_builder_page.dart';

extension _FormBuilderActions on _FormBuilderPageState {
  void changed() {
    localChanges = true;
    final snapshot = copyRecord(draft);
    if (undoHistory.isEmpty ||
        jsonEncode(undoHistory.last) != jsonEncode(snapshot)) {
      undoHistory.add(snapshot);
      if (undoHistory.length > 50) undoHistory.removeAt(0);
      redoHistory.clear();
    }
    revision++;
    setState(() {
      saved = false;
      error = '';
    });
  }

  void restoreHistory(Record value) {
    for (final controller in imageControllers.values) {
      controller.dispose();
    }
    imageControllers.clear();
    draft = copyRecord(value);
    titleEn.text = s(draft['title_en']);
    titleAr.text = s(draft['title_ar']);
    descriptionEn.text = s(draft['description_en']);
    descriptionAr.text = s(draft['description_ar']);
    privacyEn.text = s(draft['privacy_en']);
    privacyAr.text = s(draft['privacy_ar']);
    selected = questions.isEmpty
        ? -1
        : selected.clamp(0, questions.length - 1).toInt();
    revision++;
    saved = false;
    error = '';
  }

  void undo() {
    if (undoHistory.length < 2) return;
    setState(() {
      redoHistory.add(copyRecord(draft));
      undoHistory.removeLast();
      restoreHistory(undoHistory.last);
    });
  }

  void redo() {
    if (redoHistory.isEmpty) return;
    setState(() {
      final next = redoHistory.removeLast();
      undoHistory.add(copyRecord(next));
      restoreHistory(next);
    });
  }

  Future<void> saveDraft() async {
    if (saving) return;
    final currentRevision = revision;
    setState(() {
      saving = true;
      saved = false;
      error = '';
    });
    try {
      draft['title_en'] = titleEn.text.trim();
      draft['title_ar'] = titleAr.text.trim();
      draft['description_en'] = descriptionEn.text.trim();
      draft['description_ar'] = descriptionAr.text.trim();
      draft['privacy_en'] = privacyEn.text.trim();
      draft['privacy_ar'] = privacyAr.text.trim();
      final outgoing = copyRecord(draft);
      normalizeQuestionDrafts(outgoing);
      removeInvalidImageUrls(outgoing);
      await widget.api.post('staff/forms', {'form': outgoing});
      if (mounted && revision == currentRevision) setState(() => saved = true);
    } catch (e) {
      if (mounted)
        setState(() {
          error = friendlySaveError(e);
          saved = false;
        });
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  bool hasArabic(String value) => RegExp(r'[\u0600-\u06ff]').hasMatch(value);

  Record bilingualText(String source) {
    final value = source.trim();
    if (value.isEmpty) return {'en': '', 'ar': ''};
    final pipe = value.lastIndexOf(' | ');
    if (pipe > 0) {
      final left = value.substring(0, pipe).trim();
      final right = value.substring(pipe + 3).trim();
      if (hasArabic(left) && !hasArabic(right))
        return {'en': right, 'ar': left};
      if (!hasArabic(left) && hasArabic(right))
        return {'en': left, 'ar': right};
    }
    final slash = value.split(' / ');
    if (slash.length == 2) {
      final left = slash.first.trim(), right = slash.last.trim();
      if (hasArabic(left) && !hasArabic(right))
        return {'en': right, 'ar': left};
      if (!hasArabic(left) && hasArabic(right))
        return {'en': left, 'ar': right};
    }
    final lines = value.split(RegExp(r'\r?\n'));
    if (lines.length > 1) {
      final firstArabic = lines.indexWhere(hasArabic);
      final firstEnglish = lines.indexWhere(
        (line) => line.trim().isNotEmpty && !hasArabic(line),
      );
      if (firstArabic > 0 && firstEnglish == 0) {
        return {
          'en': lines.take(firstArabic).join('\n').trim(),
          'ar': lines.skip(firstArabic).join('\n').trim(),
        };
      }
      if (firstEnglish > 0 && firstArabic == 0) {
        return {
          'ar': lines.take(firstEnglish).join('\n').trim(),
          'en': lines.skip(firstEnglish).join('\n').trim(),
        };
      }
    }
    // Preserve mixed-language source text verbatim when it has no clear separator.
    return {'en': value, 'ar': value};
  }

  Future<void> importVerifiedLegacyForm() async {
    if (questions.isNotEmpty) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(t('Replace this draft?', 'استبدال هذه المسودة؟')),
          content: Text(
            t(
              'Importing replaces the current unsaved questions and sections.',
              'سيستبدل الاستيراد الأسئلة والأقسام غير المحفوظة الحالية.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(t('Cancel', 'إلغاء')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(t('Replace', 'استبدال')),
            ),
          ],
        ),
      );
      if (replace != true) return;
    }
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Verified form JSON', extensions: ['json']),
      ],
    );
    if (file == null) return;
    try {
      final root = jsonDecode(await file.readAsString()) as Map;
      final sourceSections =
          (root['sections'] as List?)?.cast<Record>() ?? const <Record>[];
      final sourceItems = sourceSections
          .expand((section) => (section['items'] as List?) ?? const [])
          .whereType<Map>()
          .map((item) => item.cast<String, dynamic>())
          .toList();
      if (sourceSections.length != 9 || sourceItems.length != 126) {
        throw const FormatException(
          'Expected the verified nine-section, 126-question export.',
        );
      }
      final sectionIds = <int, String>{
        for (final section in sourceSections) section['index'] as int: uuid(),
      };
      final convertedSections = <Record>[];
      for (final source in sourceSections) {
        final title = bilingualText(s(source['title']));
        final description = bilingualText(s(source['helpText']));
        convertedSections.add({
          'id': sectionIds[source['index']],
          'title_en': title['en'],
          'title_ar': title['ar'],
          'description_en': description['en'],
          'description_ar': description['ar'],
          'transitions': <Record>[],
          if ((source['index'] as int) >= 3) 'terminal': true,
        });
      }
      var convertedQuestions = <Record>[];
      final sharedSalary = <Record>[];
      final sharedCv = <Record>[];
      String mappedType(String value) => switch (value) {
        'TEXT' => 'text',
        'PARAGRAPH_TEXT' => 'long_text',
        'DATE' => 'date',
        'MULTIPLE_CHOICE' => 'choice',
        'CHECKBOX' => 'multi_choice',
        'FILE_UPLOAD' => 'attachment',
        _ => throw FormatException('Unsupported source question type: $value'),
      };
      String fieldKey(String label) {
        final lower = label.toLowerCase();
        if (lower.contains('which department would you like to join?') ||
            lower.startsWith('أي قسم ترغب بالانضمام إليه؟'))
          return 'department';
        if (lower.contains('full name') || lower.contains('الاسم الكامل'))
          return 'full_name';
        if (lower.contains('phone number') || lower.contains('رقم الهاتف'))
          return 'phone';
        if (lower.contains('email address') ||
            lower.contains('البريد الالكتروني'))
          return 'email';
        if (lower.contains('area of residence') || lower.contains('مكان السكن'))
          return 'residence';
        if (lower.contains('date of birth') || lower.contains('تاريخ الولادة'))
          return 'birth_date';
        return 'custom';
      }

      for (final sourceSection in sourceSections) {
        for (final raw in (sourceSection['items'] as List? ?? const [])) {
          final item = (raw as Map).cast<String, dynamic>();
          final sourceType = s(item['type']);
          final originalTitle = s(item['title']);
          final isSalary =
              sourceType == 'TEXT' &&
              originalTitle.toLowerCase().contains('expected salary');
          final isCv = sourceType == 'FILE_UPLOAD';
          if (isSalary || isCv) {
            final converted = {
              'id': uuid(),
              'type': mappedType(sourceType),
              'label_en': bilingualText(originalTitle)['en'],
              'label_ar': bilingualText(originalTitle)['ar'],
              'description': s(item['helpText']),
              'required': item['required'] == true,
              'field_key': isSalary ? 'expected_salary' : 'cv',
              'section_id': sectionIds[2],
              if (isCv)
                'source_upload_settings': {
                  'allowed_file_types': 'unrestricted',
                  'max_files': 1,
                  'max_file_size_mb': 10,
                },
            };
            (isSalary ? sharedSalary : sharedCv).add(converted);
            continue;
          }
          final label = bilingualText(originalTitle);
          final question = <String, dynamic>{
            'id': uuid(),
            'type': mappedType(sourceType),
            'label_en': label['en'],
            'label_ar': label['ar'],
            'description': s(item['helpText']),
            'required': item['required'] == true,
            'field_key': fieldKey(originalTitle),
            'section_id': sectionIds[sourceSection['index']],
            if (item['validation'] != null)
              'source_validation': item['validation'],
          };
          final sourceChoices = (item['choices'] as List?) ?? const [];
          if (sourceChoices.isNotEmpty) {
            question['options'] = sourceChoices.map((rawOption) {
              final option = bilingualText(s((rawOption as Map)['value']));
              return {'id': uuid(), 'en': option['en'], 'ar': option['ar']};
            }).toList();
          }
          convertedQuestions.add(question);
        }
      }
      if (sharedSalary.length != 7 || sharedCv.length != 7) {
        throw const FormatException(
          'Salary or CV duplicates differ from the verified source.',
        );
      }
      // These repeated fields have the same required state and file constraints in all seven branches.
      if (sharedSalary.any(
            (q) => q['required'] != sharedSalary.first['required'],
          ) ||
          sharedCv.any((q) => q['required'] != sharedCv.first['required'])) {
        throw const FormatException(
          'Shared field settings differ across source sections.',
        );
      }
      final applicationId = sectionIds[2]!;
      final applicationQuestions = convertedQuestions
          .where((q) => q['section_id'] == applicationId)
          .toList();
      convertedQuestions.removeWhere((q) => q['field_key'] == 'department');
      convertedQuestions.addAll(sharedSalary.take(1));
      convertedQuestions.addAll(sharedCv.take(1));
      final department = applicationQuestions.firstWhere(
        (q) => q['field_key'] == 'department',
      );
      final departmentSource = sourceSections.firstWhere(
        (section) => section['index'] == 2,
      );
      final rawDepartment = ((departmentSource['items'] as List).cast<Record>())
          .firstWhere((item) => item['title'] == sourceItems.first['title']);
      final sourceChoices = (rawDepartment['choices'] as List).cast<Record>();
      final departmentOptions = (department['options'] as List).cast<Record>();
      for (var i = 0; i < sourceChoices.length; i++) {
        final targetName = s(sourceChoices[i]['goToPage']);
        final target = sourceSections.firstWhere(
          (section) => section['title'] == targetName,
        );
        (convertedSections[1]['transitions'] as List).add({
          'question_id': department['id'],
          'equals': departmentOptions[i]['id'],
          'target_section_id': sectionIds[target['index']],
        });
      }
      // Keep all ordinary questions in source order, then place the deduplicated shared fields at the end of the common page.
      final departmentQuestions = convertedQuestions
          .where(
            (q) =>
                q['section_id'] != applicationId &&
                q['field_key'] != 'expected_salary' &&
                q['field_key'] != 'cv',
          )
          .toList();
      final shared = convertedQuestions
          .where(
            (q) =>
                q['field_key'] == 'expected_salary' || q['field_key'] == 'cv',
          )
          .toList();
      convertedQuestions = [
        ...applicationQuestions,
        ...shared,
        ...departmentQuestions,
      ];
      final intro = sourceSections.first;
      final formTitle = bilingualText(s(root['source']?['title']));
      final introDescription = bilingualText(s(intro['helpText']));
      draft = {
        ...draft,
        'id': s(draft['id']).isEmpty ? uuid() : draft['id'],
        'title_en': formTitle['en'],
        'title_ar': formTitle['ar'],
        'description_en': introDescription['en'],
        'description_ar': introDescription['ar'],
        'privacy_en': '',
        'privacy_ar': '',
        'language': 'both',
        'questions': convertedQuestions,
        'sections': convertedSections,
        'branding': {
          'primary_color': '#e91e2b',
          'background_color': '#f5f6f8',
          'font_family': 'default',
        },
      };
      titleEn.text = s(draft['title_en']);
      titleAr.text = s(draft['title_ar']);
      descriptionEn.text = s(draft['description_en']);
      descriptionAr.text = s(draft['description_ar']);
      privacyEn.clear();
      privacyAr.clear();
      selected = convertedQuestions.isEmpty ? -1 : 0;
      localChanges = true;
      changed();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t(
                'Imported ${convertedQuestions.length} questions from 9 verified sections. Save the draft to continue.',
                'تم استيراد ${convertedQuestions.length} سؤالاً من 9 أقسام موثقة. احفظ المسودة للمتابعة.',
              ),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted)
        setState(
          () => error = t('Import failed: ${s(e)}', 'فشل الاستيراد: ${s(e)}'),
        );
    }
  }

  Future<void> leave() async {
    if (saved && !saving) {
      if (mounted) Navigator.of(context).pop(true);
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('Unsaved changes', 'تغييرات غير محفوظة')),
        content: Text(
          t(
            'Save your changes before leaving?',
            'هل تريد حفظ التغييرات قبل المغادرة؟',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, 'keep'),
            child: Text(t('Keep editing', 'متابعة التحرير')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'discard'),
            child: Text(t('Discard changes', 'تجاهل التغييرات')),
          ),
          FilledButton(
            onPressed: saving ? null : () => Navigator.pop(context, 'save'),
            child: Text(t('Save and leave', 'حفظ ومغادرة')),
          ),
        ],
      ),
    );
    if (choice == 'discard' && mounted) {
      Navigator.of(context).pop(false);
      return;
    }
    if (choice == 'save') {
      await saveDraft();
      if (!saved || !mounted) return;
    } else {
      return;
    }
    if (mounted) Navigator.of(context).pop(true);
  }
}
