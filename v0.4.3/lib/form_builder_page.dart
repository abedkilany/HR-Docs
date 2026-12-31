import 'dart:convert';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'app_config.dart';
import 'forms_api.dart';
import 'model.dart';
import 'public_form_page.dart';

class FormBuilderPage extends StatefulWidget {
  const FormBuilderPage({
    super.key,
    required this.api,
    required this.initial,
    required this.ar,
    this.active = false,
    this.hasPublishedVersion = false,
    this.hasUnpublishedChanges = false,
    this.downloadPoster,
  });
  final FormsApi api;
  final Record initial;
  final bool ar;
  final bool active;
  final bool hasPublishedVersion;
  final bool hasUnpublishedChanges;
  final Future<void> Function(Record form, Uri link)? downloadPoster;
  @override
  State<FormBuilderPage> createState() => _FormBuilderPageState();
}

class _FormBuilderPageState extends State<FormBuilderPage> {
  late Record draft;
  late TextEditingController titleEn,
      titleAr,
      descriptionEn,
      descriptionAr,
      privacyEn,
      privacyAr;
  int revision = 0;
  final List<Record> undoHistory = [];
  final List<Record> redoHistory = [];
  bool saving = false, saved = false, mobilePreview = false;
  bool mobileQuestionList = true;
  bool publishing = false;
  bool uploadingImage = false;
  final Map<String, String> imageInputErrors = {};
  final Map<String, TextEditingController> imageControllers = {};
  late bool activeNow, hasPublishedNow;
  bool localChanges = false, republished = false;
  String error = '';
  int selected = 0, previewSection = 0;
  int activeTab = 0;
  String selectedSection = '__all__';
  String sectionSearch = '';
  final List<int> previewHistory = [];
  bool get ar => widget.ar;
  bool validImageUrl(String value) {
    if (value.isEmpty) return true;
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.hasScheme &&
        uri.scheme == 'https' &&
        uri.userInfo.isEmpty;
  }

  void removeInvalidImageUrls(Record value) {
    for (final key in ['image_url', 'logo_url']) {
      final url = s(value[key]).trim();
      if (url.isNotEmpty && !validImageUrl(url)) value.remove(key);
    }
    for (final item in value.values) {
      if (item is Map) removeInvalidImageUrls(item.cast<String, dynamic>());
      if (item is List) {
        for (final child in item) {
          if (child is Map)
            removeInvalidImageUrls(child.cast<String, dynamic>());
        }
      }
    }
  }

  void normalizeQuestionDrafts(Record value) {
    final items = value['questions'];
    if (items is! List) return;
    for (final item in items) {
      if (item is! Map) continue;
      final question = item.cast<String, dynamic>();
      for (final key in ['label_en', 'label_ar', 'description']) {
        question[key] = s(question[key]);
      }
      if (question['required'] is! bool) question['required'] = true;
      if ([
            'choice',
            'multi_choice',
            'select',
            'yes_no',
          ].contains(question['type']) &&
          question['options'] == null) {
        question['options'] = <Record>[];
      }
    }
  }

  String friendlySaveError(Object value) {
    final raw = s(
      value,
    ).replaceFirst(RegExp(r'^(Bad state|Exception):\s*'), '');
    final code = raw.split(':').first;
    return switch (code) {
      'INVALID_QUESTION' => t(
        'A question has invalid data. Check its type, title, and required setting.',
        'يوجد سؤال ببيانات غير صالحة. تحقق من نوعه وعنوانه وحالة الإلزام.',
      ),
      'INVALID_OPTIONS' => t(
        'One or more answer options need attention. Add valid options before publishing.',
        'تحتاج خيارات أحد الأسئلة إلى مراجعة. أضف خيارات صالحة قبل النشر.',
      ),
      'INVALID_FORM' => t(
        'A form setting is invalid. Check the form language and image links.',
        'يوجد إعداد غير صالح في النموذج. تحقق من اللغة وروابط الصور.',
      ),
      _ => raw,
    };
  }

  String t(String en, String ar) => this.ar ? ar : en;
  List<Record> get questions => (draft['questions'] as List).cast<Record>();
  List<Record> get sections =>
      ((draft['sections'] as List?) ?? const []).cast<Record>();
  List<Record> get visibleQuestions {
    final filtered = questions.where((q) {
      final inSection =
          selectedSection == '__all__' ||
          (selectedSection == '__shared__'
              ? (q['section_id'] == null || s(q['section_id']).isEmpty)
              : selectedSection == '__final__'
              ? (['attachment', 'attachments', 'file'].contains(s(q['type'])) ||
                    s(q['field_key']) == 'expected_salary')
              : s(q['section_id']) == selectedSection);
      final text = '${s(q['label_en'])} ${s(q['label_ar'])}'.toLowerCase();
      return inSection && text.contains(sectionSearch.toLowerCase());
    }).toList();
    return filtered;
  }

  String sectionTitle(Record section) =>
      s(section[ar ? 'title_ar' : 'title_en']);
  int sectionCount(String id) => id == '__shared__'
      ? questions
            .where((q) => q['section_id'] == null || s(q['section_id']).isEmpty)
            .length
      : questions.where((q) => s(q['section_id']) == id).length;
  int indexOfQuestion(Record q) =>
      questions.indexWhere((item) => item['id'] == q['id']);
  bool get sectionEditing => sections.isNotEmpty;
  Record? get current =>
      selected >= 0 && selected < questions.length ? questions[selected] : null;

  @override
  void initState() {
    super.initState();
    activeNow = widget.active;
    hasPublishedNow = widget.hasPublishedVersion;
    saved = true;
    draft = copyRecord(widget.initial);
    draft.putIfAbsent('language', () => 'both');
    draft.putIfAbsent('description_en', () => '');
    draft.putIfAbsent('description_ar', () => '');
    draft.putIfAbsent('privacy_en', () => '');
    draft.putIfAbsent('privacy_ar', () => '');
    draft.putIfAbsent('sections', () => <Record>[]);
    // Keep recruitment forms on the Ali Baba brand identity by default.
    draft['branding'] = <String, dynamic>{
      'primary_color': '#E71E24',
      'background_color': '#F4F5F7',
      'font_family': 'default',
    };
    if (sections.isNotEmpty) {
      final shared = questions.where(
        (question) =>
            question['section_id'] == null || s(question['section_id']).isEmpty,
      );
      selectedSection = shared.isNotEmpty
          ? '__shared__'
          : s(sections.first['id']);
      final firstVisible = visibleQuestions;
      selected = firstVisible.isEmpty
          ? -1
          : indexOfQuestion(firstVisible.first);
    }
    undoHistory.add(copyRecord(draft));
    titleEn = TextEditingController(text: s(draft['title_en']));
    titleAr = TextEditingController(text: s(draft['title_ar']));
    descriptionEn = TextEditingController(text: s(draft['description_en']));
    descriptionAr = TextEditingController(text: s(draft['description_ar']));
    privacyEn = TextEditingController(text: s(draft['privacy_en']));
    privacyAr = TextEditingController(text: s(draft['privacy_ar']));
  }

  @override
  void dispose() {
    titleEn.dispose();
    titleAr.dispose();
    descriptionEn.dispose();
    descriptionAr.dispose();
    privacyEn.dispose();
    privacyAr.dispose();
    for (final controller in imageControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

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

  Future<void> publishOrResume() async {
    if (!saved) {
      setState(
        () => error = t(
          'Save the draft manually before publishing.',
          'احفظ المسودة يدوياً قبل النشر.',
        ),
      );
      return;
    }
    setState(() {
      publishing = true;
      error = '';
    });
    try {
      if (hasPublishedNow &&
          !localChanges &&
          (!widget.hasUnpublishedChanges || republished)) {
        await widget.api.post('staff/forms/${draft['id']}/activation', {
          'active': true,
        });
      } else {
        await widget.api.post('staff/forms/${draft['id']}/publish', {
          'active': true,
        });
      }
      if (mounted)
        setState(() {
          saved = true;
          activeNow = true;
          hasPublishedNow = true;
          localChanges = false;
          republished = true;
        });
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t(
                'The form is now accepting applications.',
                'النموذج يستقبل الطلبات الآن.',
              ),
            ),
          ),
        );
    } catch (e) {
      if (mounted) setState(() => error = friendlySaveError(e));
    } finally {
      if (mounted) setState(() => publishing = false);
    }
  }

  Uri get publicFormLink =>
      (recruitmentFormsPublicOrigin.isNotEmpty
              ? Uri.parse(recruitmentFormsPublicOrigin)
              : Uri.base)
          .replace(
            queryParameters: {
              ...Uri.base.queryParameters,
              'apply': s(draft['id']),
            },
          );

  Future<void> showSharing() async {
    if (!hasPublishedNow) {
      setState(
        () => error = t(
          'Save and publish the form before sharing its link.',
          'احفظ النموذج وانشره قبل مشاركة رابطه.',
        ),
      );
      return;
    }
    final link = publicFormLink;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('Share recruitment form', 'مشاركة نموذج التوظيف')),
        content: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              QrImageView(
                data: link.toString(),
                version: QrVersions.auto,
                size: 210,
              ),
              const SizedBox(height: 10),
              SelectableText(link.toString(), textAlign: TextAlign.center),
            ],
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: link.toString()));
              if (dialogContext.mounted) Navigator.pop(dialogContext);
            },
            icon: const Icon(Icons.copy_outlined),
            label: Text(t('Copy link', 'نسخ الرابط')),
          ),
          if (widget.downloadPoster != null)
            TextButton.icon(
              onPressed: () => widget.downloadPoster!(draft, link),
              icon: const Icon(Icons.download_outlined),
              label: Text(t('Download PDF', 'تنزيل PDF')),
            ),
          TextButton.icon(
            onPressed: () => launchUrl(
              Uri.https('wa.me', '/', {
                'text': '${s(draft['title_en'])}\\n$link',
              }),
              mode: LaunchMode.externalApplication,
            ),
            icon: const Icon(Icons.share_outlined),
            label: Text(t('Share', 'مشاركة')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(t('Close', 'إغلاق')),
          ),
        ],
      ),
    );
  }

  Future<void> showVersions() async {
    if (!hasPublishedNow) {
      setState(
        () => error = t(
          'This form has no published versions yet.',
          'لا توجد إصدارات منشورة لهذا النموذج بعد.',
        ),
      );
      return;
    }
    try {
      final response = await widget.api.get(
        'staff/forms/${draft['id']}/versions',
      );
      final items = ((response['items'] as List?) ?? const []).cast<Record>();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(t('Published versions', 'الإصدارات المنشورة')),
          content: SizedBox(
            width: 480,
            height: 380,
            child: items.isEmpty
                ? Text(t('No published versions.', 'لا توجد إصدارات منشورة.'))
                : ListView(
                    children: [
                      for (final item in items)
                        ListTile(
                          leading: Icon(
                            item['active'] == true
                                ? Icons.public
                                : Icons.history,
                          ),
                          title: Text(
                            '${s(item['published_at']).split('T').first} · ${item['active'] == true ? t('Current', 'الحالي') : t('Previous', 'سابق')}',
                          ),
                          subtitle: SelectableText(s(item['version_id'])),
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(t('Close', 'إغلاق')),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) setState(() => error = friendlySaveError(e));
    }
  }

  Widget formInformationTab() => Align(
    alignment: Alignment.topCenter,
    child: ListView(
      padding: const EdgeInsets.all(22),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  t('Form information', 'معلومات النموذج'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 14),
                if (draft['language'] != 'ar')
                  field(
                    t('Form title in English', 'عنوان النموذج بالإنجليزية'),
                    titleEn,
                    onChanged: (v) => draft['title_en'] = v,
                  ),
                if (draft['language'] != 'en')
                  field(
                    t('Form title in Arabic', 'عنوان النموذج بالعربية'),
                    titleAr,
                    onChanged: (v) => draft['title_ar'] = v,
                  ),
                imageUrlField(
                  draft,
                  'image_url',
                  t('Header image', 'صورة رأس النموذج'),
                ),
                if (draft['language'] != 'ar')
                  field(
                    t('Introduction in English', 'المقدمة بالإنجليزية'),
                    descriptionEn,
                    lines: 3,
                    onChanged: (v) => draft['description_en'] = v,
                  ),
                if (draft['language'] != 'en')
                  field(
                    t('Introduction in Arabic', 'المقدمة بالعربية'),
                    descriptionAr,
                    lines: 3,
                    onChanged: (v) => draft['description_ar'] = v,
                  ),
                if (draft['language'] != 'ar')
                  field(
                    t(
                      'Privacy notice in English',
                      'إشعار الخصوصية بالإنجليزية',
                    ),
                    privacyEn,
                    lines: 4,
                    onChanged: (v) => draft['privacy_en'] = v,
                  ),
                if (draft['language'] != 'en')
                  field(
                    t('Privacy notice in Arabic', 'إشعار الخصوصية بالعربية'),
                    privacyAr,
                    lines: 4,
                    onChanged: (v) => draft['privacy_ar'] = v,
                  ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    t('Application deadline', 'آخر موعد لاستقبال الطلبات'),
                  ),
                  subtitle: Text(
                    s(draft['expires_at']).isEmpty
                        ? t('No deadline', 'بدون موعد نهائي')
                        : s(draft['expires_at']).split('T').first,
                  ),
                  trailing: IconButton(
                    tooltip: t('Set deadline', 'تحديد الموعد'),
                    icon: const Icon(Icons.event_outlined),
                    onPressed: () async {
                      final today = DateTime.now();
                      final initial =
                          DateTime.tryParse(s(draft['expires_at'])) ?? today;
                      final value = await showDatePicker(
                        context: context,
                        initialDate: initial.isBefore(today) ? today : initial,
                        firstDate: DateTime(today.year, today.month, today.day),
                        lastDate: DateTime(today.year + 5),
                      );
                      if (value != null)
                        setState(() {
                          draft['expires_at'] =
                              '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}T23:59:59.000Z';
                          changed();
                        });
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  Widget publishAndShareTab() => Align(
    alignment: Alignment.topCenter,
    child: ListView(
      padding: const EdgeInsets.all(22),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  t('Form status', 'حالة النموذج'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 12),
                Text(
                  activeNow
                      ? (localChanges
                            ? t(
                                'Published · unpublished edits',
                                'منشور · توجد تعديلات غير منشورة',
                              )
                            : t(
                                'Published and accepting applications',
                                'منشور ويستقبل الطلبات',
                              ))
                      : (hasPublishedNow
                            ? t('Stopped', 'متوقف')
                            : t('Draft', 'مسودة')),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: saving ? null : saveDraft,
                      icon: const Icon(Icons.save_outlined),
                      label: Text(
                        saving
                            ? t('Saving…', 'جارٍ الحفظ…')
                            : t('Save draft', 'حفظ المسودة'),
                      ),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: !saved || saving || publishing
                          ? null
                          : publishOrResume,
                      icon: Icon(
                        activeNow ? Icons.refresh : Icons.publish_outlined,
                      ),
                      label: Text(
                        activeNow && !localChanges
                            ? t('Resume receiving', 'استئناف الاستقبال')
                            : (hasPublishedNow
                                  ? t('Republish', 'إعادة النشر')
                                  : t('Publish', 'نشر')),
                      ),
                    ),
                    if (activeNow)
                      OutlinedButton.icon(
                        onPressed: publishing
                            ? null
                            : () async {
                                setState(() => publishing = true);
                                try {
                                  await widget.api.post(
                                    'staff/forms/${draft['id']}/activation',
                                    {'active': false},
                                  );
                                  if (mounted)
                                    setState(() => activeNow = false);
                                } catch (e) {
                                  if (mounted)
                                    setState(
                                      () => error = friendlySaveError(e),
                                    );
                                } finally {
                                  if (mounted)
                                    setState(() => publishing = false);
                                }
                              },
                        icon: const Icon(Icons.pause_circle_outline),
                        label: Text(t('Stop receiving', 'إيقاف الاستقبال')),
                      ),
                    OutlinedButton.icon(
                      onPressed: showSharing,
                      icon: const Icon(Icons.qr_code_2),
                      label: Text(t('Share and QR', 'مشاركة وQR')),
                    ),
                    OutlinedButton.icon(
                      onPressed: showVersions,
                      icon: const Icon(Icons.history),
                      label: Text(t('Versions', 'الإصدارات')),
                    ),
                  ],
                ),
                if (!saved)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      t(
                        'Unsaved edits. Save manually before publishing.',
                        'تعديلات غير محفوظة. احفظها يدوياً قبل النشر.',
                      ),
                      style: const TextStyle(color: Color(0xffbd1520)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  Record newQuestion() => {
    'id': uuid(),
    'type': 'text',
    'label_en': '',
    'label_ar': '',
    'description': '',
    'required': true,
    'field_key': 'custom',
    if (selectedSection != '__all__' &&
        selectedSection != '__shared__' &&
        sections.any((section) => s(section['id']) == selectedSection))
      'section_id': selectedSection,
  };

  void addQuestion() {
    setState(() {
      final question = newQuestion();
      questions.add(question);
      selected = questions.length - 1;
      if (MediaQuery.sizeOf(context).width < 760) mobileQuestionList = false;
    });
    changed();
  }

  void addMappedQuestion(String key) {
    setState(() {
      questions.add(newQuestion());
      selected = questions.length - 1;
      if (MediaQuery.sizeOf(context).width < 760) mobileQuestionList = false;
    });
    applyFieldLibrary(current!, key);
  }

  void duplicateQuestion(int index) {
    final copy = copyRecord(questions[index]);
    copy['id'] = uuid();
    if (s(copy['field_key']).isNotEmpty && copy['field_key'] != 'custom') {
      copy['field_key'] = 'custom';
    }
    copy['options'] = ((copy['options'] as List?) ?? const []).map((o) {
      final item = Map<String, dynamic>.from(o as Map);
      item['id'] = uuid();
      return item;
    }).toList();
    if (copy['condition'] is Map) {
      final condition = Map<String, dynamic>.from(copy['condition']);
      condition.remove('question_id');
      copy.remove('condition');
    }
    setState(() {
      questions.insert(index + 1, copy);
      selected = index + 1;
    });
    changed();
  }

  void removeQuestion(int index) {
    final removed = questions[index];
    setState(() {
      questions.removeAt(index);
      for (final section in sections) {
        ((section['transitions'] as List?) ?? <Record>[]).removeWhere(
          (rule) => rule['question_id'] == removed['id'],
        );
      }
      selected = questions.isEmpty
          ? -1
          : (index >= questions.length ? questions.length - 1 : index);
      for (final item in questions) {
        if (item['condition'] is Map &&
            item['condition']['question_id'] == removed['id'])
          item.remove('condition');
        ((item['conditions'] as List?) ?? <Record>[]).removeWhere(
          (rule) => rule['question_id'] == removed['id'],
        );
      }
    });
    changed();
  }

  void setField(Record target, String key, dynamic value) {
    target[key] = value;
    changed();
  }

  void applyFieldLibrary(Record q, String key) {
    const labels = <String, List<String>>{
      'full_name': ['Full name', 'الاسم الكامل'],
      'arabic_name': ['Name in Arabic', 'الاسم بالعربية'],
      'birth_date': ['Date of birth', 'تاريخ الميلاد'],
      'position': ['Position requested', 'الوظيفة المطلوبة'],
      'education': ['Education level', 'المستوى التعليمي'],
      'department': ['Department', 'القسم'],
      'phone': ['Phone number', 'رقم الهاتف'],
      'email': ['Email address', 'البريد الإلكتروني'],
      'residence': ['Residence', 'مكان السكن'],
      'experience': ['Relevant experience', 'الخبرة'],
      'employment_status': ['Employment status', 'الوضع الوظيفي'],
      'expected_salary': ['Expected salary', 'الراتب المتوقع'],
      'cv': ['Resume / CV', 'السيرة الذاتية'],
      'documents': ['Supporting documents', 'المستندات الداعمة'],
    };
    const types = <String, String>{
      'full_name': 'text',
      'arabic_name': 'text',
      'birth_date': 'date',
      'position': 'text',
      'education': 'select',
      'department': 'select',
      'phone': 'phone',
      'email': 'email',
      'residence': 'text',
      'experience': 'long_text',
      'employment_status': 'select',
      'expected_salary': 'number',
      'cv': 'attachment',
      'documents': 'attachments',
    };
    q['field_key'] = key;
    if (key != 'custom') {
      final text = labels[key]!;
      if (s(q['label_en']).trim().isEmpty) q['label_en'] = text[0];
      if (s(q['label_ar']).trim().isEmpty) q['label_ar'] = text[1];
      final type = types[key]!;
      if (q['type'] != type) {
        q['type'] = type;
        if (!['choice', 'multi_choice', 'select', 'yes_no'].contains(type))
          removeInvalidConditions(s(q['id']));
      }
      if (key == 'department') {
        q['options'] = [
          for (final entry in departments.entries)
            {'id': uuid(), 'en': entry.value[0], 'ar': entry.value[1]},
        ];
        removeInvalidConditions(
          s(q['id']),
          validOptions: (q['options'] as List)
              .map((item) => s(item['id']))
              .toSet(),
        );
      } else if (key == 'employment_status') {
        q['options'] = [
          {'id': uuid(), 'en': 'Employed', 'ar': 'يعمل حاليا'},
          {'id': uuid(), 'en': 'Unemployed', 'ar': 'لا يعمل حاليا'},
          {'id': uuid(), 'en': 'Student', 'ar': 'طالب'},
        ];
        removeInvalidConditions(
          s(q['id']),
          validOptions: (q['options'] as List)
              .map((item) => s(item['id']))
              .toSet(),
        );
      } else if (type == 'select' && q['options'] == null)
        q['options'] = <Record>[];
      else if (type != 'select')
        q.remove('options');
    }
    changed();
  }

  void removeInvalidConditions(String sourceId, {Set<String>? validOptions}) {
    for (final section in sections) {
      ((section['transitions'] as List?) ?? <Record>[]).removeWhere(
        (rule) =>
            rule['question_id'] == sourceId &&
            (validOptions == null || !validOptions.contains(s(rule['equals']))),
      );
    }
    for (final child in questions) {
      final condition = child['condition'];
      if (condition is Map &&
          condition['question_id'] == sourceId &&
          (validOptions == null ||
              !validOptions.contains(s(condition['equals']))))
        child.remove('condition');
      final rules = (child['conditions'] as List?) ?? <Record>[];
      rules.removeWhere(
        (rule) =>
            rule['question_id'] == sourceId &&
            (validOptions == null || !validOptions.contains(s(rule['equals']))),
      );
    }
  }

  void addSection() {
    final section = <String, dynamic>{
      'id': uuid(),
      'title_en': 'New section',
      'title_ar': 'قسم جديد',
      'description_en': '',
      'description_ar': '',
    };
    setState(() {
      sections.add(section);
      draft['sections'] = sections;
    });
    changed();
  }

  Record? get jobSelector => questions.cast<Record?>().firstWhere(
    (question) =>
        question != null &&
        ['department', 'position'].contains(s(question['field_key'])) &&
        ['choice', 'select'].contains(s(question['type'])),
    orElse: () => null,
  );

  Future<void> addJob() async {
    final selector = jobSelector;
    if (selector == null) {
      setState(
        () => error = t(
          'Add a single-choice Department or Position question before adding jobs.',
          'أضف سؤال اختيار واحد للقسم أو الوظيفة قبل إضافة الوظائف.',
        ),
      );
      return;
    }
    final names = await showDialog<Record>(
      context: context,
      builder: (dialogContext) {
        final en = TextEditingController();
        final arTitle = TextEditingController();
        return AlertDialog(
          title: Text(t('Add job', 'إضافة وظيفة')),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (draft['language'] != 'ar')
                  TextField(
                    controller: en,
                    decoration: InputDecoration(
                      labelText: t(
                        'Job name in English',
                        'اسم الوظيفة بالإنجليزية',
                      ),
                    ),
                  ),
                if (draft['language'] != 'en')
                  TextField(
                    controller: arTitle,
                    decoration: InputDecoration(
                      labelText: t(
                        'Job name in Arabic',
                        'اسم الوظيفة بالعربية',
                      ),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(t('Cancel', 'إلغاء')),
            ),
            FilledButton(
              onPressed: () {
                final english = en.text.trim(), arabic = arTitle.text.trim();
                if ((draft['language'] != 'ar' && english.isEmpty) ||
                    (draft['language'] != 'en' && arabic.isEmpty))
                  return;
                Navigator.pop(dialogContext, {
                  'en': english.isEmpty ? arabic : english,
                  'ar': arabic.isEmpty ? english : arabic,
                });
              },
              child: Text(t('Add job', 'إضافة وظيفة')),
            ),
          ],
        );
      },
    );
    if (names == null || !mounted) return;
    final english = s(names['en']), arabic = s(names['ar']);
    final options = ((selector['options'] as List?) ?? <Record>[])
        .cast<Record>();
    if (options.any(
      (option) =>
          s(option['en']).toLowerCase() == english.toLowerCase() ||
          s(option['ar']) == arabic,
    )) {
      setState(
        () => error = t(
          'This job already exists in the selector.',
          'هذه الوظيفة موجودة بالفعل في قائمة الاختيار.',
        ),
      );
      return;
    }
    final sectionId = uuid();
    final optionId = uuid();
    final sourceSectionId = s(selector['section_id']).isEmpty
        ? (sections.isEmpty ? '' : s(sections.first['id']))
        : s(selector['section_id']);
    final sourceIndex = sections.indexWhere(
      (section) => s(section['id']) == sourceSectionId,
    );
    if (sourceIndex < 0) {
      setState(
        () => error = t(
          'The job selector is not attached to a section. Add its section in advanced settings first.',
          'سؤال اختيار الوظيفة غير مرتبط بقسم. أضف قسمه من الإعدادات المتقدمة أولاً.',
        ),
      );
      return;
    }
    final source = sections[sourceIndex];
    final sourceRoutes = ((source['transitions'] as List?) ?? <Record>[])
        .cast<Record>();
    final routedJobSections = sourceRoutes
        .where((route) => route['question_id'] == selector['id'])
        .map((route) => s(route['target_section_id']))
        .toSet();
    final commonCandidates = sections
        .asMap()
        .entries
        .where(
          (entry) =>
              entry.key > sourceIndex &&
              !routedJobSections.contains(s(entry.value['id'])),
        )
        .toList();
    final commonTarget = commonCandidates.isEmpty
        ? null
        : commonCandidates.firstWhere(
            (entry) => entry.value['terminal'] == true,
            orElse: () => commonCandidates.last,
          );
    final insertAt = commonTarget?.key ?? sections.length;
    final jobSection = <String, dynamic>{
      'id': sectionId,
      'title_en': english,
      'title_ar': arabic,
      'description_en': '',
      'description_ar': '',
      'transitions': <Record>[
        if (commonTarget != null)
          {
            'question_id': selector['id'],
            'equals': optionId,
            'target_section_id': commonTarget.value['id'],
          },
      ],
      if (commonTarget == null) 'terminal': true,
    };
    setState(() {
      options.add({'id': optionId, 'en': english, 'ar': arabic});
      selector['options'] = options;
      sourceRoutes.add({
        'question_id': selector['id'],
        'equals': optionId,
        'target_section_id': sectionId,
      });
      source['transitions'] = sourceRoutes;
      sections.insert(insertAt, jobSection);
      draft['sections'] = sections;
      draft['questions'] = questions;
      selectedSection = sectionId;
      selected = -1;
    });
    changed();
  }

  Future<void> renameJob(int sectionIndex) async {
    final section = sections[sectionIndex];
    final en = TextEditingController(text: s(section['title_en']));
    final arTitle = TextEditingController(text: s(section['title_ar']));
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('Rename job', 'تعديل اسم الوظيفة')),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (draft['language'] != 'ar')
                TextField(
                  controller: en,
                  decoration: InputDecoration(
                    labelText: t(
                      'Job name in English',
                      'اسم الوظيفة بالإنجليزية',
                    ),
                  ),
                ),
              if (draft['language'] != 'en')
                TextField(
                  controller: arTitle,
                  decoration: InputDecoration(
                    labelText: t('Job name in Arabic', 'اسم الوظيفة بالعربية'),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(t('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(t('Save', 'حفظ')),
          ),
        ],
      ),
    );
    if (result != true) return;
    final selector = jobSelector;
    final roleRoutes = sections
        .asMap()
        .entries
        .expand(
          (entry) =>
              (((entry.value['transitions'] as List?) ?? const [])
                      .cast<Record>())
                  .map((route) => (source: entry.value, route: route)),
        )
        .where(
          (item) =>
              item.route['target_section_id'] == section['id'] &&
              item.route['question_id'] == selector?['id'],
        )
        .toList();
    setState(() {
      section['title_en'] = en.text.trim().isEmpty
          ? arTitle.text.trim()
          : en.text.trim();
      section['title_ar'] = arTitle.text.trim().isEmpty
          ? en.text.trim()
          : arTitle.text.trim();
      if (selector != null) {
        final optionId = roleRoutes.isEmpty
            ? ''
            : s(roleRoutes.first.route['equals']);
        final option = ((selector['options'] as List?) ?? const [])
            .cast<Record>()
            .where((item) => s(item['id']) == optionId)
            .firstOrNull;
        if (option != null) {
          option['en'] = section['title_en'];
          option['ar'] = section['title_ar'];
        }
      }
    });
    changed();
  }

  void duplicateSection(int index) {
    final source = sections[index];
    final newSectionId = uuid();
    final originals = questions
        .where(
          (q) =>
              q['section_id'] == source['id'] ||
              (index == 0 && q['section_id'] == null),
        )
        .toList();
    final questionIds = {for (final q in originals) q['id']: uuid()};
    final optionIds = <String, String>{};
    for (final q in originals) {
      for (final option in (q['options'] as List?) ?? const []) {
        optionIds[s(option['id'])] = uuid();
      }
    }
    final duplicate = copyRecord(source)..['id'] = newSectionId;
    duplicate['title_en'] = '${s(source['title_en'])} (Copy)';
    duplicate['title_ar'] = '${s(source['title_ar'])} (نسخة)';
    duplicate['transitions'] = [
      for (final route in (source['transitions'] as List?) ?? const [])
        {
          ...Map<String, dynamic>.from(route as Map),
          'question_id':
              questionIds[route['question_id']] ?? route['question_id'],
          'equals': optionIds[s(route['equals'])] ?? route['equals'],
        },
    ];
    final clonedQuestions = originals.map((question) {
      final copy = copyRecord(question);
      copy['id'] = questionIds[question['id']];
      copy['section_id'] = newSectionId;
      if (copy['field_key'] != null && copy['field_key'] != 'custom')
        copy['field_key'] = 'custom';
      copy['options'] = [
        for (final option in (question['options'] as List?) ?? const [])
          {
            ...Map<String, dynamic>.from(option as Map),
            'id': optionIds[s(option['id'])],
          },
      ];
      if (copy['condition'] is Map) {
        final rule = Map<String, dynamic>.from(copy['condition'] as Map);
        rule['question_id'] =
            questionIds[rule['question_id']] ?? rule['question_id'];
        rule['equals'] = optionIds[s(rule['equals'])] ?? rule['equals'];
        copy['condition'] = rule;
      }
      if (copy['conditions'] is List) {
        copy['conditions'] = (copy['conditions'] as List).map((raw) {
          final rule = Map<String, dynamic>.from(raw as Map);
          rule['question_id'] =
              questionIds[rule['question_id']] ?? rule['question_id'];
          rule['equals'] = optionIds[s(rule['equals'])] ?? rule['equals'];
          return rule;
        }).toList();
      }
      return copy;
    }).toList();
    setState(() {
      sections.insert(index + 1, duplicate);
      if (clonedQuestions.isNotEmpty) {
        final lastOriginal = questions.lastIndexWhere(
          (q) =>
              q['section_id'] == source['id'] ||
              (index == 0 && q['section_id'] == null),
        );
        questions.insertAll(lastOriginal + 1, clonedQuestions);
      }
      draft['sections'] = sections;
      draft['questions'] = questions;
    });
    changed();
  }

  void removeSection(int index) {
    final id = sections[index]['id'];
    setState(() {
      sections.removeAt(index);
      for (final section in sections) {
        ((section['transitions'] as List?) ?? <Record>[]).removeWhere(
          (rule) => rule['target_section_id'] == id,
        );
      }
      for (final q in questions)
        if (q['section_id'] == id) q.remove('section_id');
      draft['sections'] = sections;
    });
    changed();
  }

  Future<void> duplicateJob(int index) async {
    final section = sections[index];
    final selector = jobSelector;
    final incoming = sections
        .asMap()
        .entries
        .expand(
          (entry) =>
              (((entry.value['transitions'] as List?) ?? const [])
                      .cast<Record>())
                  .where(
                    (route) =>
                        route['target_section_id'] == section['id'] &&
                        route['question_id'] == selector?['id'],
                  )
                  .map((route) => (source: entry.value, route: route)),
        )
        .firstOrNull;
    if (selector == null || incoming == null) {
      duplicateSection(index);
      return;
    }
    final originalOption = ((selector['options'] as List?) ?? const [])
        .cast<Record>()
        .where((option) => option['id'] == incoming.route['equals'])
        .firstOrNull;
    duplicateSection(index);
    final duplicate = sections[index + 1];
    final newOptionId = uuid();
    final suffix = t(' (Copy)', ' (نسخة)');
    setState(() {
      final options = ((selector['options'] as List?) ?? <Record>[])
          .cast<Record>();
      options.add({
        'id': newOptionId,
        'en':
            '${s(originalOption?['en']).isEmpty ? s(section['title_en']) : s(originalOption?['en'])}$suffix',
        'ar':
            '${s(originalOption?['ar']).isEmpty ? s(section['title_ar']) : s(originalOption?['ar'])}$suffix',
      });
      selector['options'] = options;
      final routes = ((incoming.source['transitions'] as List?) ?? <Record>[])
          .cast<Record>();
      routes.add({
        'question_id': selector['id'],
        'equals': newOptionId,
        'target_section_id': duplicate['id'],
      });
      incoming.source['transitions'] = routes;
      duplicate['title_en'] = '${s(section['title_en'])} (Copy)';
      duplicate['title_ar'] = '${s(section['title_ar'])} (نسخة)';
      draft['questions'] = questions;
      draft['sections'] = sections;
    });
    changed();
  }

  Future<void> removeJob(int index) async {
    final section = sections[index];
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('Remove this job?', 'حذف هذه الوظيفة؟')),
        content: Text(
          t(
            'This removes the job and its routes from the unsaved draft. Existing applications and published versions remain unchanged.',
            'سيحذف هذا الخيار الوظيفة ومساراتها من المسودة غير المحفوظة. الطلبات الحالية والإصدارات المنشورة لن تتغير.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(t('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(t('Remove job', 'حذف الوظيفة')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final selector = jobSelector;
    if (selector != null) {
      final incoming = sections
          .asMap()
          .entries
          .expand(
            (entry) =>
                (((entry.value['transitions'] as List?) ?? const [])
                        .cast<Record>())
                    .where(
                      (route) =>
                          route['target_section_id'] == section['id'] &&
                          route['question_id'] == selector['id'],
                    )
                    .map((route) => (source: entry.value, route: route)),
          )
          .toList();
      setState(() {
        for (final item in incoming) {
          ((item.source['transitions'] as List?) ?? <Record>[]).remove(
            item.route,
          );
          ((selector['options'] as List?) ?? <Record>[]).removeWhere(
            (option) => option['id'] == item.route['equals'],
          );
        }
      });
    }
    removeSection(index);
  }

  Future<void> moveSection(int index, int delta) async {
    final destination = index + delta;
    if (destination < 0 || destination >= sections.length) return;
    final reordered = List<Record>.of(sections);
    final moving = reordered.removeAt(index);
    reordered.insert(destination, moving);
    final nextOrder = {
      for (var i = 0; i < reordered.length; i++) reordered[i]['id']: i,
    };
    var invalidRoutes = 0;
    for (var i = 0; i < reordered.length; i++) {
      for (final route in (reordered[i]['transitions'] as List?) ?? const []) {
        if ((nextOrder[route['target_section_id']] ?? -1) <= i) invalidRoutes++;
      }
    }
    if (invalidRoutes > 0) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            t(
              'Some routes cannot follow the new order',
              'بعض المسارات لا تتوافق مع الترتيب الجديد',
            ),
          ),
          content: Text(
            t(
              '$invalidRoutes conditional route(s) would point backwards. Continue and remove those routes?',
              'سيشير $invalidRoutes من المسارات الشرطية إلى قسم سابق. هل تريد المتابعة وحذف هذه المسارات؟',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(t('Cancel', 'إلغاء')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(t('Continue', 'متابعة')),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    setState(() {
      sections
        ..clear()
        ..addAll(reordered);
      for (var i = 0; i < sections.length; i++) {
        ((sections[i]['transitions'] as List?) ?? <Record>[]).removeWhere(
          (rule) => (nextOrder[rule['target_section_id']] ?? -1) <= i,
        );
      }
      draft['sections'] = sections;
    });
    changed();
  }

  List<Record> routeQuestions(int sectionIndex) => questions.where((q) {
    final inSection =
        q['section_id'] == sections[sectionIndex]['id'] ||
        (sectionIndex == 0 && q['section_id'] == null);
    return inSection &&
        ['choice', 'multi_choice', 'select', 'yes_no'].contains(q['type']) &&
        ((q['options'] as List?)?.isNotEmpty ?? false);
  }).toList();

  Widget transitionEditor(int sectionIndex) {
    final section = sections[sectionIndex];
    final routes = (section['transitions'] as List?) ?? <Record>[];
    final candidates = routeQuestions(sectionIndex);
    final targets = sections.skip(sectionIndex + 1).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          t(
            'Continue to a section based on an answer',
            'توجيه إلى قسم حسب الإجابة',
          ),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        for (var r = 0; r < routes.length; r++) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 190,
                child: DropdownButtonFormField<String>(
                  key: ValueKey(
                    'route-q-${section['id']}-$r-${routes[r]['question_id']}',
                  ),
                  initialValue:
                      candidates.any((q) => q['id'] == routes[r]['question_id'])
                      ? s(routes[r]['question_id'])
                      : null,
                  decoration: InputDecoration(
                    labelText: t('Question', 'السؤال'),
                  ),
                  items: [
                    for (final q in candidates)
                      DropdownMenuItem(
                        value: s(q['id']),
                        child: Text(
                          s(q[ar ? 'label_ar' : 'label_en']),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    final q = candidates.firstWhere(
                      (item) => item['id'] == value,
                    );
                    setState(() {
                      routes[r]['question_id'] = value;
                      routes[r]['equals'] =
                          ((q['options'] as List).first as Map)['id'];
                    });
                    changed();
                  },
                ),
              ),
              SizedBox(
                width: 170,
                child: DropdownButtonFormField<String>(
                  key: ValueKey(
                    'route-option-${section['id']}-$r-${routes[r]['question_id']}-${routes[r]['equals']}',
                  ),
                  initialValue:
                      (candidates
                                      .where(
                                        (q) =>
                                            q['id'] == routes[r]['question_id'],
                                      )
                                      .firstOrNull?['options']
                                  as List?)
                              ?.any((o) => o['id'] == routes[r]['equals']) ==
                          true
                      ? s(routes[r]['equals'])
                      : null,
                  decoration: InputDecoration(
                    labelText: t('Answer', 'الإجابة'),
                  ),
                  items: [
                    for (final q in candidates.where(
                      (q) => q['id'] == routes[r]['question_id'],
                    ))
                      for (final o in (q['options'] as List).cast<Record>())
                        DropdownMenuItem(
                          value: s(o['id']),
                          child: Text(
                            s(o[ar ? 'ar' : 'en']),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => routes[r]['equals'] = value);
                      changed();
                    }
                  },
                ),
              ),
              SizedBox(
                width: 170,
                child: DropdownButtonFormField<String>(
                  key: ValueKey(
                    'route-target-${section['id']}-$r-${routes[r]['target_section_id']}',
                  ),
                  initialValue:
                      targets.any(
                        (item) => item['id'] == routes[r]['target_section_id'],
                      )
                      ? s(routes[r]['target_section_id'])
                      : null,
                  decoration: InputDecoration(
                    labelText: t('Go to section', 'انتقل إلى قسم'),
                  ),
                  items: [
                    for (final target in targets)
                      DropdownMenuItem(
                        value: s(target['id']),
                        child: Text(
                          s(target[ar ? 'title_ar' : 'title_en']),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => routes[r]['target_section_id'] = value);
                      changed();
                    }
                  },
                ),
              ),
              IconButton(
                tooltip: t('Remove route', 'حذف المسار'),
                onPressed: () {
                  setState(() => routes.removeAt(r));
                  changed();
                },
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
        ],
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: candidates.isEmpty || targets.isEmpty
                ? null
                : () {
                    final q = candidates.first;
                    final option = (q['options'] as List).first as Map;
                    setState(() {
                      routes.add({
                        'question_id': q['id'],
                        'equals': option['id'],
                        'target_section_id': targets.first['id'],
                      });
                      section['transitions'] = routes;
                    });
                    changed();
                  },
            icon: const Icon(Icons.alt_route),
            label: Text(t('Add conditional route', 'إضافة مسار شرطي')),
          ),
        ),
      ],
    );
  }

  Widget field(
    String label,
    TextEditingController controller, {
    int lines = 1,
    ValueChanged<String>? onChanged,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      maxLines: lines,
      decoration: InputDecoration(labelText: label),
      onChanged: (_) {
        onChanged?.call(controller.text);
        changed();
      },
    ),
  );

  Widget imagePreview(String value, {double height = 150}) {
    final url = value.trim();
    if (url.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.network(
          url,
          height: height,
          width: double.infinity,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
        ),
      ),
    );
  }

  Future<void> uploadImage(Record target, String key) async {
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'Images',
            extensions: ['png', 'jpg', 'jpeg', 'webp'],
          ),
        ],
      );
      if (file == null) return;
      setState(() {
        uploadingImage = true;
        error = '';
      });
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty || bytes.length > 5 * 1024 * 1024) {
        throw StateError(
          t(
            'Choose an image up to 5 MiB.',
            'اختر صورة بحجم لا يتجاوز 5 ميغابايت.',
          ),
        );
      }
      final name = file.name.toLowerCase();
      final mime = name.endsWith('.png')
          ? 'image/png'
          : name.endsWith('.webp')
          ? 'image/webp'
          : 'image/jpeg';
      final result = await widget.api.post('staff/assets', {
        'file': {
          'id': uuid(),
          'name': file.name,
          'mime': mime,
          'data': base64Encode(bytes),
        },
      });
      final asset = result['asset'] as Map;
      imageInputErrors.remove('$key-${target['id']}');
      final url = widget.api.uri('public/assets/${s(asset['id'])}').toString();
      target[key] = url;
      final controller = imageControllers['$key-${target['id']}'];
      if (controller != null) {
        controller.value = TextEditingValue(
          text: url,
          selection: TextSelection.collapsed(offset: url.length),
        );
      }
      changed();
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    } finally {
      if (mounted) setState(() => uploadingImage = false);
    }
  }

  Widget imageUrlField(Record target, String key, String label) {
    final fieldKey = '$key-${target['id']}';
    final imageError =
        imageInputErrors[fieldKey] ??
        (validImageUrl(s(target[key]).trim())
            ? null
            : t(
                'Use a complete HTTPS image URL or upload a file.',
                'استخدم رابط صورة HTTPS كاملاً أو ارفع صورة من الجهاز.',
              ));
    final controller = imageControllers.putIfAbsent(
      fieldKey,
      () => TextEditingController(text: s(target[key])),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            key: ValueKey('image-$fieldKey'),
            controller: controller,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: label,
              helperText: imageError ?? ' ',
              helperStyle: TextStyle(
                color: imageError == null
                    ? Theme.of(context).colorScheme.onSurfaceVariant
                    : Theme.of(context).colorScheme.error,
              ),
            ),
            onChanged: (value) {
              final candidate = value.trim();
              if (!validImageUrl(candidate)) {
                setState(
                  () => imageInputErrors[fieldKey] = t(
                    'Use a complete HTTPS image URL or upload a file.',
                    'استخدم رابط صورة HTTPS كاملاً أو ارفع صورة من الجهاز.',
                  ),
                );
                return;
              }
              imageInputErrors.remove(fieldKey);
              if (candidate.isEmpty) {
                target.remove(key);
                changed();
              } else {
                setField(target, key, candidate);
              }
            },
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              onPressed: uploadingImage ? null : () => uploadImage(target, key),
              icon: uploadingImage
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.upload_file_outlined),
              label: Text(
                uploadingImage
                    ? t('Uploading image…', 'جارٍ رفع الصورة…')
                    : t('Upload from device', 'رفع من الجهاز'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget optionsEditor(Record q) {
    final options = ((q['options'] as List?) ?? const []).cast<Record>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < options.length; i++)
          Card(
            color: const Color(0xfffafbfc),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                children: [
                  Row(
                    children: [
                      Text(
                        '${t('Option', 'خيار')} ${i + 1}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: t('Remove option', 'حذف الخيار'),
                        onPressed: () {
                          setState(() {
                            options.removeAt(i);
                            removeInvalidConditions(
                              s(q['id']),
                              validOptions: options
                                  .map((item) => s(item['id']))
                                  .toSet(),
                            );
                          });
                          changed();
                        },
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  if (draft['language'] != 'ar')
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: TextFormField(
                        initialValue: s(options[i]['en']),
                        decoration: InputDecoration(
                          labelText: t(
                            'Option label in English',
                            'عنوان الخيار بالإنجليزية',
                          ),
                        ),
                        onChanged: (v) {
                          options[i]['en'] = v;
                          changed();
                        },
                      ),
                    ),
                  if (draft['language'] != 'en')
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: TextFormField(
                        initialValue: s(options[i]['ar']),
                        decoration: InputDecoration(
                          labelText: t('Option in Arabic', 'الخيار بالعربية'),
                        ),
                        onChanged: (v) {
                          options[i]['ar'] = v;
                          changed();
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        OutlinedButton.icon(
          onPressed: () {
            setState(() => options.add({'id': uuid(), 'en': '', 'ar': ''}));
            q['options'] = options;
            changed();
          },
          icon: const Icon(Icons.add),
          label: Text(t('Add option', 'إضافة خيار')),
        ),
      ],
    );
  }

  Widget questionEditor() {
    final q = current;
    if (q == null)
      return Center(
        child: Text(t('Add a question to begin.', 'أضف سؤالاً للبدء.')),
      );
    final language = s(draft['language']);
    final conditionCandidates = questions
        .take(selected)
        .where(
          (item) => [
            'choice',
            'multi_choice',
            'select',
            'yes_no',
          ].contains(item['type']),
        )
        .toList();
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                t('Question settings', 'إعدادات السؤال'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            IconButton(
              tooltip: t('Duplicate', 'نسخ'),
              onPressed: () => duplicateQuestion(selected),
              icon: const Icon(Icons.copy_outlined),
            ),
            IconButton(
              tooltip: t('Delete', 'حذف'),
              onPressed: () => removeQuestion(selected),
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (language != 'ar')
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TextFormField(
              initialValue: s(q['label_en']),
              decoration: InputDecoration(
                labelText: t(
                  'Question title in English',
                  'عنوان السؤال بالإنجليزية',
                ),
              ),
              onChanged: (v) => setField(q, 'label_en', v),
            ),
          ),
        if (language != 'en')
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TextFormField(
              initialValue: s(q['label_ar']),
              decoration: InputDecoration(
                labelText: t('Question in Arabic', 'السؤال بالعربية'),
              ),
              onChanged: (v) => setField(q, 'label_ar', v),
            ),
          ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            initialValue: s(q['description']),
            maxLines: 2,
            decoration: InputDecoration(
              labelText: t(
                'Description or instructions in English',
                'الوصف أو التعليمات بالإنجليزية',
              ),
            ),
            onChanged: (v) => setField(q, 'description', v),
          ),
        ),
        imageUrlField(q, 'image_url', t('Question image', 'صورة السؤال')),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: s(q['type']),
          decoration: InputDecoration(
            labelText: t('Answer type', 'نوع الإجابة'),
          ),
          items: [
            for (final entry in <String, String>{
              'text': t('Short text', 'نص قصير'),
              'long_text': t('Long text', 'نص طويل'),
              'number': t('Number', 'رقم'),
              'phone': t('Phone', 'هاتف'),
              'email': t('Email', 'بريد إلكتروني'),
              'date': t('Date', 'تاريخ'),
              'time': t('Time', 'وقت'),
              'choice': t('Single choice', 'اختيار واحد'),
              'multi_choice': t('Multiple choices', 'اختيارات متعددة'),
              'select': t('Dropdown', 'قائمة منسدلة'),
              'yes_no': t('Yes or no', 'نعم أو لا'),
              'rating': t('Rating scale', 'مقياس تقييم'),
              'attachment': t('File or image', 'ملف أو صورة'),
              'attachments': t('Multiple attachments', 'عدة مرفقات'),
            }.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: (type) {
            if (type == null) return;
            setState(() {
              if (![
                'choice',
                'multi_choice',
                'select',
                'yes_no',
              ].contains(type))
                removeInvalidConditions(s(q['id']));
              q['type'] = type;
              if (type == 'yes_no')
                q['options'] = [
                  {'id': uuid(), 'en': 'Yes', 'ar': 'نعم'},
                  {'id': uuid(), 'en': 'No', 'ar': 'لا'},
                ];
              else if (!['choice', 'multi_choice', 'select'].contains(type))
                q.remove('options');
              else
                q.putIfAbsent('options', () => <Record>[]);
            });
            changed();
          },
        ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text(t('Advanced settings', 'إعدادات متقدمة')),
          children: [
            DropdownButtonFormField<String>(
              initialValue: s(q['field_key']).isEmpty
                  ? 'custom'
                  : s(q['field_key']),
              isExpanded: true,
              decoration: InputDecoration(
                labelText: t('Applicant field', 'حقل المتقدم'),
              ),
              items: [
                for (final entry in <String, String>{
                  'custom': t('Custom answer', 'إجابة مخصصة'),
                  'full_name': t('Full name', 'الاسم الكامل'),
                  'arabic_name': t('Name in Arabic', 'الاسم بالعربية'),
                  'birth_date': t('Date of birth', 'تاريخ الميلاد'),
                  'position': t('Position requested', 'الوظيفة المطلوبة'),
                  'education': t('Education level', 'المستوى التعليمي'),
                  'department': t('Department', 'القسم'),
                  'phone': t('Phone number', 'رقم الهاتف'),
                  'email': t('Email address', 'البريد الإلكتروني'),
                  'residence': t('Residence', 'مكان السكن'),
                  'experience': t('Experience', 'الخبرة'),
                  'employment_status': t('Employment status', 'الوضع الوظيفي'),
                  'expected_salary': t('Expected salary', 'الراتب المتوقع'),
                  'cv': t('Resume / CV', 'السيرة الذاتية'),
                  'documents': t('Other documents', 'مستندات أخرى'),
                }.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
              ],
              onChanged: (value) {
                if (value != null) setState(() => applyFieldLibrary(q, value));
              },
            ),
            if (sections.isNotEmpty)
              DropdownButtonFormField<String>(
                initialValue:
                    sections.any((item) => item['id'] == q['section_id'])
                    ? s(q['section_id'])
                    : null,
                decoration: InputDecoration(labelText: t('Section', 'القسم')),
                items: [
                  const DropdownMenuItem(value: '', child: Text('—')),
                  for (final section in sections)
                    DropdownMenuItem(
                      value: s(section['id']),
                      child: Text(
                        s(section[language == 'ar' ? 'title_ar' : 'title_en']),
                      ),
                    ),
                ],
                onChanged: (value) {
                  if (value == null || value.isEmpty)
                    q.remove('section_id');
                  else
                    q['section_id'] = value;
                  changed();
                },
              ),
          ],
        ),
        if (q['type'] == 'number' || q['type'] == 'rating')
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  initialValue: s(q['min']),
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: t('Minimum', 'الحد الأدنى'),
                  ),
                  onChanged: (v) => setField(q, 'min', int.tryParse(v)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  initialValue: s(q['max']),
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: t('Maximum', 'الحد الأعلى'),
                  ),
                  onChanged: (v) => setField(q, 'max', int.tryParse(v)),
                ),
              ),
            ],
          ),
        if (['choice', 'multi_choice', 'select'].contains(q['type'])) ...[
          const SizedBox(height: 12),
          Text(
            t('Answer options', 'خيارات الإجابة'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          optionsEditor(q),
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(t('Required', 'إلزامي')),
          value: q['required'] == true,
          onChanged: (v) {
            setState(() => q['required'] = v);
            changed();
          },
        ),
        if (conditionCandidates.isNotEmpty)
          DropdownButtonFormField<String>(
            initialValue:
                conditionCandidates.any(
                  (item) =>
                      item['id'] == (q['condition'] as Map?)?['question_id'],
                )
                ? s((q['condition'] as Map?)?['question_id'])
                : '',
            decoration: InputDecoration(
              labelText: t(
                'Show when an earlier answer matches',
                'إظهار عند مطابقة إجابة سابقة',
              ),
            ),
            items: [
              DropdownMenuItem(
                value: '',
                child: Text(t('Always show', 'إظهار دائماً')),
              ),
              for (final item in conditionCandidates)
                DropdownMenuItem(
                  value: s(item['id']),
                  child: Text(
                    s(item[language == 'ar' ? 'label_ar' : 'label_en']),
                  ),
                ),
            ],
            onChanged: (id) {
              setState(() {
                if (id == null || id.isEmpty)
                  q.remove('condition');
                else {
                  final source = conditionCandidates.firstWhere(
                    (item) => item['id'] == id,
                  );
                  final sourceOptions =
                      ((source['options'] as List?) ?? const []).cast<Record>();
                  q['condition'] = {
                    'question_id': id,
                    'equals': sourceOptions.isEmpty
                        ? ''
                        : sourceOptions.first['id'],
                  };
                }
              });
              changed();
            },
          ),
        if (q['condition'] is Map)
          DropdownButtonFormField<String>(
            initialValue: s((q['condition'] as Map)['equals']),
            decoration: InputDecoration(
              labelText: t('Matching answer', 'الإجابة المطابقة'),
            ),
            items: [
              for (final option
                  in ((conditionCandidates.firstWhere(
                            (item) =>
                                item['id'] ==
                                (q['condition'] as Map)['question_id'],
                          )['options']
                          as List?) ??
                      const []))
                DropdownMenuItem(
                  value: s(option['id']),
                  child: Text(s(option[language == 'ar' ? 'ar' : 'en'])),
                ),
            ],
            onChanged: (value) {
              if (value != null) {
                (q['condition'] as Map)['equals'] = value;
                changed();
              }
            },
          ),
        if (conditionCandidates.isNotEmpty) ...[
          for (final rule
              in ((q['conditions'] as List?) ?? const []).cast<Record>())
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue:
                        conditionCandidates.any(
                          (item) => item['id'] == rule['question_id'],
                        )
                        ? s(rule['question_id'])
                        : null,
                    decoration: InputDecoration(
                      labelText: t('And / Or question', 'سؤال إضافي'),
                    ),
                    items: [
                      for (final item in conditionCandidates)
                        if (item['id'] != q['condition']?['question_id'])
                          DropdownMenuItem(
                            value: s(item['id']),
                            child: Text(
                              s(
                                item[language == 'ar'
                                    ? 'label_ar'
                                    : 'label_en'],
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      final source = conditionCandidates.firstWhere(
                        (item) => item['id'] == value,
                      );
                      final options = ((source['options'] as List?) ?? const [])
                          .cast<Record>();
                      setState(
                        () => rule
                          ..['question_id'] = value
                          ..['equals'] = options.first['id'],
                      );
                      changed();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: s(rule['equals']),
                    decoration: InputDecoration(
                      labelText: t('Matches', 'تطابق'),
                    ),
                    items: [
                      for (final item
                          in conditionCandidates.firstWhere(
                                (item) => item['id'] == rule['question_id'],
                              )['options']
                              as List)
                        DropdownMenuItem(
                          value: s(item['id']),
                          child: Text(s(item[language == 'ar' ? 'ar' : 'en'])),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setState(() => rule['equals'] = value);
                        changed();
                      }
                    },
                  ),
                ),
                IconButton(
                  tooltip: t('Remove condition', 'حذف الشرط'),
                  onPressed: () {
                    setState(
                      () => ((q['conditions'] as List?) ?? []).remove(rule),
                    );
                    changed();
                  },
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          if (((q['conditions'] as List?) ?? const []).length < 7)
            OutlinedButton.icon(
              onPressed: () {
                final used = <String>{
                  if (q['condition'] is Map)
                    s((q['condition'] as Map)['question_id']),
                  ...((q['conditions'] as List?) ?? const []).map(
                    (item) => s(item['question_id']),
                  ),
                };
                final candidates = conditionCandidates
                    .where((item) => !used.contains(s(item['id'])))
                    .toList();
                if (candidates.isEmpty) return;
                final source = candidates.first,
                    options = ((source['options'] as List?) ?? const [])
                        .cast<Record>();
                if (options.isEmpty) return;
                setState(() {
                  final rules = ((q['conditions'] as List?) ?? <Record>[]);
                  rules.add({
                    'question_id': source['id'],
                    'equals': options.first['id'],
                  });
                  q['conditions'] = rules;
                  q['condition_operator'] = 'all';
                });
                changed();
              },
              icon: const Icon(Icons.add),
              label: Text(t('Add another condition', 'إضافة شرط آخر')),
            ),
          if (((q['conditions'] as List?) ?? const []).isNotEmpty)
            DropdownButtonFormField<String>(
              initialValue: s(q['condition_operator']).isEmpty
                  ? 'all'
                  : s(q['condition_operator']),
              decoration: InputDecoration(
                labelText: t('Condition group', 'منطق الشروط'),
              ),
              items: [
                DropdownMenuItem(
                  value: 'all',
                  child: Text(t('All conditions', 'كل الشروط')),
                ),
                DropdownMenuItem(
                  value: 'any',
                  child: Text(t('Any condition', 'أي شرط')),
                ),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() => q['condition_operator'] = value);
                  changed();
                }
              },
            ),
        ],
      ],
    );
  }

  Widget preview() => PublicFormPage(
    key: ValueKey('preview-${s(draft['id'])}'),
    formId: s(draft['id']),
    previewForm: draft,
  );
  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final compact = width < 760;
    final wide = width >= 1150;
    final showPublish =
        !activeNow ||
        localChanges ||
        (widget.hasUnpublishedChanges && !republished);
    return PopScope(
      canPop: saved && !saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) leave();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: t('Back', 'رجوع'),
            onPressed: leave,
            icon: const Icon(Icons.arrow_back),
          ),
          leadingWidth: compact && !mobilePreview && !mobileQuestionList
              ? 96
              : null,
          title: Text(t('Form builder', 'محرر النماذج')),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(48),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final index in [0, 1, 2, 3])
                    TextButton(
                      onPressed: () => setState(() => activeTab = index),
                      style: TextButton.styleFrom(
                        foregroundColor: activeTab == index
                            ? const Color(0xffE71E24)
                            : const Color(0xff626b77),
                        shape: const RoundedRectangleBorder(),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: Text(
                          ar
                              ? [
                                  'الأسئلة والوظائف',
                                  'معلومات النموذج',
                                  'المعاينة',
                                  'النشر والمشاركة',
                                ][index]
                              : [
                                  'Questions and jobs',
                                  'Form information',
                                  'Preview',
                                  'Publish and share',
                                ][index],
                          style: TextStyle(
                            fontWeight: activeTab == index
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            if (compact && !mobilePreview && !mobileQuestionList)
              IconButton(
                tooltip: t('Questions', 'الأسئلة'),
                onPressed: () => setState(() => mobileQuestionList = true),
                icon: const Icon(Icons.list),
              ),
            if (!compact)
              IconButton(
                tooltip: t('Undo', 'تراجع'),
                onPressed: undoHistory.length > 1 ? undo : null,
                icon: const Icon(Icons.undo),
              ),
            if (!compact)
              IconButton(
                tooltip: t('Redo', 'إعادة'),
                onPressed: redoHistory.isNotEmpty ? redo : null,
                icon: const Icon(Icons.redo),
              ),
            IconButton(
              tooltip: t(
                'Import verified form JSON',
                'استيراد JSON موثق للنموذج',
              ),
              onPressed: saving ? null : importVerifiedLegacyForm,
              icon: const Icon(Icons.file_open_outlined),
            ),
            if (!wide)
              IconButton(
                tooltip: mobilePreview
                    ? t('Edit form', 'تحرير النموذج')
                    : t('Preview form', 'معاينة النموذج'),
                onPressed: () =>
                    setState(() => activeTab = activeTab == 2 ? 0 : 2),
                icon: Icon(
                  mobilePreview
                      ? Icons.edit_outlined
                      : Icons.visibility_outlined,
                ),
              ),
            if (wide)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Center(
                  child: Text(
                    saving
                        ? t('Saving…', 'جارٍ الحفظ…')
                        : saved
                        ? t('Saved', 'تم الحفظ')
                        : t('Not saved', 'غير محفوظ'),
                  ),
                ),
              ),
            if (wide)
              FilledButton.icon(
                onPressed: saving ? null : saveDraft,
                icon: const Icon(Icons.save_outlined),
                label: Text(t('Save', 'حفظ')),
              ),
            if (wide && showPublish)
              FilledButton.tonalIcon(
                onPressed: saving || publishing || !saved
                    ? null
                    : publishOrResume,
                icon: const Icon(Icons.publish_outlined),
                label: Text(
                  hasPublishedNow && !localChanges
                      ? t('Resume', 'استئناف')
                      : t('Publish', 'نشر'),
                ),
              ),
            if (!wide)
              PopupMenuButton<String>(
                tooltip: t('Save and publish actions', 'إجراءات الحفظ والنشر'),
                onSelected: (value) {
                  if (value == 'undo') undo();
                  if (value == 'redo') redo();
                  if (value == 'save') saveDraft();
                  if (value == 'settings') setState(() => activeTab = 1);
                  if (value == 'preview-tab') setState(() => activeTab = 2);
                  if (value == 'publish-tab') setState(() => activeTab = 3);
                  if (value == 'publish') {
                    if (saved) {
                      publishOrResume();
                    } else {
                      setState(
                        () => error = t(
                          'Save the draft manually before publishing.',
                          'احفظ المسودة يدوياً قبل النشر.',
                        ),
                      );
                    }
                  }
                },
                itemBuilder: (_) => [
                  if (undoHistory.length > 1)
                    PopupMenuItem(
                      value: 'undo',
                      child: Text(t('Undo', 'تراجع')),
                    ),
                  if (redoHistory.isNotEmpty)
                    PopupMenuItem(
                      value: 'redo',
                      child: Text(t('Redo', 'إعادة')),
                    ),
                  PopupMenuItem(
                    value: 'save',
                    child: Text(
                      saving
                          ? t('Saving…', 'جارٍ الحفظ…')
                          : t('Save draft', 'حفظ المسودة'),
                    ),
                  ),
                  if (showPublish)
                    PopupMenuItem(
                      value: 'publish',
                      child: Text(
                        hasPublishedNow && !localChanges
                            ? t('Resume receiving', 'استئناف الاستقبال')
                            : t('Publish / republish', 'نشر / إعادة النشر'),
                      ),
                    ),
                  PopupMenuItem(
                    value: 'settings',
                    child: Text(t('Form information', 'معلومات النموذج')),
                  ),
                  PopupMenuItem(
                    value: 'preview-tab',
                    child: Text(t('Preview', 'المعاينة')),
                  ),
                  PopupMenuItem(
                    value: 'publish-tab',
                    child: Text(t('Publish and share', 'النشر والمشاركة')),
                  ),
                ],
              ),
            const SizedBox(width: 10),
          ],
        ),
        body: Column(
          children: [
            SizedBox(
              height: 44,
              child: error.isEmpty
                  ? const SizedBox.shrink()
                  : ColoredBox(
                      color: Theme.of(context).colorScheme.errorContainer,
                      child: Padding(
                        padding: const EdgeInsetsDirectional.only(
                          start: 12,
                          end: 4,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.error_outline,
                              color: Theme.of(context).colorScheme.error,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                error,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            IconButton(
                              tooltip: t('Dismiss', 'إغلاق'),
                              onPressed: () => setState(() => error = ''),
                              icon: const Icon(Icons.close, size: 18),
                              visualDensity: VisualDensity.compact,
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
            Expanded(
              child: activeTab == 1
                  ? formInformationTab()
                  : activeTab == 2
                  ? Padding(padding: const EdgeInsets.all(12), child: preview())
                  : activeTab == 3
                  ? publishAndShareTab()
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (mobilePreview && !wide)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: preview(),
                            ),
                          ),
                        if (compact && !mobilePreview && mobileQuestionList)
                          Expanded(
                            child: Card(
                              margin: const EdgeInsets.all(10),
                              child: Column(
                                children: [
                                  ListTile(
                                    title: Text(t('Questions', 'الأسئلة')),
                                    trailing: IconButton(
                                      tooltip: t(
                                        'Form settings',
                                        'إعدادات النموذج',
                                      ),
                                      icon: const Icon(Icons.tune),
                                      onPressed: () => setState(
                                        () => mobileQuestionList = false,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: ReorderableListView.builder(
                                      padding: const EdgeInsets.all(8),
                                      itemCount: questions.length,
                                      onReorderItem: (from, to) {
                                        setState(() {
                                          final item = questions.removeAt(from);
                                          questions.insert(to, item);
                                          selected = to;
                                        });
                                        changed();
                                      },
                                      itemBuilder: (context, index) {
                                        final item = questions[index];
                                        final title = s(
                                          item[ar ? 'label_ar' : 'label_en'],
                                        );
                                        return ListTile(
                                          key: ValueKey(
                                            'compact-question-${item['id']}',
                                          ),
                                          leading: const Icon(
                                            Icons.drag_indicator,
                                          ),
                                          title: Text(
                                            title.isEmpty
                                                ? t(
                                                    'Untitled question',
                                                    'سؤال بلا عنوان',
                                                  )
                                                : title,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          subtitle: Text(s(item['type'])),
                                          onTap: () => setState(() {
                                            selected = index;
                                            mobileQuestionList = false;
                                          }),
                                        );
                                      },
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.all(10),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        FilledButton.icon(
                                          onPressed: addQuestion,
                                          icon: const Icon(Icons.add),
                                          label: Text(
                                            t('Add question', 'إضافة سؤال'),
                                          ),
                                        ),
                                        PopupMenuButton<String>(
                                          onSelected: addMappedQuestion,
                                          itemBuilder: (_) => [
                                            for (final entry
                                                in <String, List<String>>{
                                                  'full_name': [
                                                    'Full name',
                                                    'الاسم الكامل',
                                                  ],
                                                  'arabic_name': [
                                                    'Name in Arabic',
                                                    'الاسم بالعربية',
                                                  ],
                                                  'birth_date': [
                                                    'Date of birth',
                                                    'تاريخ الميلاد',
                                                  ],
                                                  'phone': ['Phone', 'الهاتف'],
                                                  'email': [
                                                    'Email',
                                                    'البريد الإلكتروني',
                                                  ],
                                                  'residence': [
                                                    'Residence',
                                                    'مكان السكن',
                                                  ],
                                                  'department': [
                                                    'Department',
                                                    'القسم',
                                                  ],
                                                  'position': [
                                                    'Position',
                                                    'الوظيفة',
                                                  ],
                                                  'education': [
                                                    'Education',
                                                    'التعليم',
                                                  ],
                                                  'experience': [
                                                    'Experience',
                                                    'الخبرة',
                                                  ],
                                                  'employment_status': [
                                                    'Employment status',
                                                    'الوضع الوظيفي',
                                                  ],
                                                  'expected_salary': [
                                                    'Expected salary',
                                                    'الراتب المتوقع',
                                                  ],
                                                  'cv': [
                                                    'Resume / CV',
                                                    'السيرة الذاتية',
                                                  ],
                                                  'documents': [
                                                    'Other documents',
                                                    'مستندات أخرى',
                                                  ],
                                                }.entries)
                                              PopupMenuItem(
                                                value: entry.key,
                                                child: Text(
                                                  t(
                                                    entry.value[0],
                                                    entry.value[1],
                                                  ),
                                                ),
                                              ),
                                          ],
                                          child: OutlinedButton.icon(
                                            onPressed: null,
                                            icon: const Icon(
                                              Icons.person_add_alt_1_outlined,
                                            ),
                                            label: Text(
                                              t(
                                                'Add ready HR field',
                                                'إضافة حقل توظيف جاهز',
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if ((!mobilePreview || wide) &&
                            !(compact && mobileQuestionList)) ...[
                          if (!compact)
                            SizedBox(
                              width: wide ? 265 : 230,
                              child: Card(
                                margin: const EdgeInsets.all(10),
                                child: Column(
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: DropdownButtonFormField<String>(
                                        isExpanded: true,
                                        initialValue: s(draft['language']),
                                        decoration: InputDecoration(
                                          labelText: t(
                                            'Form language',
                                            'لغة النموذج',
                                          ),
                                        ),
                                        items: [
                                          DropdownMenuItem(
                                            value: 'both',
                                            child: Text(
                                              t(
                                                'Arabic and English',
                                                'العربية والإنجليزية',
                                              ),
                                            ),
                                          ),
                                          const DropdownMenuItem(
                                            value: 'ar',
                                            child: Text('العربية'),
                                          ),
                                          const DropdownMenuItem(
                                            value: 'en',
                                            child: Text('English'),
                                          ),
                                        ],
                                        onChanged: (v) {
                                          if (v != null) {
                                            setState(
                                              () => draft['language'] = v,
                                            );
                                            changed();
                                          }
                                        },
                                      ),
                                    ),
                                    Expanded(
                                      child: ReorderableListView.builder(
                                        padding: const EdgeInsets.all(8),
                                        itemCount: questions.length,
                                        onReorderItem: (from, to) {
                                          setState(() {
                                            final q = questions.removeAt(from);
                                            questions.insert(to, q);
                                            selected = to;
                                          });
                                          changed();
                                        },
                                        itemBuilder: (context, index) {
                                          final q = questions[index];
                                          return ListTile(
                                            key: ValueKey(q['id']),
                                            selected: index == selected,
                                            leading: const Icon(
                                              Icons.drag_indicator,
                                            ),
                                            title: Text(
                                              s(
                                                    q[ar
                                                        ? 'label_ar'
                                                        : 'label_en'],
                                                  ).isEmpty
                                                  ? t(
                                                      'Untitled question',
                                                      'سؤال بلا عنوان',
                                                    )
                                                  : s(
                                                      q[ar
                                                          ? 'label_ar'
                                                          : 'label_en'],
                                                    ),
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            subtitle: Text(s(q['type'])),
                                            onTap: () => setState(
                                              () => selected = index,
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          FilledButton.icon(
                                            onPressed: addQuestion,
                                            icon: const Icon(Icons.add),
                                            label: Text(
                                              t('Add question', 'إضافة سؤال'),
                                            ),
                                          ),
                                          PopupMenuButton<String>(
                                            onSelected: addMappedQuestion,
                                            itemBuilder: (_) => [
                                              for (final entry
                                                  in <String, List<String>>{
                                                    'full_name': [
                                                      'Full name',
                                                      'الاسم الكامل',
                                                    ],
                                                    'arabic_name': [
                                                      'Name in Arabic',
                                                      'الاسم بالعربية',
                                                    ],
                                                    'birth_date': [
                                                      'Date of birth',
                                                      'تاريخ الميلاد',
                                                    ],
                                                    'phone': [
                                                      'Phone',
                                                      'الهاتف',
                                                    ],
                                                    'email': [
                                                      'Email',
                                                      'البريد الإلكتروني',
                                                    ],
                                                    'residence': [
                                                      'Residence',
                                                      'مكان السكن',
                                                    ],
                                                    'department': [
                                                      'Department',
                                                      'القسم',
                                                    ],
                                                    'position': [
                                                      'Position',
                                                      'الوظيفة',
                                                    ],
                                                    'education': [
                                                      'Education',
                                                      'التعليم',
                                                    ],
                                                    'experience': [
                                                      'Experience',
                                                      'الخبرة',
                                                    ],
                                                    'employment_status': [
                                                      'Employment status',
                                                      'الوضع الوظيفي',
                                                    ],
                                                    'expected_salary': [
                                                      'Expected salary',
                                                      'الراتب المتوقع',
                                                    ],
                                                    'cv': [
                                                      'Resume / CV',
                                                      'السيرة الذاتية',
                                                    ],
                                                    'documents': [
                                                      'Other documents',
                                                      'مستندات أخرى',
                                                    ],
                                                  }.entries)
                                                PopupMenuItem(
                                                  value: entry.key,
                                                  child: Text(
                                                    t(
                                                      entry.value[0],
                                                      entry.value[1],
                                                    ),
                                                  ),
                                                ),
                                            ],
                                            child: OutlinedButton.icon(
                                              onPressed: null,
                                              icon: const Icon(
                                                Icons.person_add_alt_1_outlined,
                                              ),
                                              label: Text(
                                                t(
                                                  'Add ready HR field',
                                                  'إضافة حقل توظيف جاهز',
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          Expanded(
                            flex: wide ? 4 : 5,
                            child: ListView(
                              padding: const EdgeInsets.all(16),
                              children: [
                                Card(
                                  child: Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: Column(
                                      children: [
                                        if (draft['language'] != 'ar')
                                          field(
                                            t(
                                              'Form title in English',
                                              'عنوان النموذج بالإنجليزية',
                                            ),
                                            titleEn,
                                            onChanged: (v) =>
                                                draft['title_en'] = v,
                                          ),
                                        if (draft['language'] != 'en')
                                          field(
                                            t(
                                              'Form title in Arabic',
                                              'عنوان النموذج بالعربية',
                                            ),
                                            titleAr,
                                            onChanged: (v) =>
                                                draft['title_ar'] = v,
                                          ),
                                        imageUrlField(
                                          draft,
                                          'image_url',
                                          t('Header image', 'صورة رأس النموذج'),
                                        ),
                                        if (draft['language'] != 'ar')
                                          field(
                                            t(
                                              'Introduction in English',
                                              'المقدمة بالإنجليزية',
                                            ),
                                            descriptionEn,
                                            lines: 2,
                                            onChanged: (v) =>
                                                draft['description_en'] = v,
                                          ),
                                        if (draft['language'] != 'en')
                                          field(
                                            t(
                                              'Introduction in Arabic',
                                              'المقدمة بالعربية',
                                            ),
                                            descriptionAr,
                                            lines: 2,
                                            onChanged: (v) =>
                                                draft['description_ar'] = v,
                                          ),
                                        if (draft['language'] != 'ar')
                                          field(
                                            t(
                                              'Privacy notice in English',
                                              'إشعار الخصوصية بالإنجليزية',
                                            ),
                                            privacyEn,
                                            lines: 3,
                                            onChanged: (v) =>
                                                draft['privacy_en'] = v,
                                          ),
                                        if (draft['language'] != 'en')
                                          field(
                                            t(
                                              'Privacy notice in Arabic',
                                              'إشعار الخصوصية بالعربية',
                                            ),
                                            privacyAr,
                                            lines: 3,
                                            onChanged: (v) =>
                                                draft['privacy_ar'] = v,
                                          ),
                                        ListTile(
                                          contentPadding: EdgeInsets.zero,
                                          title: Text(
                                            t(
                                              'Application deadline',
                                              'آخر موعد لاستقبال الطلبات',
                                            ),
                                          ),
                                          subtitle: Text(
                                            s(draft['expires_at']).isEmpty
                                                ? t(
                                                    'No deadline',
                                                    'بدون موعد نهائي',
                                                  )
                                                : s(
                                                    draft['expires_at'],
                                                  ).split('T').first,
                                          ),
                                          trailing: Wrap(
                                            children: [
                                              IconButton(
                                                tooltip: t(
                                                  'Set deadline',
                                                  'تحديد الموعد',
                                                ),
                                                icon: const Icon(
                                                  Icons.event_outlined,
                                                ),
                                                onPressed: () async {
                                                  final today = DateTime.now();
                                                  final existing =
                                                      DateTime.tryParse(
                                                        s(draft['expires_at']),
                                                      );
                                                  final initial =
                                                      existing == null ||
                                                          existing.isBefore(
                                                            today,
                                                          )
                                                      ? today
                                                      : existing;
                                                  final value =
                                                      await showDatePicker(
                                                        context: context,
                                                        initialDate: initial,
                                                        firstDate: DateTime(
                                                          today.year,
                                                          today.month,
                                                          today.day,
                                                        ),
                                                        lastDate: DateTime(
                                                          today.year + 5,
                                                        ),
                                                      );
                                                  if (value != null) {
                                                    setState(
                                                      () => draft['expires_at'] =
                                                          '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}T23:59:59.000Z',
                                                    );
                                                    changed();
                                                  }
                                                },
                                              ),
                                              if (s(
                                                draft['expires_at'],
                                              ).isNotEmpty)
                                                IconButton(
                                                  tooltip: t(
                                                    'Clear deadline',
                                                    'إزالة الموعد',
                                                  ),
                                                  icon: const Icon(Icons.close),
                                                  onPressed: () {
                                                    setState(
                                                      () => draft.remove(
                                                        'expires_at',
                                                      ),
                                                    );
                                                    changed();
                                                  },
                                                ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (sections.isNotEmpty) ...[
                                  const SizedBox(height: 10),
                                  Text(
                                    t('Applicant flow', 'مسار المتقدم'),
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleLarge,
                                  ),
                                  const SizedBox(height: 8),
                                  Card(
                                    child: Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: Column(
                                        children: [
                                          ListTile(
                                            selected:
                                                selectedSection == '__shared__',
                                            leading: const Icon(
                                              Icons.people_outline,
                                            ),
                                            title: Text(
                                              t(
                                                'Shared information',
                                                'المعلومات المشتركة',
                                              ),
                                            ),
                                            trailing: Chip(
                                              label: Text(
                                                '${sectionCount('__shared__')}',
                                              ),
                                            ),
                                            onTap: () => setState(() {
                                              selectedSection = '__shared__';
                                              final matches = visibleQuestions;
                                              selected = matches.isEmpty
                                                  ? -1
                                                  : indexOfQuestion(
                                                      matches.first,
                                                    );
                                            }),
                                          ),
                                          for (
                                            var i = 0;
                                            i < sections.length;
                                            i++
                                          )
                                            ListTile(
                                              selected:
                                                  selectedSection ==
                                                  s(sections[i]['id']),
                                              leading: const Icon(
                                                Icons.work_outline,
                                              ),
                                              title: Text(
                                                sectionTitle(sections[i]),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                              trailing: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Chip(
                                                    label: Text(
                                                      '${sectionCount(s(sections[i]['id']))}',
                                                    ),
                                                  ),
                                                  PopupMenuButton<String>(
                                                    tooltip: t(
                                                      'Section actions',
                                                      'إجراءات القسم',
                                                    ),
                                                    onSelected: (action) {
                                                      if (action == 'rename')
                                                        renameJob(i);
                                                      if (action == 'duplicate')
                                                        duplicateJob(i);
                                                      if (action == 'remove')
                                                        removeJob(i);
                                                    },
                                                    itemBuilder: (_) => [
                                                      PopupMenuItem(
                                                        value: 'rename',
                                                        child: Text(
                                                          t(
                                                            'Rename',
                                                            'إعادة التسمية',
                                                          ),
                                                        ),
                                                      ),
                                                      PopupMenuItem(
                                                        value: 'duplicate',
                                                        child: Text(
                                                          t(
                                                            'Duplicate',
                                                            'إنشاء نسخة',
                                                          ),
                                                        ),
                                                      ),
                                                      PopupMenuItem(
                                                        value: 'remove',
                                                        child: Text(
                                                          t('Remove', 'حذف'),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ],
                                              ),
                                              onTap: () => setState(() {
                                                selectedSection = s(
                                                  sections[i]['id'],
                                                );
                                                final matches =
                                                    visibleQuestions;
                                                selected = matches.isEmpty
                                                    ? -1
                                                    : indexOfQuestion(
                                                        matches.first,
                                                      );
                                              }),
                                            ),
                                          Align(
                                            alignment: AlignmentDirectional
                                                .centerStart,
                                            child: TextButton.icon(
                                              onPressed: addJob,
                                              icon: const Icon(
                                                Icons.add_business_outlined,
                                              ),
                                              label: Text(
                                                t('Add job', 'إضافة وظيفة'),
                                              ),
                                            ),
                                          ),
                                          ListTile(
                                            leading: const Icon(
                                              Icons.attach_file_outlined,
                                            ),
                                            title: Text(
                                              t(
                                                'Salary and attachments',
                                                'الراتب والمرفقات',
                                              ),
                                            ),
                                            trailing: Chip(
                                              label: Text(
                                                '${questions.where((q) => ['attachment', 'attachments', 'file'].contains(s(q['type'])) || s(q['field_key']) == 'expected_salary').length}',
                                              ),
                                            ),
                                            onTap: () => setState(() {
                                              selectedSection = '__final__';
                                              final matches = visibleQuestions;
                                              selected = matches.isEmpty
                                                  ? -1
                                                  : indexOfQuestion(
                                                      matches.first,
                                                    );
                                            }),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ] else ...[
                                  const SizedBox(height: 10),
                                  Text(
                                    t('Questions', 'الأسئلة'),
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleLarge,
                                  ),
                                ],
                                if (sections.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    selectedSection == '__shared__'
                                        ? t(
                                            'Shared information',
                                            'المعلومات المشتركة',
                                          )
                                        : selectedSection == '__final__'
                                        ? t(
                                            'Salary and attachments',
                                            'الراتب والمرفقات',
                                          )
                                        : selectedSection == '__all__'
                                        ? t('All questions', 'كل الأسئلة')
                                        : (sections
                                                  .where(
                                                    (section) =>
                                                        s(section['id']) ==
                                                        selectedSection,
                                                  )
                                                  .isEmpty
                                              ? t('Questions', 'الأسئلة')
                                              : sectionTitle(
                                                  sections.firstWhere(
                                                    (section) =>
                                                        s(section['id']) ==
                                                        selectedSection,
                                                  ),
                                                )),
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleLarge,
                                  ),
                                  const SizedBox(height: 10),
                                  TextField(
                                    decoration: InputDecoration(
                                      prefixIcon: const Icon(Icons.search),
                                      hintText: t(
                                        'Search this section',
                                        'ابحث في أسئلة هذا القسم',
                                      ),
                                    ),
                                    onChanged: (value) =>
                                        setState(() => sectionSearch = value),
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: OutlinedButton.icon(
                                          onPressed: addQuestion,
                                          icon: const Icon(Icons.add),
                                          label: Text(
                                            t('Add question', 'إضافة سؤال'),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      PopupMenuButton<String>(
                                        tooltip: t(
                                          'Ready questions',
                                          'أسئلة جاهزة',
                                        ),
                                        onSelected: addMappedQuestion,
                                        itemBuilder: (_) => [
                                          for (final entry
                                              in <String, List<String>>{
                                                'full_name': [
                                                  'Full name',
                                                  'الاسم الكامل',
                                                ],
                                                'phone': [
                                                  'Phone number',
                                                  'رقم الهاتف',
                                                ],
                                                'email': [
                                                  'Email address',
                                                  'البريد الإلكتروني',
                                                ],
                                                'residence': [
                                                  'Residence',
                                                  'مكان السكن',
                                                ],
                                                'expected_salary': [
                                                  'Expected salary',
                                                  'الراتب المتوقع',
                                                ],
                                                'cv': [
                                                  'Resume / CV',
                                                  'السيرة الذاتية',
                                                ],
                                              }.entries)
                                            PopupMenuItem(
                                              value: entry.key,
                                              child: Text(
                                                t(
                                                  entry.value[0],
                                                  entry.value[1],
                                                ),
                                              ),
                                            ),
                                        ],
                                        child: OutlinedButton.icon(
                                          onPressed: null,
                                          icon: const Icon(
                                            Icons.library_add_outlined,
                                          ),
                                          label: Text(
                                            t('Ready questions', 'أسئلة جاهزة'),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  for (final q in visibleQuestions)
                                    Card(
                                      key: ValueKey(
                                        'section-question-${q['id']}',
                                      ),
                                      child: ListTile(
                                        leading: CircleAvatar(
                                          radius: 16,
                                          child: Text(
                                            '${indexOfQuestion(q) + 1}'.padLeft(
                                              2,
                                              '0',
                                            ),
                                          ),
                                        ),
                                        title: Text(
                                          s(
                                                q[ar ? 'label_ar' : 'label_en'],
                                              ).isEmpty
                                              ? t(
                                                  'Untitled question',
                                                  'سؤال بلا عنوان',
                                                )
                                              : s(
                                                  q[ar
                                                      ? 'label_ar'
                                                      : 'label_en'],
                                                ),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        subtitle: Text(
                                          '${s(q['type'])}${q['required'] == true ? ' · ${t('Required', 'إلزامي')}' : ''}',
                                        ),
                                        trailing: IconButton(
                                          icon: const Icon(Icons.edit_outlined),
                                          onPressed: () => setState(
                                            () => selected = indexOfQuestion(q),
                                          ),
                                        ),
                                        onTap: () => setState(
                                          () => selected = indexOfQuestion(q),
                                        ),
                                      ),
                                    ),
                                  if (visibleQuestions.isEmpty)
                                    Padding(
                                      padding: const EdgeInsets.all(22),
                                      child: Text(
                                        t(
                                          'No questions in this section.',
                                          'لا توجد أسئلة في هذا القسم.',
                                        ),
                                      ),
                                    ),
                                ],
                                if (sections.isNotEmpty)
                                  ExpansionTile(
                                    title: Text(
                                      t(
                                        'Advanced section routing',
                                        'إعداد مسارات الأقسام المتقدمة',
                                      ),
                                    ),
                                    children: [
                                      for (var i = 0; i < sections.length; i++)
                                        Card(
                                          child: ExpansionTile(
                                            title: Text(
                                              s(
                                                sections[i][ar
                                                    ? 'title_ar'
                                                    : 'title_en'],
                                              ),
                                            ),
                                            trailing: Wrap(
                                              spacing: 2,
                                              children: [
                                                IconButton(
                                                  tooltip: t(
                                                    'Move up',
                                                    'تحريك لأعلى',
                                                  ),
                                                  onPressed: i == 0
                                                      ? null
                                                      : () =>
                                                            moveSection(i, -1),
                                                  icon: const Icon(
                                                    Icons.keyboard_arrow_up,
                                                  ),
                                                ),
                                                IconButton(
                                                  tooltip: t(
                                                    'Move down',
                                                    'تحريك لأسفل',
                                                  ),
                                                  onPressed:
                                                      i == sections.length - 1
                                                      ? null
                                                      : () => moveSection(i, 1),
                                                  icon: const Icon(
                                                    Icons.keyboard_arrow_down,
                                                  ),
                                                ),
                                                IconButton(
                                                  tooltip: t(
                                                    'Duplicate section',
                                                    'نسخ القسم',
                                                  ),
                                                  onPressed: () =>
                                                      duplicateSection(i),
                                                  icon: const Icon(
                                                    Icons.copy_outlined,
                                                  ),
                                                ),
                                                IconButton(
                                                  tooltip: t(
                                                    'Remove section',
                                                    'حذف القسم',
                                                  ),
                                                  onPressed: () =>
                                                      removeSection(i),
                                                  icon: const Icon(
                                                    Icons.delete_outline,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            children: [
                                              if (draft['language'] != 'ar')
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                        bottom: 12,
                                                      ),
                                                  child: TextFormField(
                                                    initialValue: s(
                                                      sections[i]['title_en'],
                                                    ),
                                                    decoration: InputDecoration(
                                                      labelText: t(
                                                        'Section title in English',
                                                        'عنوان القسم بالإنجليزية',
                                                      ),
                                                    ),
                                                    onChanged: (v) {
                                                      sections[i]['title_en'] =
                                                          v;
                                                      changed();
                                                    },
                                                  ),
                                                ),
                                              if (draft['language'] != 'en')
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                        bottom: 12,
                                                      ),
                                                  child: TextFormField(
                                                    initialValue: s(
                                                      sections[i]['title_ar'],
                                                    ),
                                                    decoration: InputDecoration(
                                                      labelText: t(
                                                        'Section title in Arabic',
                                                        'عنوان القسم بالعربية',
                                                      ),
                                                    ),
                                                    onChanged: (v) {
                                                      sections[i]['title_ar'] =
                                                          v;
                                                      changed();
                                                    },
                                                  ),
                                                ),
                                              if (draft['language'] != 'ar')
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                        bottom: 12,
                                                      ),
                                                  child: TextFormField(
                                                    initialValue: s(
                                                      sections[i]['description_en'],
                                                    ),
                                                    decoration: InputDecoration(
                                                      labelText: t(
                                                        'Instructions in English',
                                                        'التعليمات بالإنجليزية',
                                                      ),
                                                    ),
                                                    onChanged: (v) {
                                                      sections[i]['description_en'] =
                                                          v;
                                                      changed();
                                                    },
                                                  ),
                                                ),
                                              if (draft['language'] != 'en')
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                        bottom: 12,
                                                      ),
                                                  child: TextFormField(
                                                    initialValue: s(
                                                      sections[i]['description_ar'],
                                                    ),
                                                    maxLines: 2,
                                                    decoration: InputDecoration(
                                                      labelText: t(
                                                        'Instructions in Arabic',
                                                        'التعليمات بالعربية',
                                                      ),
                                                    ),
                                                    onChanged: (v) {
                                                      sections[i]['description_ar'] =
                                                          v;
                                                      changed();
                                                    },
                                                  ),
                                                ),
                                              imageUrlField(
                                                sections[i],
                                                'image_url',
                                                t(
                                                  'Section image',
                                                  'صورة القسم',
                                                ),
                                              ),
                                              SwitchListTile(
                                                contentPadding: EdgeInsets.zero,
                                                title: Text(
                                                  t(
                                                    'Submit after this section',
                                                    'إرسال الطلب بعد هذا القسم',
                                                  ),
                                                ),
                                                value:
                                                    sections[i]['terminal'] ==
                                                    true,
                                                onChanged: (value) {
                                                  if (value) {
                                                    sections[i]['terminal'] =
                                                        true;
                                                  } else {
                                                    sections[i].remove(
                                                      'terminal',
                                                    );
                                                  }
                                                  changed();
                                                },
                                              ),
                                              transitionEditor(i),
                                            ],
                                          ),
                                        ),
                                      OutlinedButton.icon(
                                        onPressed: addSection,
                                        icon: const Icon(Icons.add),
                                        label: Text(
                                          t(
                                            'Add page or section',
                                            'إضافة صفحة أو قسم',
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                if (current != null &&
                                    sectionEditing &&
                                    visibleQuestions.any(
                                      (q) => q['id'] == current!['id'],
                                    )) ...[
                                  const SizedBox(height: 8),
                                  Card(
                                    child: SizedBox(
                                      height: 620,
                                      child: questionEditor(),
                                    ),
                                  ),
                                ],
                                if (current != null && !sectionEditing) ...[
                                  const SizedBox(height: 8),
                                  Card(
                                    child: SizedBox(
                                      height: 620,
                                      child: questionEditor(),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
