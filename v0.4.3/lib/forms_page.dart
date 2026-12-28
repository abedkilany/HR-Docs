import 'dart:convert';
import 'dart:async';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'package:url_launcher/url_launcher.dart';
import 'app_config.dart';
import 'forms_api.dart';
import 'model.dart';
import 'store.dart';
import 'profile.dart';

class FormsAdminPage extends StatefulWidget {
  const FormsAdminPage({super.key, required this.ar, required this.store});
  final WorkspaceStore store;
  final bool ar;
  @override
  State<FormsAdminPage> createState() => _FormsAdminPageState();
}

class _FormsAdminPageState extends State<FormsAdminPage> {
  late final api = FormsApi(
    authorizationToken: widget.store.google.authorizationToken,
  );
  List<Record> forms = [], inbox = [];
  final converting = <String>{};
  bool _storeReady = false;
  Timer? refreshTimer;
  bool busy = false;
  String error = '';
  bool get ar => widget.ar;
  String t(String en, String ar) => this.ar ? ar : en;
  @override
  void initState() {
    super.initState();
    _storeReady = widget.store.loaded && !widget.store.readOnly;
    widget.store.addListener(_onStoreChanged);
    refreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && api.available && !busy) load();
    });
    if (api.available && _storeReady) load();
  }

  void _onStoreChanged() {
    final ready = widget.store.loaded && !widget.store.readOnly;
    if (ready && !_storeReady && api.available && !busy) {
      _storeReady = true;
      load();
    } else if (!ready) {
      _storeReady = false;
    }
  }

  @override
  void dispose() {
    api.close();
    refreshTimer?.cancel();
    widget.store.removeListener(_onStoreChanged);
    super.dispose();
  }

  Future<void> load() async {
    if (busy || !widget.store.loaded || widget.store.readOnly || !api.available)
      return;
    setState(() => busy = true);
    try {
      final r = await api.get('staff/forms'), i = await api.get('staff/inbox');
      final items = ((i['items'] as List?) ?? []).cast<Record>();
      if (mounted) {
        setState(() {
          forms = ((r['items'] as List?) ?? []).cast<Record>();
          inbox = items;
          error = '';
        });
      }
      if (widget.store.loaded && !widget.store.readOnly) {
        for (final item in items.where(
          (x) => s(x['converted_application_id']).isEmpty,
        )) {
          await convertSubmission(item);
        }
      }
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Record fresh() => {
    'id': uuid(),
    'title_en': 'New recruitment form',
    'title_ar': 'نموذج توظيف جديد',
    'questions': <Record>[],
  };
  Future<void> edit([Record? source]) async {
    final draft = source == null ? fresh() : copyRecord(source);
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => FormDraftDialog(api: api, initial: draft, ar: ar),
    );
    if (saved == true) await load();
  }

  Future<void> copyForm(Record f) async {
    try {
      await api.post('staff/forms/${f['form_id']}/copy', {});
      await load();
    } catch (e) {
      setState(() => error = s(e));
    }
  }

  Future<void> publish(Record f, bool active) async {
    try {
      await api.post('staff/forms/${f['form_id']}/publish', {'active': active});
      await load();
    } catch (e) {
      setState(() => error = s(e));
    }
  }

  Uri publicLink(Record f) =>
      (recruitmentFormsPublicOrigin.isNotEmpty
              ? Uri.parse(recruitmentFormsPublicOrigin)
              : Uri.base)
          .replace(
            queryParameters: {
              ...Uri.base.queryParameters,
              'apply': s(f['form_id']),
            },
          );
  Widget text(String value) => Text(value, overflow: TextOverflow.ellipsis);
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                t('Recruitment forms', 'نماذج التوظيف'),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            OutlinedButton.icon(
              onPressed: busy ? null : load,
              icon: const Icon(Icons.refresh),
              label: Text(t('Refresh', 'تحديث')),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: busy ? null : () => edit(),
              icon: const Icon(Icons.add),
              label: Text(t('New form', 'نموذج جديد')),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          t(
            'Drafts, published versions and recent submissions',
            'المسودات والإصدارات المنشورة والطلبات الواردة',
          ),
          style: const TextStyle(color: Color(0xff687180)),
        ),
        if (error.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text(error, style: const TextStyle(color: Colors.red)),
          ),
        if (busy) const LinearProgressIndicator(),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: forms.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      t(
                        'No forms yet. Create a form to start.',
                        'لا توجد نماذج بعد. أنشئ نموذجاً للبدء.',
                      ),
                    ),
                  )
                : Column(
                    children: [
                      for (final f in forms)
                        ListTile(
                          title: text(s(f['form']?['title_en'])),
                          subtitle: text(
                            '${f['form_id']} · ${f['active'] == true ? t('Published', 'منشور') : t('Draft', 'مسودة')}',
                          ),
                          trailing: Wrap(
                            spacing: 4,
                            children: [
                              IconButton(
                                tooltip: t('Edit draft', 'تعديل المسودة'),
                                onPressed: busy
                                    ? null
                                    : () => edit(f['form'] as Record),
                                icon: const Icon(Icons.edit_outlined),
                              ),
                              IconButton(
                                tooltip: t('Copy form', 'نسخ النموذج'),
                                onPressed: busy ? null : () => copyForm(f),
                                icon: const Icon(Icons.copy_outlined),
                              ),
                              IconButton(
                                tooltip: t('Publish or stop', 'نشر أو إيقاف'),
                                onPressed: busy
                                    ? null
                                    : () => publish(f, f['active'] != true),
                                icon: Icon(
                                  f['active'] == true
                                      ? Icons.pause_circle_outline
                                      : Icons.publish_outlined,
                                ),
                              ),
                              if (f['active'] == true)
                                IconButton(
                                  tooltip: t(
                                    'Open public link',
                                    'فتح الرابط العام',
                                  ),
                                  onPressed: () => launchPublic(publicLink(f)),
                                  icon: const Icon(Icons.open_in_new),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          t('Submission inbox', 'صندوق الطلبات'),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Card(
          child: inbox.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(22),
                  child: Text(t('No new submissions.', 'لا توجد طلبات جديدة.')),
                )
              : Column(
                  children: [
                    for (final item in inbox.take(50))
                      ListTile(
                        leading: const Icon(Icons.assignment_ind_outlined),
                        title: text(s(item['reference'])),
                        subtitle: text(
                          '${item['submitted_at']} · ${item['form_id']}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (s(item['converted_application_id']).isNotEmpty)
                              const Icon(
                                Icons.check_circle_outline,
                                color: Colors.green,
                              )
                            else
                              converting.contains(s(item['id']))
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.hourglass_top),
                            IconButton(
                              tooltip: t('View application', 'عرض الطلب'),
                              onPressed: () => viewSubmission(item),
                              icon: const Icon(Icons.chevron_right),
                            ),
                          ],
                        ),
                        onTap: () => viewSubmission(item),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Future<void> openApplicant(String id) async {
    final record =
        widget.store.records[id] ??
        widget.store.pending
            .where((e) => e['applicant'] == id)
            .map((e) => e['record'] as Record)
            .firstOrNull;
    if (record == null) {
      await widget.store.sync();
    }
    final found = widget.store.records[id];
    if (found == null) {
      if (mounted)
        setState(
          () => error = t(
            'The HR record is not available. Refresh and retry.',
            'سجل HR غير متاح. حدّث البيانات وأعد المحاولة.',
          ),
        );
      return;
    }
    final revision = widget.store.revisions[id] ?? '';
    if (mounted)
      showDialog<void>(
        context: context,
        builder: (_) => ProfileEditor(
          store: widget.store,
          record: copyRecord(found),
          revision: revision,
          onClosed: () => Navigator.of(context).pop(),
        ),
      );
  }

  Future<void> convertSubmission(Record item) async {
    final submissionId = s(item['id']);
    if (submissionId.isEmpty) return;
    final applicantId = 'M-$submissionId';
    setState(() => converting.add(submissionId));
    try {
      final existing = widget.store.records[applicantId];
      if (existing == null) {
        if (widget.store.readOnly || !widget.store.loaded)
          throw StateError(
            t(
              'Connect and synchronize the HR workspace first.',
              'اتصل بمساحة HR وأكمل المزامنة أولاً.',
            ),
          );
        final definition = item['form'] is Map
            ? item['form'] as Record
            : <String, dynamic>{};
        final questions = (definition['questions'] as List? ?? const [])
            .whereType<Map>()
            .map((q) => Map<String, dynamic>.from(q))
            .toList();
        final values = item['answers'] is Map
            ? item['answers'] as Record
            : <String, dynamic>{};
        String fieldAnswer(String key) =>
            formFieldAnswer(definition, values, key, arabic: widget.store.ar);

        final name = fieldAnswer('full_name').trim().isEmpty
            ? s(item['reference'])
            : fieldAnswer('full_name').trim();
        final answers = <List<String>>[];
        final cv = <String>[];
        for (final q in questions) {
          final value = values[s(q['id'])];
          if (value == null || value == '') continue;
          String rendered;
          if (value is Map) {
            final id = s(value['id']);
            rendered = id.isEmpty
                ? ''
                : 'https://drive.google.com/file/d/$id/view';
            if (q['field_key'] == 'cv' && rendered.isNotEmpty) cv.add(rendered);
          } else if (value is List) {
            rendered = value.join(', ');
          } else {
            rendered = s(value);
            if (['choice', 'select'].contains(q['type'])) {
              final option = (q['options'] as List? ?? const [])
                  .whereType<Map>()
                  .where((o) => s(o['id']) == rendered)
                  .firstOrNull;
              if (option != null)
                rendered = s(option[widget.store.ar ? 'ar' : 'en']);
            }
          }
          if (rendered.isNotEmpty)
            answers.add([
              '${s(q['label_en'])} / ${s(q['label_ar'])}',
              rendered,
            ]);
        }
        final date = s(item['submitted_at']).isEmpty
            ? DateTime.now()
            : DateTime.tryParse(s(item['submitted_at'])) ?? DateTime.now();
        final record = <String, dynamic>{
          'id': applicantId,
          'source': 'portal',
          'sourceRef': s(item['reference']),
          'en': name,
          'ar': fieldAnswer('arabic_name').trim().isEmpty
              ? name
              : fieldAnswer('arabic_name').trim(),
          'dep': _department(fieldAnswer('department')),
          'phone': fieldAnswer('phone'),
          'email': fieldAnswer('email'),
          'date': isoDate(date),
          'state': 'new',
          'expected': fieldAnswer('expected_salary'),
          'residence': fieldAnswer('residence'),
          'experience': fieldAnswer('experience'),
          'employmentStatus': fieldAnswer('employment_status'),
          'answers': answers,
          'cvLinks': cv,
          'history': [],
          'matches': [],
        };
        widget.store.enqueue(record, '');
        final deadline = DateTime.now().add(const Duration(seconds: 75));
        while (widget.store.isPending(applicantId) &&
            widget.store.error.isEmpty &&
            DateTime.now().isBefore(deadline)) {
          if (!widget.store.busy) await widget.store.sync();
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        if (widget.store.isPending(applicantId) ||
            widget.store.hasConflict(applicantId) ||
            !widget.store.records.containsKey(applicantId))
          throw StateError(
            widget.store.error.isEmpty
                ? t(
                    'Google did not confirm the HR record. Retry after synchronization.',
                    'لم تؤكد Google حفظ سجل HR. أعد المحاولة بعد المزامنة.',
                  )
                : widget.store.error,
          );
      }
      await api.post('staff/submissions/$submissionId/converted', {
        'applicant_id': applicantId,
      });
      item['converted_application_id'] = applicantId;
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    } finally {
      if (mounted) setState(() => converting.remove(submissionId));
    }
  }

  String _department(String value) {
    final x = value.toLowerCase();
    const aliases = {
      'data': ['data', 'إدخال البيانات'],
      'cash': ['cash', 'كاشير'],
      'buy': ['procurement', 'purchas', 'مشتريات'],
      'fresh': ['fresh', 'طازج'],
      'market': ['market', 'تسويق'],
      'warehouse': ['warehouse', 'مستودع'],
      'manager': ['manager', 'supervisor', 'إدارة'],
      'hr': ['human resource', 'موارد بشرية'],
      'account': ['account', 'محاسب'],
      'events': ['event', 'فعاليات'],
      'sales': ['sales', 'مبيعات'],
    };
    for (final entry in aliases.entries) {
      if (entry.value.any(x.contains)) return entry.key;
    }
    return 'other';
  }

  Future<void> launchPublic(Uri uri) async {
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(t('Public form link', 'رابط النموذج العام')),
        content: SelectableText(uri.toString()),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(t('Close', 'إغلاق')),
          ),
        ],
      ),
    );
  }

  Future<void> viewSubmission(Record item) async {
    final definition = item['form'] is Map
        ? item['form'] as Record
        : <String, dynamic>{};
    final questions = (definition['questions'] as List? ?? const [])
        .cast<Record>();
    final values = item['answers'] is Map
        ? item['answers'] as Record
        : <String, dynamic>{};
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('${s(item['reference'])} · ${t('Application', 'طلب')}'),
        content: SizedBox(
          width: 620,
          height: 500,
          child: ListView(
            children: [
              Text(
                '${definition[ar ? 'title_ar' : 'title_en'] ?? ''} · ${item['submitted_at'] ?? ''}',
              ),
              const Divider(),
              for (final q in questions)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s(q[ar ? 'label_ar' : 'label_en']),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 3),
                      if (values[s(q['id'])] is Map &&
                          values[s(q['id'])]['id'] is String)
                        TextButton.icon(
                          onPressed: () {
                            final fileId = s(values[s(q['id'])]['id']);
                            launchUrl(
                              Uri.https(
                                'drive.google.com',
                                '/file/d/$fileId/view',
                              ),
                              mode: LaunchMode.externalApplication,
                            );
                          },
                          icon: const Icon(Icons.attach_file),
                          label: Text(s(values[s(q['id'])]['name'])),
                        )
                      else
                        Text(_answer(q, values[s(q['id'])])),
                    ],
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(t('Close', 'إغلاق')),
          ),
        ],
      ),
    );
  }

  String _answer(Record q, dynamic value) {
    if (value == null) return '—';
    if (['choice', 'select'].contains(q['type'])) {
      for (final option in (q['options'] as List? ?? const [])) {
        if (option['id'] == value) return s(option[ar ? 'ar' : 'en']);
      }
    }
    return s(value);
  }
}

class FormDraftDialog extends StatefulWidget {
  const FormDraftDialog({
    super.key,
    required this.api,
    required this.initial,
    required this.ar,
  });
  final FormsApi api;
  final Record initial;
  final bool ar;
  @override
  State<FormDraftDialog> createState() => _FormDraftDialogState();
}

class _FormDraftDialogState extends State<FormDraftDialog> {
  late Record draft;
  late final TextEditingController en, arTitle;
  bool busy = false;
  String error = '';
  bool get ar => widget.ar;
  String t(String e, String a) => ar ? a : e;
  @override
  void initState() {
    super.initState();
    draft = copyRecord(widget.initial);
    en = TextEditingController(text: s(draft['title_en']));
    arTitle = TextEditingController(text: s(draft['title_ar']));
  }

  @override
  void dispose() {
    en.dispose();
    arTitle.dispose();
    super.dispose();
  }

  Future<void> question([Record? existing]) async {
    final q = await showDialog<Record>(
      context: context,
      builder: (_) => QuestionDialog(
        ar: ar,
        existing: existing,
        questions: (draft['questions'] as List).cast<Record>(),
      ),
    );
    if (q != null) {
      setState(() {
        final list = (draft['questions'] as List).cast<Record>();
        final i = list.indexWhere((x) => x['id'] == q['id']);
        if (i < 0) {
          list.add(q);
        } else {
          final validOptions = ((q['options'] as List?) ?? const [])
              .map((x) => s(x['id']))
              .toSet();
          for (final child
              in list
                  .where(
                    (x) =>
                        x['condition'] is Map &&
                        x['condition']['question_id'] == q['id'],
                  )
                  .toList()) {
            if (!['choice', 'select'].contains(q['type']) ||
                !validOptions.contains(s(child['condition']['equals'])))
              child.remove('condition');
          }
          if (!['choice', 'select'].contains(q['type'])) q.remove('options');
          list[i] = q;
        }
      });
    }
  }

  Future<void> save() async {
    setState(() => busy = true);
    try {
      draft['title_en'] = en.text.trim();
      draft['title_ar'] = arTitle.text.trim();
      final r = await widget.api.post('staff/forms', {'form': draft});
      if (mounted) Navigator.pop(context, r['status'] == 'PASS');
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(t('Form builder', 'محرر النماذج')),
    content: SizedBox(
      width: 850,
      height: 650,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: en,
            decoration: InputDecoration(
              labelText: t(
                'Form title (English)',
                'عنوان النموذج (الإنجليزية)',
              ),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: arTitle,
            decoration: InputDecoration(
              labelText: t('Form title (Arabic)', 'عنوان النموذج (العربية)'),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: Text(
                  t('Questions', 'الأسئلة'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              OutlinedButton.icon(
                onPressed: busy ? null : () => question(),
                icon: const Icon(Icons.add),
                label: Text(t('Add question', 'إضافة سؤال')),
              ),
            ],
          ),
          Expanded(
            child: ReorderableListView.builder(
              itemCount: (draft['questions'] as List).length,
              onReorderItem: (a, b) => setState(() {
                final l = draft['questions'] as List;
                final q = l.removeAt(a);
                l.insert(b, q);
              }),
              itemBuilder: (c, i) {
                final q = (draft['questions'] as List)[i] as Record;
                return ListTile(
                  key: ValueKey(q['id']),
                  leading: const Icon(Icons.drag_handle),
                  title: Text(s(q['label_en'])),
                  subtitle: Text(
                    '${q['type']} · ${q['required'] == true ? t('Required', 'إلزامي') : t('Optional', 'اختياري')}',
                  ),
                  trailing: Wrap(
                    children: [
                      IconButton(
                        onPressed: () => question(q),
                        icon: const Icon(Icons.edit_outlined),
                      ),
                      IconButton(
                        onPressed: () => setState(() {
                          final removed =
                              (draft['questions'] as List).removeAt(i)
                                  as Record;
                          for (final child
                              in (draft['questions'] as List).where(
                                (x) =>
                                    x is Map &&
                                    x['condition'] is Map &&
                                    x['condition']['question_id'] ==
                                        removed['id'],
                              ))
                            (child as Map).remove('condition');
                        }),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          if (error.isNotEmpty)
            Text(error, style: const TextStyle(color: Colors.red)),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: busy ? null : () => Navigator.pop(context, false),
        child: Text(t('Cancel', 'إلغاء')),
      ),
      FilledButton(
        onPressed: busy ? null : save,
        child: Text(t('Save draft', 'حفظ المسودة')),
      ),
    ],
  );
}

class QuestionDialog extends StatefulWidget {
  const QuestionDialog({
    super.key,
    required this.ar,
    this.existing,
    required this.questions,
  });
  final bool ar;
  final Record? existing;
  final List<Record> questions;
  @override
  State<QuestionDialog> createState() => _QuestionDialogState();
}

class _QuestionDialogState extends State<QuestionDialog> {
  late String type;
  late bool required;
  late String fieldKey;
  late final id = s(widget.existing?['id']).isEmpty
      ? uuid()
      : s(widget.existing?['id']);
  late final en = TextEditingController(text: s(widget.existing?['label_en'])),
      arText = TextEditingController(text: s(widget.existing?['label_ar'])),
      rawOptions = TextEditingController(),
      conditionEquals = TextEditingController();
  String conditionQuestion = '';
  String t(String e, String a) => widget.ar ? a : e;
  @override
  void initState() {
    super.initState();
    type = s(widget.existing?['type']).isEmpty
        ? 'text'
        : s(widget.existing?['type']);
    required = widget.existing?['required'] != false;
    fieldKey = s(widget.existing?['field_key']).isEmpty
        ? 'custom'
        : s(widget.existing?['field_key']);
    final opts = (widget.existing?['options'] as List?) ?? [];
    rawOptions.text = opts.map((o) => '${o['en']} | ${o['ar']}').join('\n');
    final cond = widget.existing?['condition'];
    if (cond is Map) {
      conditionQuestion = s(cond['question_id']);
      conditionEquals.text = s(cond['equals']);
    }
  }

  @override
  void dispose() {
    en.dispose();
    arText.dispose();
    rawOptions.dispose();
    conditionEquals.dispose();
    super.dispose();
  }

  Record? finish() {
    if (en.text.trim().isEmpty || arText.text.trim().isEmpty) return null;
    final opts = <Record>[];
    if (type == 'choice' || type == 'select') {
      for (final line
          in rawOptions.text.split('\n').where((x) => x.trim().isNotEmpty)) {
        final parts = line.split('|');
        final old = (widget.existing?['options'] as List?) ?? [];
        opts.add({
          'id':
              old
                  .where(
                    (o) =>
                        s(o['en']).trim() == parts.first.trim() &&
                        s(o['ar']).trim() ==
                            (parts.length > 1
                                ? parts.skip(1).join('|').trim()
                                : parts.first.trim()),
                  )
                  .map((o) => s(o['id']))
                  .firstOrNull ??
              uuid(),
          'en': parts.first.trim(),
          'ar': parts.length > 1
              ? parts.skip(1).join('|').trim()
              : parts.first.trim(),
        });
      }
      if (opts.isEmpty) return null;
    }
    Record? condition;
    if (conditionQuestion.isNotEmpty) {
      final source = widget.questions.firstWhere(
        (x) => x['id'] == conditionQuestion,
      );
      final options = (source['options'] as List?) ?? [];
      if (options.isEmpty) return null;
      final value = conditionEquals.text.isEmpty
          ? s(options.first['id'])
          : conditionEquals.text;
      if (!options.any((x) => x['id'] == value)) return null;
      condition = {'question_id': conditionQuestion, 'equals': value};
    }
    return {
      'id': id,
      'type': type,
      'label_en': en.text.trim(),
      'label_ar': arText.text.trim(),
      'required': required,
      'field_key': fieldKey,
      ...(opts.isNotEmpty ? {'options': opts} : {}),
      if (condition != null) 'condition': condition,
    };
  }

  Widget conditionEditor(List<Record> candidates) {
    final source = candidates.firstWhere((q) => q['id'] == conditionQuestion),
        opts = (source['options'] as List?) ?? [];
    return DropdownButtonFormField<String>(
      initialValue: opts.any((o) => o['id'] == conditionEquals.text)
          ? conditionEquals.text
          : null,
      decoration: InputDecoration(
        labelText: t('When answer is', 'عندما تكون الإجابة'),
      ),
      items: [
        for (final o in opts)
          DropdownMenuItem(value: s(o['id']), child: Text(s(o['en']))),
      ],
      onChanged: (v) => conditionEquals.text = v ?? '',
    );
  }

  @override
  Widget build(BuildContext context) {
    final candidates = widget.questions
        .where((q) => q['id'] != id && ['choice', 'select'].contains(q['type']))
        .toList();
    return AlertDialog(
      title: Text(t('Question', 'السؤال')),
      content: SizedBox(
        width: 550,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: en,
                decoration: InputDecoration(
                  labelText: t('Question (English)', 'السؤال (الإنجليزية)'),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: arText,
                decoration: InputDecoration(
                  labelText: t('Question (Arabic)', 'السؤال (العربية)'),
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: type,
                decoration: InputDecoration(
                  labelText: t('Answer type', 'نوع الإجابة'),
                ),
                items: [
                  for (final e in {
                    'text': t('Text', 'نص'),
                    'number': t('Number', 'رقم'),
                    'date': t('Date', 'تاريخ'),
                    'choice': t('Multiple choice', 'اختيار'),
                    'select': t('Dropdown', 'قائمة'),
                    'attachment': t('Attachment', 'مرفق'),
                  }.entries)
                    DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: (v) => setState(() => type = v ?? 'text'),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: fieldKey,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: t(
                    'Applicant field (stable mapping)',
                    'حقل المتقدم (ربط ثابت)',
                  ),
                ),
                items: [
                  DropdownMenuItem(
                    value: 'custom',
                    child: Text(t('Custom answer', 'إجابة مخصصة')),
                  ),
                  DropdownMenuItem(
                    value: 'full_name',
                    child: Text(t('Full name', 'الاسم الكامل')),
                  ),
                  DropdownMenuItem(
                    value: 'arabic_name',
                    child: Text(t('Arabic name', 'الاسم بالعربية')),
                  ),
                  DropdownMenuItem(
                    value: 'department',
                    child: Text(t('Department', 'القسم')),
                  ),
                  DropdownMenuItem(
                    value: 'phone',
                    child: Text(t('Phone', 'الهاتف')),
                  ),
                  DropdownMenuItem(
                    value: 'email',
                    child: Text(t('Email', 'البريد الإلكتروني')),
                  ),
                  DropdownMenuItem(
                    value: 'residence',
                    child: Text(t('Residence', 'السكن')),
                  ),
                  DropdownMenuItem(
                    value: 'experience',
                    child: Text(t('Experience', 'الخبرة')),
                  ),
                  DropdownMenuItem(
                    value: 'employment_status',
                    child: Text(t('Employment status', 'الوضع الوظيفي')),
                  ),
                  DropdownMenuItem(
                    value: 'expected_salary',
                    child: Text(t('Expected salary', 'الراتب المتوقع')),
                  ),
                  DropdownMenuItem(
                    value: 'cv',
                    child: Text(t('CV attachment', 'مرفق السيرة الذاتية')),
                  ),
                  DropdownMenuItem(
                    value: 'documents',
                    child: Text(t('Other documents', 'مستندات أخرى')),
                  ),
                ],
                onChanged: (v) => setState(() => fieldKey = v ?? 'custom'),
              ),
              if (['choice', 'select'].contains(type)) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: rawOptions,
                  maxLines: 4,
                  decoration: InputDecoration(
                    labelText: t(
                      'Options: English | Arabic, one per line',
                      'الخيارات: الإنجليزية | العربية، خيار لكل سطر',
                    ),
                  ),
                ),
              ],
              CheckboxListTile(
                value: required,
                onChanged: (v) => setState(() => required = v ?? true),
                title: Text(t('Required', 'إلزامي')),
                contentPadding: EdgeInsets.zero,
              ),
              if (candidates.isNotEmpty)
                DropdownButtonFormField<String>(
                  initialValue: conditionQuestion.isEmpty
                      ? null
                      : conditionQuestion,
                  decoration: InputDecoration(
                    labelText: t(
                      'Show only when (optional)',
                      'إظهار السؤال عند تحقق (اختياري)',
                    ),
                  ),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('—')),
                    for (final q in candidates)
                      DropdownMenuItem(
                        value: s(q['id']),
                        child: Text(
                          s(q['label_en']),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) => setState(() => conditionQuestion = v ?? ''),
                ),
              if (conditionQuestion.isNotEmpty) conditionEditor(candidates),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('Cancel', 'إلغاء')),
        ),
        FilledButton(
          onPressed: () {
            final q = finish();
            if (q == null) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    t(
                      'Complete the question and options first.',
                      'أكمل السؤال والخيارات أولاً.',
                    ),
                  ),
                ),
              );
              return;
            }
            Navigator.pop(context, q);
          },
          child: Text(t('Save question', 'حفظ السؤال')),
        ),
      ],
    );
  }
}

class PublicFormApp extends StatelessWidget {
  const PublicFormApp({super.key, required this.formId});
  final String formId;
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: const Locale('ar'),
    supportedLocales: const [Locale('en'), Locale('ar')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xffe91e2b)),
      fontFamily: 'NotoSansArabic',
    ),
    home: PublicFormPage(formId: formId),
  );
}

class PublicFormPage extends StatefulWidget {
  const PublicFormPage({super.key, required this.formId, this.api});
  final String formId;
  final FormsApi? api;
  @override
  State<PublicFormPage> createState() => _PublicFormPageState();
}

class _PublicFormPageState extends State<PublicFormPage> {
  late final api = widget.api ?? FormsApi();
  Record? publication;
  final answers = <String, dynamic>{}, uploads = <String, XFile>{};
  bool busy = false, ar = true, done = false;
  String error = '', reference = '', requestKey = uuid();
  String? pendingLanguage;
  Record get form => publication!['form'] as Record;
  String t(String e, String a) => ar ? a : e;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    api.close();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final r = await api.get('public/forms/${widget.formId}');
      if (mounted) setState(() => publication = r);
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    }
  }

  void changed(String key, dynamic value) {
    setState(() {
      answers[key] = value;
      for (final q in (form['questions'] as List).cast<Record>()) {
        if (q['condition'] is Map && !visible(q)) {
          answers.remove(s(q['id']));
          uploads.remove(s(q['id']));
          pendingFiles.remove(s(q['id']));
        }
      }
      requestKey = uuid();
      pendingLanguage = null;
      error = '';
    });
  }

  bool visible(Record q) =>
      q['condition'] is! Map ||
      (answers[s(q['condition']['question_id'])] == q['condition']['equals']);
  Future<void> chooseFile(Record q) async {
    try {
      final files = await openFiles(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'PDF and images',
            extensions: ['pdf', 'jpg', 'jpeg', 'png'],
          ),
        ],
      );
      if (files.isEmpty) return;
      final f = files.first, bytes = await f.readAsBytes();
      if (bytes.length > 10 * 1024 * 1024) {
        throw StateError('File exceeds 10 MiB.');
      }
      final mime = f.name.toLowerCase().endsWith('.pdf')
          ? 'application/pdf'
          : f.name.toLowerCase().endsWith('.png')
          ? 'image/png'
          : 'image/jpeg';
      final id = uuid();
      setState(() {
        uploads[s(q['id'])] = f;
        answers[s(q['id'])] = {'id': id};
        requestKey = uuid();
        pendingLanguage = null;
        error = '';
      });
      pendingFiles[s(q['id'])] = {
        'id': id,
        'question_id': s(q['id']),
        'name': f.name,
        'mime': mime,
        'data': base64Encode(bytes),
      };
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    }
  }

  final pendingFiles = <String, Record>{};
  Future<void> submit() async {
    for (final q in (form['questions'] as List).cast<Record>()) {
      if (visible(q) &&
          q['required'] == true &&
          (answers[s(q['id'])] == null || answers[s(q['id'])] == '')) {
        setState(
          () => error = t(
            'Complete the required questions.',
            'أكمل الأسئلة الإلزامية.',
          ),
        );
        return;
      }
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

  Widget field(Record q) {
    final id = s(q['id']),
        label = s(q[ar ? 'label_ar' : 'label_en']),
        type = s(q['type']),
        required = q['required'] == true;
    final title = '$label${required ? ' *' : ''}';
    if (type == 'choice' || type == 'select') {
      final opts = (q['options'] as List).cast<Record>();
      return DropdownButtonFormField<String>(
        initialValue: answers[id] as String?,
        decoration: InputDecoration(labelText: title),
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
    if (type == 'attachment') {
      final f = uploads[id];
      return OutlinedButton.icon(
        onPressed: busy ? null : () => chooseFile(q),
        icon: const Icon(Icons.attach_file),
        label: Text(f?.name ?? title, overflow: TextOverflow.ellipsis),
      );
    }
    if (type == 'date') {
      return TextFormField(
        readOnly: true,
        initialValue: s(answers[id]),
        decoration: InputDecoration(
          labelText: title,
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
    return TextFormField(
      initialValue: s(answers[id]),
      keyboardType: type == 'number'
          ? TextInputType.number
          : type == 'text'
          ? TextInputType.multiline
          : TextInputType.text,
      maxLines: type == 'text' ? 3 : 1,
      decoration: InputDecoration(labelText: title),
      onChanged: (v) =>
          changed(id, type == 'number' ? (double.tryParse(v) ?? v) : v),
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return Directionality(
      textDirection: ar ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        backgroundColor: const Color(0xfff5f6f8),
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
                                  t('Application received', 'تم استلام الطلب'),
                                  style: Theme.of(
                                    context,
                                  ).textTheme.headlineSmall,
                                ),
                                const SizedBox(height: 8),
                                Text(t('Reference number', 'الرقم المرجعي')),
                                SelectableText(
                                  reference,
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                              ],
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Align(
                                  alignment: AlignmentDirectional.centerEnd,
                                  child: TextButton(
                                    onPressed: busy
                                        ? null
                                        : () => setState(() => ar = !ar),
                                    child: Text(ar ? 'English' : 'العربية'),
                                  ),
                                ),
                                Text(
                                  s(form[ar ? 'title_ar' : 'title_en']),
                                  style: Theme.of(
                                    context,
                                  ).textTheme.headlineSmall,
                                ),
                                const SizedBox(height: 18),
                                for (final q
                                    in (form['questions'] as List)
                                        .cast<Record>())
                                  if (visible(q))
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 16,
                                      ),
                                      child: field(q),
                                    ),
                                if (error.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 12),
                                    child: Text(
                                      error,
                                      style: const TextStyle(color: Colors.red),
                                    ),
                                  ),
                                FilledButton(
                                  onPressed: busy ? null : submit,
                                  child: Text(
                                    busy
                                        ? t('Sending…', 'جارٍ الإرسال…')
                                        : t(
                                            'Submit application',
                                            'إرسال الطلب',
                                          ),
                                  ),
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
    );
  }
}
