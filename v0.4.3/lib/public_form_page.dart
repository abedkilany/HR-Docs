import 'dart:convert';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'forms_api.dart';
import 'model.dart';

class PublicFormPage extends StatefulWidget {
  const PublicFormPage({
    super.key,
    required this.formId,
    this.api,
    this.previewForm,
  });
  final String formId;
  final FormsApi? api;
  final Record? previewForm;
  @override
  State<PublicFormPage> createState() => _PublicFormPageState();
}

class _PublicFormPageState extends State<PublicFormPage> {
  late final api = widget.api ?? FormsApi();
  bool get _ownsApi => widget.api == null;
  Record? publication;
  final answers = <String, dynamic>{}, uploads = <String, List<XFile>>{};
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
    if (widget.previewForm != null) {
      setState(() {
        publication = {'version_id': 'preview', 'form': widget.previewForm};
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
    if (_ownsApi) api.close();
    super.dispose();
  }

  Future<void> load() async {
    if (widget.previewForm != null) {
      if (mounted)
        setState(() {
          publication = {'version_id': 'preview', 'form': widget.previewForm};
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
      final files = await openFiles(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'PDF and images',
            extensions: ['pdf', 'jpg', 'jpeg', 'png'],
          ),
        ],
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
        final bytes = await f.readAsBytes();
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
      final value = answers[s(q['id'])];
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
      if (mounted)
        setState(
          () => error = t(
            'Preview only. Save and publish to accept applications.',
            'هذه معاينة فقط. احفظ النموذج وانشره لاستقبال الطلبات.',
          ),
        );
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
    final title = '$label${required ? ' *' : ''}';
    if (['choice', 'select', 'yes_no'].contains(type)) {
      final opts = (q['options'] as List).cast<Record>();
      return DropdownButtonFormField<String>(
        initialValue: answers[id] as String?,
        decoration: InputDecoration(
          labelText: title,
          errorText: fieldErrors[id],
        ),
        items: [
          for (final o in opts)
            DropdownMenuItem(
              value: s(o['id']),
              child: Text(s(o[ar ? 'ar' : 'en'])),
            ),
        ],
        onChanged: busy ? null : (v) => changed(id, v),
      );
    }
    if (type == 'multi_choice') {
      final selected = (answers[id] as List?) ?? const [];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title),
          for (final option in (q['options'] as List).cast<Record>())
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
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
          if (fieldErrors[id] != null)
            Text(fieldErrors[id]!, style: const TextStyle(color: Colors.red)),
        ],
      );
    }
    if (type == 'rating') {
      final min = (q['min'] as int?) ?? 1, max = (q['max'] as int?) ?? 5;
      return DropdownButtonFormField<int>(
        initialValue: answers[id] as int?,
        decoration: InputDecoration(
          labelText: title,
          errorText: fieldErrors[id],
        ),
        items: [
          for (var value = min; value <= max; value++)
            DropdownMenuItem(value: value, child: Text('$value')),
        ],
        onChanged: busy ? null : (value) => changed(id, value),
      );
    }
    if (type == 'attachment' || type == 'attachments') {
      final files = uploads[id] ?? const <XFile>[];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          OutlinedButton.icon(
            onPressed: busy || choosingFile ? null : () => chooseFile(q),
            icon: const Icon(Icons.attach_file),
            label: Text(
              files.isEmpty
                  ? title
                  : t(
                      '${files.length} file(s) selected',
                      'تم اختيار ${files.length} ملف',
                    ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (choosingFile) const LinearProgressIndicator(),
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
          if (fieldErrors[id] != null)
            Text(fieldErrors[id]!, style: const TextStyle(color: Colors.red)),
        ],
      );
    }
    if (type == 'date') {
      return TextFormField(
        readOnly: true,
        initialValue: s(answers[id]),
        decoration: InputDecoration(
          labelText: title,
          errorText: fieldErrors[id],
          suffixIcon: const Icon(Icons.calendar_today),
        ),
        onTap: busy
            ? null
            : () async {
                final now = DateTime.now(),
                    d = await showDatePicker(
                      context: context,
                      initialDate: now,
                      firstDate: DateTime(1950),
                      lastDate: DateTime(2100),
                    );
                if (d != null) {
                  changed(
                    id,
                    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}',
                  );
                }
              },
      );
    }
    if (type == 'time')
      return TextFormField(
        readOnly: true,
        initialValue: s(answers[id]),
        decoration: InputDecoration(
          labelText: title,
          errorText: fieldErrors[id],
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
      );
    return TextFormField(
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
      decoration: InputDecoration(labelText: title, errorText: fieldErrors[id]),
      onChanged: (v) =>
          changed(id, type == 'number' ? (double.tryParse(v) ?? v) : v),
    );
  }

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
    final publicTheme = baseTheme.copyWith(
      colorScheme: baseTheme.colorScheme.copyWith(primary: primary),
      textTheme: family.isEmpty || family == 'default'
          ? baseTheme.textTheme
          : baseTheme.textTheme.apply(fontFamily: family),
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
            child: SingleChildScrollView(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 780),
                  child: Padding(
                    padding: EdgeInsets.all(width < 600 ? 16 : 32),
                    child: Card(
                      child: Padding(
                        padding: EdgeInsets.all(width < 600 ? 20 : 32),
                        child: publication == null
                            ? Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (error.isEmpty)
                                    const CircularProgressIndicator()
                                  else
                                    Text(error),
                                ],
                              )
                            : done
                            ? Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.check_circle_outline,
                                    color: Colors.green,
                                    size: 52,
                                  ),
                                  const SizedBox(height: 14),
                                  Text(
                                    t(
                                      'Application received',
                                      'تم استلام الطلب',
                                    ),
                                    style: Theme.of(
                                      context,
                                    ).textTheme.headlineSmall,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(t('Reference number', 'الرقم المرجعي')),
                                  SelectableText(
                                    reference,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleLarge,
                                  ),
                                ],
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (form['language'] == 'both' ||
                                      form['language'] == null)
                                    Align(
                                      alignment: AlignmentDirectional.centerEnd,
                                      child: TextButton(
                                        onPressed: busy
                                            ? null
                                            : () => setState(() => ar = !ar),
                                        child: Text(ar ? 'English' : 'العربية'),
                                      ),
                                    ),
                                  Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: validLogoUrl
                                        ? Image.network(
                                            logoUrl,
                                            height: 60,
                                            width: 150,
                                            fit: BoxFit.contain,
                                            headers: imageHeaders(logoUrl),
                                            errorBuilder: (_, __, ___) =>
                                                const SizedBox.shrink(),
                                          )
                                        : Image.asset(
                                            'assets/logo.png',
                                            height: 60,
                                            width: 150,
                                            fit: BoxFit.contain,
                                            errorBuilder: (_, __, ___) =>
                                                const SizedBox.shrink(),
                                          ),
                                  ),
                                  Text(
                                    s(
                                          form[ar ? 'title_ar' : 'title_en'],
                                        ).isEmpty
                                        ? s(form[ar ? 'title_en' : 'title_ar'])
                                        : s(form[ar ? 'title_ar' : 'title_en']),
                                    style: Theme.of(
                                      context,
                                    ).textTheme.headlineSmall,
                                  ),
                                  formImage(s(form['image_url'])),
                                  if (s(
                                    form[ar
                                        ? 'description_ar'
                                        : 'description_en'],
                                  ).isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: Text(
                                        s(
                                          form[ar
                                              ? 'description_ar'
                                              : 'description_en'],
                                        ),
                                      ),
                                    ),
                                  const SizedBox(height: 18),
                                  if (sections.length > 1) ...[
                                    LinearProgressIndicator(
                                      value:
                                          (currentSection + 1) /
                                          sections.length,
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      '${t('Page', 'صفحة')} ${currentSection + 1} ${t('of', 'من')} ${sections.length}',
                                      textAlign: TextAlign.end,
                                    ),
                                  ],
                                  if (sections.isNotEmpty) ...[
                                    formImage(
                                      s(sections[currentSection]['image_url']),
                                      height: 120,
                                    ),
                                    Text(
                                      s(
                                        sections[currentSection][ar
                                            ? 'title_ar'
                                            : 'title_en'],
                                      ),
                                      style: Theme.of(
                                        context,
                                      ).textTheme.titleLarge,
                                    ),
                                    if (s(
                                      sections[currentSection][ar
                                          ? 'description_ar'
                                          : 'description_en'],
                                    ).isNotEmpty)
                                      Text(
                                        s(
                                          sections[currentSection][ar
                                              ? 'description_ar'
                                              : 'description_en'],
                                        ),
                                      ),
                                    const SizedBox(height: 12),
                                  ],
                                  for (final q in sectionQuestions())
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 16,
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          formImage(
                                            s(q['image_url']),
                                            height: 105,
                                          ),
                                          field(q),
                                        ],
                                      ),
                                    ),
                                  if (s(
                                    form[ar ? 'privacy_ar' : 'privacy_en'],
                                  ).isNotEmpty) ...[
                                    Card(
                                      color: const Color(0xfffafbfc),
                                      child: Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              t(
                                                'Privacy notice',
                                                'إشعار الخصوصية',
                                              ),
                                              style: Theme.of(
                                                context,
                                              ).textTheme.titleMedium,
                                            ),
                                            const SizedBox(height: 6),
                                            Text(
                                              s(
                                                form[ar
                                                    ? 'privacy_ar'
                                                    : 'privacy_en'],
                                              ),
                                            ),
                                            CheckboxListTile(
                                              contentPadding: EdgeInsets.zero,
                                              value: privacyAccepted,
                                              onChanged: busy
                                                  ? null
                                                  : (v) => setState(
                                                      () => privacyAccepted =
                                                          v == true,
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
                                    ),
                                  ],
                                  if (error.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 12,
                                      ),
                                      child: Text(
                                        error,
                                        style: const TextStyle(
                                          color: Colors.red,
                                        ),
                                      ),
                                    ),
                                  if (busy) ...[
                                    const SizedBox(height: 8),
                                    const LinearProgressIndicator(),
                                    const SizedBox(height: 6),
                                    Text(
                                      t(
                                        'Uploading attachments and saving application…',
                                        'جارٍ رفع المرفقات وحفظ الطلب…',
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                  ],
                                  LayoutBuilder(
                                    builder: (context, constraints) {
                                      final previous = sectionHistory.isEmpty
                                          ? null
                                          : OutlinedButton.icon(
                                              onPressed: busy
                                                  ? null
                                                  : previousSection,
                                              icon: const Icon(
                                                Icons.arrow_back,
                                              ),
                                              label: Text(t('Back', 'السابق')),
                                            );
                                      final next = !lastSection
                                          ? FilledButton.icon(
                                              onPressed: busy
                                                  ? null
                                                  : nextSection,
                                              icon: const Icon(
                                                Icons.arrow_forward,
                                              ),
                                              label: Text(
                                                t('Continue', 'متابعة'),
                                              ),
                                            )
                                          : FilledButton(
                                              onPressed: busy ? null : submit,
                                              child: Text(
                                                busy
                                                    ? t(
                                                        'Sending…',
                                                        'جارٍ الإرسال…',
                                                      )
                                                    : t(
                                                        'Submit application',
                                                        'إرسال الطلب',
                                                      ),
                                              ),
                                            );
                                      if (constraints.maxWidth < 420) {
                                        return Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            if (previous != null) previous,
                                            next,
                                          ],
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
                                ],
                              ),
                      ),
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
