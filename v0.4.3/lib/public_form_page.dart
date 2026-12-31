import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'form_file_picker.dart';
import 'forms_api.dart';
import 'model.dart';

class PublicFormPage extends StatefulWidget {
  const PublicFormPage({
    super.key,
    required this.formId,
    this.api,
    this.previewForm,
    this.initialPreviewAnswers = const {},
  });
  final String formId;
  final FormsApi? api;
  final Record? previewForm;
  final Map<String, dynamic> initialPreviewAnswers;
  @override
  State<PublicFormPage> createState() => _PublicFormPageState();
}

class _PublicFormPageState extends State<PublicFormPage> {
  late final api = widget.api ?? FormsApi();
  bool get _ownsApi => widget.api == null;
  Record? publication;
  final answers = <String, dynamic>{},
      uploads = <String, List<FormUploadFile>>{};
  final dateControllers = <String, TextEditingController>{};
  bool busy = false,
      ar = true,
      done = false,
      choosingFile = false,
      privacyAccepted = false;
  int currentSection = 0;
  final List<int> sectionHistory = [];
  final fieldErrors = <String, String>{};
  String error = '', reference = '', requestKey = uuid();
  String? pendingLanguage;
  Record get form => publication!['form'] as Record;
  List<Record> get sections =>
      ((form['sections'] as List?) ?? const []).cast<Record>();
  List<Record> get questions => (form['questions'] as List).cast<Record>();
  List<Record> sectionQuestions([int? index]) {
    if (sections.isEmpty) return questions.where(visible).toList();
    final page = index ?? currentSection, sectionId = sections[page]['id'];
    return questions
        .where(
          (q) =>
              (q['section_id'] == sectionId ||
                  (q['section_id'] == null && page == 0)) &&
              visible(q),
        )
        .toList();
  }

  int? nextSectionIndex([int? index]) {
    if (sections.isEmpty) return null;
    final from = index ?? currentSection;
    final routes = (sections[from]['transitions'] as List?) ?? const [];
    for (final route in routes) {
      final answer = answers[s(route['question_id'])];
      final matches = answer is List
          ? answer.contains(route['equals'])
          : answer == route['equals'];
      if (matches) {
        final target = sections.indexWhere(
          (item) => item['id'] == route['target_section_id'],
        );
        if (target > from) return target;
      }
    }
    if (sections[from]['terminal'] == true) return null;
    return from + 1 < sections.length ? from + 1 : null;
  }

  bool get lastSection => sections.isEmpty || nextSectionIndex() == null;
  String t(String e, String a) => ar ? a : e;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(covariant PublicFormPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.previewForm != null &&
        !identical(oldWidget.previewForm, widget.previewForm)) {
      setState(() {
        publication = {'version_id': 'preview', 'form': widget.previewForm};
        answers
          ..clear()
          ..addAll(widget.initialPreviewAnswers);
        ar = s(widget.previewForm?['language']) != 'en' && ar;
        if (sections.isEmpty) {
          currentSection = 0;
          sectionHistory.clear();
        } else if (currentSection >= sections.length) {
          currentSection = sections.length - 1;
        }
      });
    }
  }

  @override
  void dispose() {
    for (final controller in dateControllers.values) {
      controller.dispose();
    }
    if (_ownsApi) api.close();
    super.dispose();
  }

  DateTime? parseDateInput(String raw) {
    final value = raw.trim();
    final iso = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(value);
    final localized = RegExp(
      r'^(\d{1,2})[/.\-](\d{1,2})[/.\-](\d{4})$',
    ).firstMatch(value);
    if (iso == null && localized == null) return null;
    final year = int.parse((iso ?? localized)!.group(iso != null ? 1 : 3)!);
    final first = int.parse((iso ?? localized)!.group(iso != null ? 2 : 1)!);
    final second = int.parse((iso ?? localized)!.group(iso != null ? 3 : 2)!);
    final month = iso != null ? first : (ar ? second : first);
    final day = iso != null ? second : (ar ? first : second);
    final date = DateTime(year, month, day);
    if (date.year != year || date.month != month || date.day != day)
      return null;
    return date;
  }

  String isoDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  Future<void> load() async {
    if (widget.previewForm != null) {
      if (mounted)
        setState(() {
          publication = {'version_id': 'preview', 'form': widget.previewForm};
          answers
            ..clear()
            ..addAll(widget.initialPreviewAnswers);
          ar = s(widget.previewForm?['language']) != 'en';
        });
      return;
    }
    try {
      final r = await api.get('public/forms/${widget.formId}');
      if (mounted)
        setState(() {
          publication = r;
          ar = s((r['form'] as Map?)?['language']) != 'en';
        });
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    }
  }

  void changed(String key, dynamic value) {
    setState(() {
      answers[key] = value;
      for (final q in (form['questions'] as List).cast<Record>()) {
        if ((q['condition'] is Map ||
                ((q['conditions'] as List?)?.isNotEmpty ?? false)) &&
            !visible(q)) {
          answers.remove(s(q['id']));
          uploads.remove(s(q['id']));
          pendingFiles.removeWhere((_, file) => file['question_id'] == q['id']);
        }
      }
      requestKey = uuid();
      pendingLanguage = null;
      fieldErrors.remove(key);
      error = '';
    });
  }

  bool visible(Record q) {
    final rules = [
      ...(q['condition'] is Map ? [q['condition']] : const []),
      ...((q['conditions'] as List?) ?? const []),
    ];
    if (rules.isEmpty) return true;
    final matches = rules.map((rule) {
      final value = answers[s(rule['question_id'])];
      return value is List
          ? value.contains(rule['equals'])
          : value == rule['equals'];
    }).toList();
    return q['condition_operator'] == 'any'
        ? matches.any((value) => value)
        : matches.every((value) => value);
  }

  bool visitedSectionQuestion(Record q) {
    if (sections.isEmpty) return true;
    final visited = {...sectionHistory, currentSection};
    final questionSection = q['section_id'];
    final index = questionSection == null
        ? 0
        : sections.indexWhere((section) => section['id'] == questionSection);
    return index >= 0 && visited.contains(index);
  }

  Future<void> chooseFile(Record q) async {
    try {
      setState(() => choosingFile = true);
      final files = await pickFormUploadFiles(
        multiple: q['type'] == 'attachments',
      );
      if (files.isEmpty) return;
      final selectedFiles = q['type'] == 'attachments'
          ? files
          : files.take(1).toList();
      final existingQuestionFiles = pendingFiles.entries
          .where((entry) => entry.value['question_id'] == q['id'])
          .map((entry) => entry.key)
          .toList();
      final otherFileCount = pendingFiles.length - existingQuestionFiles.length;
      if (otherFileCount + selectedFiles.length > 12)
        throw StateError('A maximum of 12 attachments is allowed.');
      for (final key in existingQuestionFiles) pendingFiles.remove(key);
      final values = <Record>[];
      for (final f in selectedFiles) {
        final bytes = f.bytes;
        if (bytes.length > 10 * 1024 * 1024)
          throw StateError('Each file must be 10 MiB or smaller.');
        final mime = f.name.toLowerCase().endsWith('.pdf')
            ? 'application/pdf'
            : f.name.toLowerCase().endsWith('.png')
            ? 'image/png'
            : 'image/jpeg';
        final id = uuid();
        values.add({
          'id': id,
          'question_id': s(q['id']),
          'name': f.name,
          'mime': mime,
          'data': base64Encode(bytes),
        });
        uploads.putIfAbsent(s(q['id']), () => []).add(f);
      }
      setState(() {
        answers[s(q['id'])] = q['type'] == 'attachments'
            ? values.map((item) => {'id': item['id']}).toList()
            : {'id': values.first['id']};
        requestKey = uuid();
        pendingLanguage = null;
        error = '';
      });
      if (q['type'] != 'attachments') uploads[s(q['id'])] = selectedFiles;
      for (final file in values) pendingFiles[s(file['id'])] = file;
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    } finally {
      if (mounted) setState(() => choosingFile = false);
    }
  }

  final pendingFiles = <String, Record>{};
  bool validateRequired(List<Record> candidates) {
    for (final q in candidates) {
      final id = s(q['id']), value = answers[id];
      if (q['required'] == true &&
          (value == null || value == '' || (value is List && value.isEmpty))) {
        setState(
          () => error = t(
            'Complete the required questions on this page.',
            'أكمل الأسئلة الإلزامية في هذه الصفحة.',
          ),
        );
        return false;
      }
      if (s(q['type']) == 'date' && value != null && s(value).isNotEmpty) {
        final parsed = parseDateInput(s(value));
        if (parsed == null) {
          setState(() {
            fieldErrors[id] = t(
              'Enter a valid date, for example 1995-08-24.',
              'أدخل تاريخاً صحيحاً، مثال: 1995-08-24.',
            );
            error = t(
              'Correct the date field before continuing.',
              'صحح حقل التاريخ قبل المتابعة.',
            );
          });
          return false;
        }
        answers[id] = isoDate(parsed);
      }
    }
    return true;
  }

  void nextSection() {
    if (!validateRequired(sectionQuestions())) return;
    final next = nextSectionIndex();
    if (next != null)
      setState(() {
        sectionHistory.add(currentSection);
        currentSection = next;
        error = '';
      });
  }

  void previousSection() {
    if (sectionHistory.isNotEmpty)
      setState(() {
        currentSection = sectionHistory.removeLast();
        error = '';
      });
  }

  Future<void> submit() async {
    if (widget.previewForm != null) {
      if (mounted) setState(() => done = true);
      return;
    }
    final invalid = <String, String>{};
    for (final q in questions.where(
      (q) => visitedSectionQuestion(q) && visible(q),
    )) {
      final key = s(q['id']), value = answers[key], type = s(q['type']);
      if (value == null || value == '' || (value is List && value.isEmpty)) {
        if (q['required'] == true)
          invalid[key] = t('This answer is required.', 'هذه الإجابة مطلوبة.');
        continue;
      }
      if (type == 'email' &&
          (value is! String ||
              !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value)))
        invalid[key] = t(
          'Enter a valid email address.',
          'أدخل بريداً إلكترونياً صحيحاً.',
        );
      if (type == 'phone' &&
          (value is! String ||
              !RegExp(r'^\+?[0-9 ()-]{6,30}$').hasMatch(value)))
        invalid[key] = t(
          'Enter a valid phone number.',
          'أدخل رقم هاتف صحيحاً.',
        );
      if (type == 'number' &&
          (value is! num ||
              !value.isFinite ||
              (q['min'] is num && value < q['min']) ||
              (q['max'] is num && value > q['max'])))
        invalid[key] = t(
          'Enter a number in the allowed range.',
          'أدخل رقماً ضمن الحدود المسموح بها.',
        );
      if (type == 'rating' &&
          (value is! int ||
              value < ((q['min'] as int?) ?? 1) ||
              value > ((q['max'] as int?) ?? 5)))
        invalid[key] = t(
          'Choose a rating in the allowed range.',
          'اختر تقييماً ضمن الحدود المسموح بها.',
        );
    }
    if (invalid.isNotEmpty) {
      setState(() {
        fieldErrors
          ..clear()
          ..addAll(invalid);
        error = t('Review the highlighted answers.', 'راجع الإجابات المحددة.');
      });
      return;
    }
    final privacy = s(form[ar ? 'privacy_ar' : 'privacy_en']);
    if (privacy.isNotEmpty && !privacyAccepted) {
      setState(
        () => error = t(
          'Please acknowledge the privacy notice.',
          'يرجى الإقرار بإشعار الخصوصية.',
        ),
      );
      return;
    }
    setState(() => busy = true);
    pendingLanguage ??= ar ? 'ar' : 'en';
    try {
      final r = await api.post(
        'public/forms/${form['id']}/versions/${publication!['version_id']}/submit',
        {
          'request_key': requestKey,
          'language': pendingLanguage,
          'answers': answers,
          'files': pendingFiles.values.toList(),
        },
      );
      if (mounted) {
        setState(() {
          done = true;
          reference = s(r['reference']);
          error = '';
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget formImage(String value, {double height = 150}) {
    final url = value.trim();
    if (url.isEmpty) return const SizedBox.shrink();
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return const SizedBox.shrink();
    }
    final sameOrigin = uri.origin == api.uri('').origin;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.network(
          url,
          height: height,
          width: double.infinity,
          fit: BoxFit.cover,
          headers: sameOrigin ? const {'X-HR-Request': '1'} : null,
          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
        ),
      ),
    );
  }

  Map<String, String>? imageHeaders(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    return uri.origin == api.uri('').origin
        ? const {'X-HR-Request': '1'}
        : null;
  }

  Color brandColor(dynamic value, Color fallback) {
    final raw = s(value);
    if (!RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(raw)) return fallback;
    return Color(0xff000000 | int.parse(raw.substring(1), radix: 16));
  }

  Widget field(Record q) {
    final id = s(q['id']),
        label = s(q[ar ? 'label_ar' : 'label_en']),
        type = s(q['type']),
        required = q['required'] == true;
    final help = s(q['description']);
    Widget framed(Widget control) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RichText(
          text: TextSpan(
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: const Color(0xff25272c),
              fontWeight: FontWeight.w700,
            ),
            children: [
              TextSpan(text: label),
              if (required)
                const TextSpan(
                  text: ' *',
                  style: TextStyle(color: Color(0xffe31b23)),
                ),
            ],
          ),
        ),
        const SizedBox(height: 7),
        control,
        if (help.isNotEmpty) ...[
          const SizedBox(height: 5),
          Text(
            help,
            style: const TextStyle(fontSize: 12, color: Color(0xff626974)),
          ),
        ],
      ],
    );
    final errorText = fieldErrors[id];
    final inputDecoration = InputDecoration(
      hintText: s(q[ar ? 'placeholder_ar' : 'placeholder_en']),
      errorText: errorText,
    );
    if (['choice', 'select', 'yes_no'].contains(type)) {
      final opts = (q['options'] as List).cast<Record>();
      String optionLabel(Record option) => s(option[ar ? 'ar' : 'en']);
      return framed(
        DropdownButtonFormField<String>(
          initialValue: answers[id] as String?,
          isExpanded: true,
          decoration: inputDecoration.copyWith(
            hintText: t('Choose an option', 'اختر إجابة'),
          ),
          selectedItemBuilder: (context) => [
            for (final option in opts)
              Align(
                alignment: ar ? Alignment.centerRight : Alignment.centerLeft,
                child: Text(
                  optionLabel(option),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          items: [
            for (final o in opts)
              DropdownMenuItem(
                value: s(o['id']),
                child: Text(
                  optionLabel(o),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: busy ? null : (v) => changed(id, v),
        ),
      );
    }
    if (type == 'multi_choice') {
      final selected = (answers[id] as List?) ?? const [];
      return framed(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final option in (q['options'] as List).cast<Record>()) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: selected.contains(option['id'])
                      ? const Color(0xfffff7f7)
                      : Colors.white,
                  border: Border.all(
                    color: selected.contains(option['id'])
                        ? const Color(0xffe31b23)
                        : const Color(0xffdfe2e7),
                  ),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: CheckboxListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  title: Text(s(option[ar ? 'ar' : 'en'])),
                  value: selected.contains(option['id']),
                  onChanged: busy
                      ? null
                      : (value) {
                          final next = selected.toList();
                          value == true
                              ? next.add(option['id'])
                              : next.remove(option['id']);
                          changed(id, next);
                        },
                ),
              ),
            ],
            if (errorText != null)
              Text(errorText, style: const TextStyle(color: Color(0xffb42318))),
          ],
        ),
      );
    }
    if (type == 'rating') {
      final min = (q['min'] as int?) ?? 1, max = (q['max'] as int?) ?? 5;
      return framed(
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var value = min; value <= max; value++)
              ChoiceChip(
                label: Text('$value'),
                selected: answers[id] == value,
                onSelected: busy ? null : (_) => changed(id, value),
              ),
            if (errorText != null)
              Text(errorText, style: const TextStyle(color: Color(0xffb42318))),
          ],
        ),
      );
    }
    if (type == 'attachment' || type == 'attachments') {
      final files = uploads[id] ?? const <FormUploadFile>[];
      return framed(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CustomPaint(
              foregroundPainter: const _DashedUploadBorder(
                color: Color(0xffcbd0d7),
                radius: 10,
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: busy || choosingFile ? null : () => chooseFile(q),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 82),
                  padding: const EdgeInsets.all(15),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.upload_file_outlined,
                        color: Color(0xff6e7680),
                        size: 24,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              files.isEmpty
                                  ? t('Choose a file', 'اختر ملفاً')
                                  : t(
                                      '${files.length} file(s) selected',
                                      'تم اختيار ${files.length} ملف',
                                    ),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              files.isEmpty
                                  ? t(
                                      'PDF or image · up to 10 MB each',
                                      'PDF أو صورة · حتى 10 MB لكل ملف',
                                    )
                                  : files.map((file) => file.name).join(', '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xff626974),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (choosingFile) ...[
              const SizedBox(height: 8),
              const LinearProgressIndicator(),
            ],
            for (final file in files)
              ListTile(
                dense: true,
                leading: const Icon(Icons.description_outlined),
                title: Text(
                  file.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  tooltip: t('Remove', 'إزالة'),
                  onPressed: busy
                      ? null
                      : () {
                          setState(() => uploads[id]?.remove(file));
                          final removed = pendingFiles.entries
                              .where(
                                (entry) =>
                                    entry.value['name'] == file.name &&
                                    entry.value['question_id'] == id,
                              )
                              .map((entry) => entry.key)
                              .firstOrNull;
                          if (removed != null) pendingFiles.remove(removed);
                          if (type == 'attachments') {
                            answers[id] = pendingFiles.values
                                .where((item) => item['question_id'] == id)
                                .map((item) => {'id': item['id']})
                                .toList();
                          } else {
                            answers.remove(id);
                          }
                          requestKey = uuid();
                        },
                  icon: const Icon(Icons.close),
                ),
              ),
            if (errorText != null)
              Text(errorText, style: const TextStyle(color: Color(0xffb42318))),
          ],
        ),
      );
    }
    if (type == 'date') {
      final controller = dateControllers.putIfAbsent(
        id,
        () => TextEditingController(text: s(answers[id])),
      );
      return framed(
        TextFormField(
          controller: controller,
          keyboardType: TextInputType.datetime,
          decoration: inputDecoration.copyWith(
            hintText: t('YYYY-MM-DD or MM/DD/YYYY', 'YYYY-MM-DD أو DD/MM/YYYY'),
            suffixIcon: IconButton(
              tooltip: t('Choose date', 'اختر التاريخ'),
              icon: const Icon(Icons.calendar_today),
              onPressed: busy
                  ? null
                  : () async {
                      final now = DateTime.now();
                      final entered = parseDateInput(controller.text);
                      final initial =
                          entered != null &&
                              entered.year >= 1900 &&
                              entered.year <= 2100
                          ? entered
                          : (q['field_key'] == 'birth_date'
                                ? DateTime(2000)
                                : now);
                      final selected = await showDatePicker(
                        context: context,
                        initialDate: initial,
                        firstDate: DateTime(1900),
                        lastDate: DateTime(2100),
                      );
                      if (selected != null) {
                        final normalized = isoDate(selected);
                        controller.value = TextEditingValue(
                          text: normalized,
                          selection: TextSelection.collapsed(
                            offset: normalized.length,
                          ),
                        );
                        changed(id, normalized);
                      }
                    },
            ),
          ),
          onChanged: busy
              ? null
              : (value) {
                  final parsed = parseDateInput(value);
                  changed(id, parsed == null ? value : isoDate(parsed));
                },
        ),
      );
    }
    if (type == 'time') {
      return framed(
        TextFormField(
          readOnly: true,
          initialValue: s(answers[id]),
          decoration: inputDecoration.copyWith(
            suffixIcon: const Icon(Icons.schedule),
          ),
          onTap: busy
              ? null
              : () async {
                  final selected = await showTimePicker(
                    context: context,
                    initialTime: TimeOfDay.now(),
                  );
                  if (selected != null)
                    changed(
                      id,
                      '${selected.hour.toString().padLeft(2, '0')}:${selected.minute.toString().padLeft(2, '0')}',
                    );
                },
        ),
      );
    }
    return framed(
      TextFormField(
        initialValue: s(answers[id]),
        keyboardType: type == 'number'
            ? TextInputType.number
            : type == 'text' || type == 'long_text'
            ? TextInputType.multiline
            : type == 'email'
            ? TextInputType.emailAddress
            : type == 'phone'
            ? TextInputType.phone
            : TextInputType.text,
        maxLines: type == 'long_text' ? 5 : 1,
        decoration: inputDecoration,
        onChanged: (v) =>
            changed(id, type == 'number' ? (double.tryParse(v) ?? v) : v),
      ),
    );
  }

  Widget _applicationCard(
    BuildContext context, {
    required double width,
    required bool validLogoUrl,
    required String logoUrl,
    required Color primary,
  }) {
    final title = s(form[ar ? 'title_ar' : 'title_en']).isEmpty
        ? s(form[ar ? 'title_en' : 'title_ar'])
        : s(form[ar ? 'title_ar' : 'title_en']);
    final description = s(form[ar ? 'description_ar' : 'description_en']);
    final activeQuestions = sectionQuestions();
    final cardPadding = width < 600 ? 20.0 : 38.0;
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xffe1e4e8)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0c25272c),
            blurRadius: 22,
            offset: Offset(0, 5),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 5,
            child: Row(
              children: [
                Expanded(flex: 4, child: ColoredBox(color: primary)),
                const Expanded(
                  flex: 1,
                  child: ColoredBox(color: Color(0xfff0bf15)),
                ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              cardPadding,
              width < 600 ? 18 : 24,
              cardPadding,
              cardPadding,
            ),
            child: done
                ? _successContent(context)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: validLogoUrl
                                  ? Image.network(
                                      logoUrl,
                                      height: 48,
                                      width: 166,
                                      fit: BoxFit.contain,
                                      headers: imageHeaders(logoUrl),
                                      errorBuilder: (_, __, ___) =>
                                          const SizedBox.shrink(),
                                    )
                                  : Image.asset(
                                      'assets/logo.png',
                                      height: 48,
                                      width: 166,
                                      fit: BoxFit.contain,
                                      errorBuilder: (_, __, ___) =>
                                          const SizedBox.shrink(),
                                    ),
                            ),
                          ),
                          if (form['language'] == 'both' ||
                              form['language'] == null)
                            OutlinedButton(
                              onPressed: busy
                                  ? null
                                  : () => setState(() => ar = !ar),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xff25272c),
                                side: const BorderSide(
                                  color: Color(0xffdfe2e7),
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              child: Text(ar ? 'English' : 'العربية'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 22),
                      formImage(s(form['image_url']), height: 190),
                      if (s(form['image_url']).isNotEmpty)
                        const SizedBox(height: 18),
                      Text(
                        t('APPLICATION FORM', 'نموذج التقديم'),
                        style: const TextStyle(
                          color: Color(0xffe31b23),
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.1,
                        ),
                      ),
                      const SizedBox(height: 7),
                      Text(
                        title,
                        style: Theme.of(context).textTheme.headlineMedium
                            ?.copyWith(
                              color: const Color(0xff25272c),
                              fontWeight: FontWeight.w800,
                              height: 1.2,
                            ),
                      ),
                      if (description.isNotEmpty) ...[
                        const SizedBox(height: 9),
                        Text(
                          description,
                          style: const TextStyle(
                            color: Color(0xff626974),
                            height: 1.55,
                          ),
                        ),
                      ],
                      const SizedBox(height: 22),
                      if (sections.length > 1) ...[
                        Row(
                          children: [
                            Expanded(
                              child: LinearProgressIndicator(
                                value: (currentSection + 1) / sections.length,
                                minHeight: 5,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(
                              '${currentSection + 1} / ${sections.length}',
                              style: const TextStyle(
                                color: Color(0xff626974),
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                      ],
                      if (sections.isNotEmpty) ...[
                        if (s(sections[currentSection]['image_url']).isNotEmpty)
                          formImage(
                            s(sections[currentSection]['image_url']),
                            height: 130,
                          ),
                        Text(
                          s(
                            sections[currentSection][ar
                                ? 'title_ar'
                                : 'title_en'],
                          ),
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        if (s(
                          sections[currentSection][ar
                              ? 'description_ar'
                              : 'description_en'],
                        ).isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4, bottom: 12),
                            child: Text(
                              s(
                                sections[currentSection][ar
                                    ? 'description_ar'
                                    : 'description_en'],
                              ),
                              style: const TextStyle(color: Color(0xff626974)),
                            ),
                          ),
                      ],
                      if (activeQuestions.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 20),
                          child: Text(
                            t(
                              'No questions are available on this page.',
                              'لا توجد أسئلة في هذه الصفحة.',
                            ),
                            textAlign: TextAlign.center,
                          ),
                        )
                      else
                        LayoutBuilder(
                          builder: (context, fieldConstraints) {
                            final fieldsWidth = fieldConstraints.maxWidth;
                            final twoColumns = fieldsWidth >= 600;
                            final fullWidthTypes = {
                              'choice',
                              'select',
                              'yes_no',
                              'long_text',
                              'multi_choice',
                              'attachment',
                              'attachments',
                            };
                            return Wrap(
                              spacing: 18,
                              runSpacing: 24,
                              children: [
                                for (final q in activeQuestions) ...[
                                  (() {
                                    final type = s(q['type']);
                                    final label = s(
                                      q[ar ? 'label_ar' : 'label_en'],
                                    );
                                    final longLabel =
                                        label.runes.length > 54 ||
                                        label.contains('\n');
                                    final options =
                                        (q['options'] as List?) ?? const [];
                                    final longOption = options.any((option) {
                                      final value = s(
                                        (option as Map)[ar ? 'ar' : 'en'],
                                      );
                                      return value.runes.length > 48 ||
                                          value.contains('\n');
                                    });
                                    final fullWidth =
                                        !twoColumns ||
                                        fullWidthTypes.contains(type) ||
                                        longLabel ||
                                        longOption;
                                    return SizedBox(
                                      key: ValueKey<String>(
                                        'public-question-${s(q['id'])}',
                                      ),
                                      width: fullWidth
                                          ? fieldsWidth
                                          : fieldsWidth / 2 - 14,
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          if (s(q['image_url']).isNotEmpty) ...[
                                            formImage(
                                              s(q['image_url']),
                                              height: 105,
                                            ),
                                            const SizedBox(height: 8),
                                          ],
                                          field(q),
                                        ],
                                      ),
                                    );
                                  })(),
                                ],
                              ],
                            );
                          },
                        ),
                      if (s(
                        form[ar ? 'privacy_ar' : 'privacy_en'],
                      ).isNotEmpty) ...[
                        const SizedBox(height: 22),
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: const Color(0xfff7f8fa),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xffe1e4e8)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                t('Privacy notice', 'إشعار الخصوصية'),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 7),
                              Text(
                                s(form[ar ? 'privacy_ar' : 'privacy_en']),
                                style: const TextStyle(height: 1.5),
                              ),
                              CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                value: privacyAccepted,
                                onChanged: busy
                                    ? null
                                    : (v) => setState(
                                        () => privacyAccepted = v == true,
                                      ),
                                title: Text(
                                  t(
                                    'I have read this notice.',
                                    'قرأت هذا الإشعار.',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (error.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xfffff1f0),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            error,
                            style: const TextStyle(color: Color(0xffb42318)),
                          ),
                        ),
                      ],
                      if (busy) ...[
                        const SizedBox(height: 14),
                        const LinearProgressIndicator(minHeight: 3),
                        const SizedBox(height: 8),
                        Text(
                          t(
                            'Uploading attachments and saving application…',
                            'جارٍ رفع المرفقات وحفظ الطلب…',
                          ),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Color(0xff626974),
                            fontSize: 12,
                          ),
                        ),
                      ],
                      const SizedBox(height: 24),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final previous = sectionHistory.isEmpty
                              ? null
                              : OutlinedButton.icon(
                                  onPressed: busy ? null : previousSection,
                                  icon: const Icon(Icons.arrow_back),
                                  label: Text(t('Back', 'السابق')),
                                );
                          final next = !lastSection
                              ? FilledButton.icon(
                                  onPressed: busy ? null : nextSection,
                                  icon: const Icon(Icons.arrow_forward),
                                  label: Text(t('Continue', 'متابعة')),
                                )
                              : FilledButton(
                                  onPressed: busy ? null : submit,
                                  child: Text(
                                    busy
                                        ? t('Sending…', 'جارٍ الإرسال…')
                                        : t(
                                            'Submit application',
                                            'إرسال الطلب',
                                          ),
                                  ),
                                );
                          if (constraints.maxWidth < 420) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [if (previous != null) previous, next],
                            );
                          }
                          return Row(
                            children: [
                              if (previous != null) previous,
                              const Spacer(),
                              next,
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 24),
                      const Divider(height: 1),
                      const SizedBox(height: 14),
                      Text(
                        t(
                          'Ali Baba Recruitment · Your information is handled securely.',
                          'علي بابا للتوظيف · تُعالج معلوماتك بسرية وأمان.',
                        ),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Color(0xff7a818b),
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _successContent(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 12),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const CircleAvatar(
          radius: 34,
          backgroundColor: Color(0xffe8f5ed),
          child: Icon(Icons.check_rounded, color: Color(0xff18864b), size: 38),
        ),
        const SizedBox(height: 18),
        Text(
          widget.previewForm == null
              ? t('Application received', 'تم استلام الطلب')
              : t('Preview complete', 'اكتملت المعاينة'),
          style: Theme.of(
            context,
          ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Text(
          widget.previewForm == null
              ? t(
                  'Thank you. Your application has been submitted.',
                  'شكراً لك، تم إرسال طلبك بنجاح.',
                )
              : t(
                  'No real application was sent.',
                  'لم يتم إرسال أي طلب حقيقي.',
                ),
          textAlign: TextAlign.center,
          style: const TextStyle(color: Color(0xff626974)),
        ),
        if (widget.previewForm == null) ...[
          const SizedBox(height: 22),
          Text(
            t('REFERENCE NUMBER', 'الرقم المرجعي'),
            style: const TextStyle(
              color: Color(0xff626974),
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1,
            ),
          ),
          const SizedBox(height: 7),
          SelectableText(
            reference,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w800,
              color: const Color(0xffe31b23),
            ),
          ),
        ] else ...[
          const SizedBox(height: 20),
          OutlinedButton.icon(
            onPressed: () => setState(() {
              done = false;
              currentSection = 0;
              sectionHistory.clear();
              answers
                ..clear()
                ..addAll(widget.initialPreviewAnswers);
              requestKey = uuid();
            }),
            icon: const Icon(Icons.restart_alt),
            label: Text(t('Start over', 'ابدأ من جديد')),
          ),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final branding = publication?['form'] is Map
        ? ((publication!['form'] as Map)['branding'] as Map? ?? const {})
        : const {};
    final primary = brandColor(
      branding['primary_color'],
      Theme.of(context).colorScheme.primary,
    );
    final background = brandColor(
      branding['background_color'],
      const Color(0xfff5f6f8),
    );
    final family = s(branding['font_family']);
    final baseTheme = Theme.of(context);
    final effectiveFamily = family.isNotEmpty && family != 'default'
        ? family
        : (kIsWeb ? 'NotoSansArabic' : null);
    final publicTheme = baseTheme.copyWith(
      colorScheme: baseTheme.colorScheme.copyWith(primary: primary),
      textTheme: effectiveFamily == null
          ? baseTheme.textTheme
          : baseTheme.textTheme.apply(fontFamily: effectiveFamily),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 15,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: Color(0xffcfd4dc)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: Color(0xffcfd4dc)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: BorderSide(color: primary, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: Color(0xffc62828)),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: Color(0xffc62828), width: 1.5),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: Colors.white,
          minimumSize: const Size(0, 48),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          textStyle: TextStyle(
            fontFamily: effectiveFamily,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
    final logoUrl = s(branding['logo_url']);
    final logoUri = Uri.tryParse(logoUrl);
    final validLogoUrl =
        logoUri != null &&
        logoUri.hasScheme &&
        logoUri.host.isNotEmpty &&
        (logoUri.scheme == 'https' || logoUri.scheme == 'http');
    return Theme(
      data: publicTheme,
      child: Directionality(
        textDirection: ar ? TextDirection.rtl : TextDirection.ltr,
        child: Scaffold(
          backgroundColor: background,
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, viewport) => SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: width < 600 ? 14 : 28,
                  vertical: width < 600 ? 18 : 32,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 740),
                    child: publication == null
                        ? Padding(
                            padding: const EdgeInsets.all(48),
                            child: error.isEmpty
                                ? const Center(
                                    child: CircularProgressIndicator(),
                                  )
                                : Text(error, textAlign: TextAlign.center),
                          )
                        : _applicationCard(
                            context,
                            width: viewport.maxWidth
                                .clamp(0.0, 740.0)
                                .toDouble(),
                            validLogoUrl: validLogoUrl,
                            logoUrl: logoUrl,
                            primary: primary,
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DashedUploadBorder extends CustomPainter {
  const _DashedUploadBorder({required this.color, required this.radius});
  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
      );
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end = (distance + 6).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += 10;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedUploadBorder oldDelegate) =>
      oldDelegate.color != color || oldDelegate.radius != radius;
}
