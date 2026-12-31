// ignore_for_file: invalid_use_of_protected_member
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
part 'form_builder_actions.dart';
part 'form_builder_publish_share.dart';
part 'form_builder_info_tabs.dart';
part 'form_builder_question_data.dart';
part 'form_builder_job_routing.dart';
part 'form_builder_sections.dart';
part 'form_builder_question_widgets.dart';
part 'form_builder_tabs.dart';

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
  int selected = 0, previewSection = 0, previewRevision = 0;
  int activeTab = 0;
  String selectedSection = '__all__';
  String? selectedJobOptionId;
  String? previewSelectedJobOptionId;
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
  List<({Record source, Record route, Record section, Record option})>
  get jobRoutes {
    final selector = jobSelector;
    if (selector == null) return const [];
    final options = ((selector['options'] as List?) ?? const []).cast<Record>();
    final result =
        <({Record source, Record route, Record section, Record option})>[];
    for (final source in sections) {
      for (final route
          in ((source['transitions'] as List?) ?? const []).cast<Record>()) {
        if (route['question_id'] != selector['id']) continue;
        final target = sections
            .where((section) => section['id'] == route['target_section_id'])
            .firstOrNull;
        final option = options
            .where((item) => item['id'] == route['equals'])
            .firstOrNull;
        if (target != null && option != null) {
          result.add((
            source: source,
            route: route,
            section: target,
            option: option,
          ));
        }
      }
    }
    return result;
  }

  List<Record> get visibleQuestions {
    final filtered = questions.where((q) {
      final inSection =
          selectedSection == '__all__' ||
          (selectedSection == '__shared__'
              ? (q['section_id'] == null ||
                    s(q['section_id']).isEmpty ||
                    sections.any(
                      (section) =>
                          section['kind'] == 'shared' &&
                          s(section['id']) == s(q['section_id']),
                    ))
              : selectedSection == '__final__'
              ? (['attachment', 'attachments', 'file'].contains(s(q['type'])) ||
                    s(q['field_key']) == 'expected_salary')
              : s(q['section_id']) == selectedSection);
      final text = '${s(q['label_en'])} ${s(q['label_ar'])}'.toLowerCase();
      final selectedJobId = selectedJobOptionId;
      final selectorId = s(jobSelector?['id']);
      final roleRules = <Record>[
        if (q['condition'] is Map)
          Map<String, dynamic>.from(q['condition'] as Map),
        ...((q['conditions'] as List?) ?? const []).whereType<Map>().map(
          (rule) => Map<String, dynamic>.from(rule),
        ),
      ].where((rule) => rule['question_id'] == selectorId).toList();
      final roleMatch =
          selectedJobId == null ||
          roleRules.isEmpty ||
          (q['condition_operator'] == 'any'
              ? roleRules.any((rule) => rule['equals'] == selectedJobId)
              : roleRules.every((rule) => rule['equals'] == selectedJobId));
      return inSection &&
          roleMatch &&
          text.contains(sectionSearch.toLowerCase());
    }).toList();
    return filtered;
  }

  String sectionTitle(Record section) =>
      s(section[ar ? 'title_ar' : 'title_en']);
  int sectionCount(String id, {String? jobOptionId}) => id == '__shared__'
      ? questions
            .where(
              (q) =>
                  q['section_id'] == null ||
                  s(q['section_id']).isEmpty ||
                  sections.any(
                    (section) =>
                        section['kind'] == 'shared' &&
                        s(section['id']) == s(q['section_id']),
                  ),
            )
            .length
      : id == '__final__'
      ? questions
            .where(
              (q) =>
                  [
                    'attachment',
                    'attachments',
                    'file',
                  ].contains(s(q['type'])) ||
                  s(q['field_key']) == 'expected_salary',
            )
            .length
      : questions.where((q) {
          if (s(q['section_id']) != id) return false;
          if (jobOptionId == null) return true;
          final selectorId = s(jobSelector?['id']);
          final roleRules = <Record>[
            if (q['condition'] is Map)
              Map<String, dynamic>.from(q['condition'] as Map),
            ...((q['conditions'] as List?) ?? const []).whereType<Map>().map(
              (rule) => Map<String, dynamic>.from(rule),
            ),
          ].where((rule) => rule['question_id'] == selectorId).toList();
          return roleRules.isEmpty ||
              (q['condition_operator'] == 'any'
                  ? roleRules.any((rule) => rule['equals'] == jobOptionId)
                  : roleRules.every((rule) => rule['equals'] == jobOptionId));
        }).length;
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
    previewSelectedJobOptionId = jobRoutes.firstOrNull?.option['id'] as String?;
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
          leadingWidth: compact ? 48 : null,
          toolbarHeight: 76,
          backgroundColor: Colors.white,
          foregroundColor: const Color(0xff242a32),
          titleSpacing: 6,
          title: Row(
            children: [
              Image.asset(
                'assets/logo.png',
                width: compact ? (width < 420 ? 52 : 76) : 112,
                height: compact ? 22 : 30,
                fit: BoxFit.contain,
                semanticLabel: 'Ali Baba',
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: ar ? titleAr : titleEn,
                  textDirection: ar ? TextDirection.rtl : TextDirection.ltr,
                  maxLines: 1,
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    labelText: t('Form title', 'عنوان النموذج'),
                  ),
                  onChanged: (value) {
                    draft[ar ? 'title_ar' : 'title_en'] = value;
                    changed();
                  },
                ),
              ),
            ],
          ),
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
            if (compact &&
                width >= 360 &&
                !mobilePreview &&
                !mobileQuestionList)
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
            if (!compact)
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
              IconButton(
                tooltip: t('Save draft', 'حفظ المسودة'),
                onPressed: saving ? null : saveDraft,
                icon: const Icon(Icons.save_outlined),
              ),
            if (!wide && showPublish && width >= 420)
              IconButton(
                tooltip: hasPublishedNow && !localChanges
                    ? t('Resume receiving', 'استئناف الاستقبال')
                    : t('Publish', 'نشر'),
                onPressed: saving || publishing || !saved
                    ? null
                    : publishOrResume,
                icon: const Icon(Icons.publish_outlined),
              ),
            if (!wide)
              PopupMenuButton<String>(
                tooltip: t('Save and publish actions', 'إجراءات الحفظ والنشر'),
                onSelected: (value) {
                  if (value == 'undo') undo();
                  if (value == 'redo') redo();
                  if (value == 'save') saveDraft();
                  if (value == 'import') importVerifiedLegacyForm();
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
                    value: 'import',
                    child: Text(
                      t(
                        'Import verified form JSON',
                        'استيراد JSON موثق للنموذج',
                      ),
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
                  : questionsAndJobsTab(),
            ),
          ],
        ),
      ),
    );
  }
}
