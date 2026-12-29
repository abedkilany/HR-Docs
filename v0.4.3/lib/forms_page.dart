import 'dart:convert';
import 'dart:async';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';
import 'dart:ui' as ui;
import 'package:qr_flutter/qr_flutter.dart';

import 'package:url_launcher/url_launcher.dart';
import 'app_config.dart';
import 'forms_api.dart';
import 'form_builder_page.dart';
import 'model.dart';
import 'store.dart';
import 'profile.dart';
import 'save_file.dart';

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
  bool loaded = false;
  String search = '', formFilter = 'all';
  String inboxSearch = '',
      inboxFormId = 'all',
      inboxStatus = 'all',
      inboxSort = 'newest';
  String error = '';
  bool get ar => widget.ar;
  String t(String en, String ar) => this.ar ? ar : en;
  String inboxField(Record item, String key) {
    final form = item['form'] is Map
        ? Map<String, dynamic>.from(item['form'] as Map)
        : <String, dynamic>{};
    final answers = item['answers'] is Map
        ? Map<String, dynamic>.from(item['answers'] as Map)
        : <String, dynamic>{};
    return formFieldAnswer(form, answers, key, arabic: ar);
  }

  String inboxTitle(Record item) {
    final form = item['form'] is Map ? item['form'] as Map : const {};
    final title = s(form[ar ? 'title_ar' : 'title_en']);
    return title.isNotEmpty ? title : s(item['form_id']);
  }

  List<Record> get filteredInbox {
    final query = inboxSearch.trim().toLowerCase();
    final result = inbox.where((item) {
      if (inboxFormId != 'all' && item['form_id'] != inboxFormId) return false;
      final converted = s(item['converted_application_id']).isNotEmpty;
      if (inboxStatus == 'pending' && converted) return false;
      if (inboxStatus == 'added' && !converted) return false;
      if (query.isEmpty) return true;
      final form = item['form'] is Map ? item['form'] as Map : const {};
      final name = inboxField(item, 'full_name');
      final department = inboxField(item, 'department');
      return '${s(item['reference'])} ${s(item['form_id'])} $name $department ${s(form['title_en'])} ${s(form['title_ar'])}'
          .toLowerCase()
          .contains(query);
    }).toList();
    result.sort((a, b) {
      final aDate = DateTime.tryParse(s(a['submitted_at'])) ?? DateTime(1970);
      final bDate = DateTime.tryParse(s(b['submitted_at'])) ?? DateTime(1970);
      return inboxSort == 'oldest'
          ? aDate.compareTo(bDate)
          : bDate.compareTo(aDate);
    });
    return result;
  }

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
          loaded = true;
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
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => FormBuilderPage(api: api, initial: draft, ar: ar),
      ),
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

  Future<void> shareForm(Record f) async {
    final link = publicLink(f);
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (context, refresh) => AlertDialog(
          title: Text(t('Share recruitment form', 'مشاركة نموذج التوظيف')),
          content: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                QrImageView(
                  data: link.toString(),
                  version: QrVersions.auto,
                  size: 220,
                ),
                const SizedBox(height: 12),
                SelectableText(link.toString()),
              ],
            ),
          ),
          actions: [
            TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: link.toString()));
                if (c.mounted) Navigator.pop(c);
              },
              icon: const Icon(Icons.copy),
              label: Text(t('Copy link', 'نسخ الرابط')),
            ),
            TextButton.icon(
              onPressed: () {
                launchUrl(
                  Uri.https('wa.me', '/', {
                    'text': '${s(f['form']?['title_en'])}\n$link',
                  }),
                  mode: LaunchMode.externalApplication,
                );
              },
              icon: const Icon(Icons.chat_outlined),
              label: const Text('WhatsApp'),
            ),
            TextButton.icon(
              onPressed: () {
                launchUrl(
                  Uri(
                    scheme: 'mailto',
                    queryParameters: {
                      'subject': s(f['form']?['title_en']),
                      'body': link.toString(),
                    },
                  ),
                );
              },
              icon: const Icon(Icons.email_outlined),
              label: Text(t('Email', 'البريد')),
            ),
            TextButton.icon(
              onPressed: () async {
                try {
                  final data = await QrPainter(
                    data: link.toString(),
                    version: QrVersions.auto,
                    errorCorrectionLevel: QrErrorCorrectLevel.M,
                  ).toImageData(900, format: ui.ImageByteFormat.png);
                  if (data != null)
                    await saveBytes(
                      'recruitment-form-qr.png',
                      data.buffer.asUint8List(),
                      mimeType: 'image/png',
                    );
                } catch (e) {
                  if (c.mounted)
                    ScaffoldMessenger.of(
                      c,
                    ).showSnackBar(SnackBar(content: Text(s(e))));
                }
              },
              icon: const Icon(Icons.download_outlined),
              label: Text(t('Download PNG', 'تنزيل PNG')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(t('Close', 'إغلاق')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> viewVersions(Record f) async {
    try {
      final result = await api.get('staff/forms/${f['form_id']}/versions');
      final items = ((result['items'] as List?) ?? const []).cast<Record>();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(t('Published versions', 'الإصدارات المنشورة')),
          content: SizedBox(
            width: 500,
            height: 420,
            child: items.isEmpty
                ? Text(
                    t(
                      'This form has not been published yet.',
                      'لم يتم نشر هذا النموذج بعد.',
                    ),
                  )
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
                          subtitle: Text(s(item['version_id'])),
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
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    }
  }

  Future<void> archive(Record f, {bool restore = false}) async {
    try {
      if (restore) {
        await api.post('staff/forms/${f['form_id']}/restore', {});
      } else {
        await api.delete('staff/forms/${f['form_id']}');
      }
      await load();
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    }
  }

  Future<void> createTemplate(String kind) async {
    final template = fresh();
    final definitions = <String, List<Record>>{
      'general': [
        {
          'type': 'text',
          'field_key': 'full_name',
          'label_en': 'Full name',
          'label_ar': 'الاسم الكامل',
        },
        {
          'type': 'text',
          'field_key': 'phone',
          'label_en': 'Phone number',
          'label_ar': 'رقم الهاتف',
        },
        {
          'type': 'email',
          'field_key': 'email',
          'label_en': 'Email',
          'label_ar': 'البريد الإلكتروني',
        },
        {
          'type': 'select',
          'field_key': 'department',
          'label_en': 'Department',
          'label_ar': 'القسم',
          'options': [
            {'en': 'Sales', 'ar': 'المبيعات', 'id': uuid()},
            {'en': 'Warehouse', 'ar': 'المستودع', 'id': uuid()},
          ],
        },
        {
          'type': 'attachments',
          'field_key': 'cv',
          'label_en': 'CV and documents',
          'label_ar': 'السيرة الذاتية والمستندات',
        },
      ],
      'cashier': [
        {
          'type': 'text',
          'field_key': 'full_name',
          'label_en': 'Full name',
          'label_ar': 'الاسم الكامل',
        },
        {
          'type': 'phone',
          'field_key': 'phone',
          'label_en': 'Phone number',
          'label_ar': 'رقم الهاتف',
        },
        {
          'type': 'select',
          'field_key': 'department',
          'label_en': 'Preferred shift',
          'label_ar': 'الوردية المفضلة',
          'options': [
            {'en': 'Morning', 'ar': 'صباحية', 'id': uuid()},
            {'en': 'Evening', 'ar': 'مسائية', 'id': uuid()},
          ],
        },
        {
          'type': 'long_text',
          'field_key': 'experience',
          'label_en': 'Relevant experience',
          'label_ar': 'الخبرة ذات الصلة',
        },
      ],
      'warehouse': [
        {
          'type': 'text',
          'field_key': 'full_name',
          'label_en': 'Full name',
          'label_ar': 'الاسم الكامل',
        },
        {
          'type': 'phone',
          'field_key': 'phone',
          'label_en': 'Phone number',
          'label_ar': 'رقم الهاتف',
        },
        {
          'type': 'number',
          'field_key': 'experience',
          'label_en': 'Years of warehouse experience',
          'label_ar': 'سنوات الخبرة في المستودع',
        },
        {
          'type': 'yes_no',
          'field_key': 'custom',
          'label_en': 'Can you work night shifts?',
          'label_ar': 'هل تستطيع العمل في الوردية الليلية؟',
          'options': [
            {'en': 'Yes', 'ar': 'نعم', 'id': uuid()},
            {'en': 'No', 'ar': 'لا', 'id': uuid()},
          ],
        },
      ],
    };
    final questions = definitions[kind] ?? definitions['general']!;
    template['questions'] = questions
        .map(
          (q) => <String, dynamic>{
            'id': uuid(),
            'required': true,
            'description': '',
            'options': q['options'] ?? <Record>[],
            ...q,
          },
        )
        .toList();
    await edit(template);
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
  String formStatus(Record f) {
    if (f['archived'] == true) return t('Archived', 'مؤرشف');
    if (f['active'] == true && f['has_unpublished_changes'] == true)
      return t('Unpublished edits', 'تعديلات غير منشورة');
    if (f['active'] == true) return t('Published', 'منشور');
    if (s(f['latest_published_at']).isNotEmpty) return t('Stopped', 'متوقف');
    return t('Draft', 'مسودة');
  }

  List<Record> get visibleForms {
    final result = forms.where((f) {
      final title = '${s(f['form']?['title_en'])} ${s(f['form']?['title_ar'])}'
          .toLowerCase();
      if (search.trim().isNotEmpty &&
          !title.contains(search.trim().toLowerCase()))
        return false;
      if (formFilter == 'archived') return f['archived'] == true;
      if (f['archived'] == true) return false;
      if (formFilter == 'published') return f['active'] == true;
      if (formFilter == 'draft')
        return f['active'] != true && s(f['latest_published_at']).isEmpty;
      if (formFilter == 'stopped')
        return f['active'] != true && s(f['latest_published_at']).isNotEmpty;
      return true;
    }).toList();
    result.sort(
      (a, b) =>
          s(b['form']?['updated_at']).compareTo(s(a['form']?['updated_at'])),
    );
    return result;
  }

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
            const SizedBox(width: 8),
            PopupMenuButton<String>(
              tooltip: t('Templates', 'قوالب جاهزة'),
              icon: const Icon(Icons.library_add_outlined),
              onSelected: createTemplate,
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'general',
                  child: Text(t('General application', 'طلب توظيف عام')),
                ),
                PopupMenuItem(
                  value: 'cashier',
                  child: Text(t('Cashier application', 'طلب كاشير')),
                ),
                PopupMenuItem(
                  value: 'warehouse',
                  child: Text(t('Warehouse application', 'طلب مستودع')),
                ),
              ],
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
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search),
                          labelText: t('Search forms', 'ابحث في النماذج'),
                        ),
                        onChanged: (v) => setState(() => search = v),
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 190,
                      child: DropdownButtonFormField<String>(
                        initialValue: formFilter,
                        decoration: InputDecoration(
                          labelText: t('Status', 'الحالة'),
                        ),
                        items: [
                          DropdownMenuItem(
                            value: 'all',
                            child: Text(t('All', 'الكل')),
                          ),
                          DropdownMenuItem(
                            value: 'draft',
                            child: Text(t('Drafts', 'المسودات')),
                          ),
                          DropdownMenuItem(
                            value: 'published',
                            child: Text(t('Published', 'المنشورة')),
                          ),
                          DropdownMenuItem(
                            value: 'stopped',
                            child: Text(t('Stopped', 'المتوقفة')),
                          ),
                          DropdownMenuItem(
                            value: 'archived',
                            child: Text(t('Archived', 'المؤرشفة')),
                          ),
                        ],
                        onChanged: (v) =>
                            setState(() => formFilter = v ?? 'all'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (busy && !loaded)
                  const Padding(
                    padding: EdgeInsets.all(28),
                    child: CircularProgressIndicator(),
                  )
                else if (!loaded && error.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      t(
                        'Connect to Google to load forms.',
                        'اتصل بـGoogle لتحميل النماذج.',
                      ),
                    ),
                  )
                else if (visibleForms.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      loaded
                          ? t('No matching forms.', 'لا توجد نماذج مطابقة.')
                          : t('Loading forms…', 'جارٍ تحميل النماذج…'),
                    ),
                  )
                else
                  Column(
                    children: [
                      for (final f in visibleForms)
                        ListTile(
                          title: text(
                            s(f['form']?[ar ? 'title_ar' : 'title_en']).isEmpty
                                ? s(f['form']?['title_en'])
                                : s(f['form']?[ar ? 'title_ar' : 'title_en']),
                          ),
                          subtitle: text(
                            '${formStatus(f)} · ${f['submission_count'] ?? 0} ${t('responses', 'طلب')} · ${s(f['form']?['updated_at']).isEmpty ? '' : s(f['form']?['updated_at']).split('T').first}',
                          ),
                          trailing: Wrap(
                            spacing: 4,
                            children: [
                              IconButton(
                                tooltip: t('Edit draft', 'تعديل المسودة'),
                                onPressed: busy || f['archived'] == true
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
                                tooltip: t('Version history', 'سجل الإصدارات'),
                                onPressed: () => viewVersions(f),
                                icon: const Icon(Icons.history),
                              ),
                              IconButton(
                                tooltip: f['archived'] == true
                                    ? t('Archived', 'مؤرشف')
                                    : f['active'] == true
                                    ? (f['has_unpublished_changes'] == true
                                          ? t(
                                              'Republish changes',
                                              'إعادة نشر التعديلات',
                                            )
                                          : t(
                                              'Stop receiving applications',
                                              'إيقاف استقبال الطلبات',
                                            ))
                                    : (f['has_unpublished_changes'] == true ||
                                              s(
                                                f['latest_published_at'],
                                              ).isEmpty
                                          ? t('Publish', 'نشر')
                                          : t(
                                              'Resume applications',
                                              'استئناف استقبال الطلبات',
                                            )),
                                onPressed: busy || f['archived'] == true
                                    ? null
                                    : () => publish(
                                        f,
                                        f['active'] != true ||
                                            f['has_unpublished_changes'] ==
                                                true,
                                      ),
                                icon: Icon(
                                  f['active'] == true
                                      ? (f['has_unpublished_changes'] == true
                                            ? Icons.publish_outlined
                                            : Icons.pause_circle_outline)
                                      : Icons.publish_outlined,
                                ),
                              ),
                              if (f['active'] == true)
                                IconButton(
                                  tooltip: t('Share', 'مشاركة'),
                                  onPressed: () => shareForm(f),
                                  icon: const Icon(Icons.share_outlined),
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
                              IconButton(
                                tooltip: f['archived'] == true
                                    ? t('Restore', 'استعادة')
                                    : t('Archive', 'أرشفة'),
                                onPressed: busy
                                    ? null
                                    : () => archive(
                                        f,
                                        restore: f['archived'] == true,
                                      ),
                                icon: Icon(
                                  f['archived'] == true
                                      ? Icons.unarchive_outlined
                                      : Icons.archive_outlined,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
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
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    SizedBox(
                      width: 260,
                      child: TextField(
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search),
                          labelText: t('Search submissions', 'ابحث في الطلبات'),
                        ),
                        onChanged: (value) =>
                            setState(() => inboxSearch = value),
                      ),
                    ),
                    SizedBox(
                      width: 230,
                      child: DropdownButtonFormField<String>(
                        initialValue: inboxFormId,
                        decoration: InputDecoration(
                          labelText: t('Form', 'النموذج'),
                        ),
                        items: [
                          DropdownMenuItem(
                            value: 'all',
                            child: Text(t('All forms', 'كل النماذج')),
                          ),
                          for (final form in forms)
                            DropdownMenuItem(
                              value: s(form['form_id']),
                              child: Text(
                                s(
                                      (form['form'] as Map?)?[ar
                                          ? 'title_ar'
                                          : 'title_en'],
                                    ).isEmpty
                                    ? t('Untitled form', 'نموذج بلا عنوان')
                                    : s(
                                        (form['form'] as Map?)?[ar
                                            ? 'title_ar'
                                            : 'title_en'],
                                      ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (value) =>
                            setState(() => inboxFormId = value ?? 'all'),
                      ),
                    ),
                    SizedBox(
                      width: 190,
                      child: DropdownButtonFormField<String>(
                        initialValue: inboxStatus,
                        decoration: InputDecoration(
                          labelText: t('Insertion status', 'حالة الإدراج'),
                        ),
                        items: [
                          DropdownMenuItem(
                            value: 'all',
                            child: Text(t('All', 'الكل')),
                          ),
                          DropdownMenuItem(
                            value: 'pending',
                            child: Text(t('Pending', 'بانتظار الإدراج')),
                          ),
                          DropdownMenuItem(
                            value: 'added',
                            child: Text(t('Added to HR', 'أُدرج في HR')),
                          ),
                        ],
                        onChanged: (value) =>
                            setState(() => inboxStatus = value ?? 'all'),
                      ),
                    ),
                    SizedBox(
                      width: 170,
                      child: DropdownButtonFormField<String>(
                        initialValue: inboxSort,
                        decoration: InputDecoration(
                          labelText: t('Sort by date', 'الترتيب بالتاريخ'),
                        ),
                        items: [
                          DropdownMenuItem(
                            value: 'newest',
                            child: Text(t('Newest first', 'الأحدث أولاً')),
                          ),
                          DropdownMenuItem(
                            value: 'oldest',
                            child: Text(t('Oldest first', 'الأقدم أولاً')),
                          ),
                        ],
                        onChanged: (value) =>
                            setState(() => inboxSort = value ?? 'newest'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (filteredInbox.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(22),
                    child: Text(
                      inbox.isEmpty
                          ? t('No new submissions.', 'لا توجد طلبات جديدة.')
                          : t(
                              'No submissions match these filters.',
                              'لا توجد طلبات تطابق عوامل التصفية.',
                            ),
                    ),
                  )
                else
                  for (final item in filteredInbox)
                    ListTile(
                      leading: const Icon(Icons.assignment_ind_outlined),
                      title: text(
                        inboxField(item, 'full_name').trim().isEmpty
                            ? s(item['reference'])
                            : inboxField(item, 'full_name'),
                      ),
                      subtitle: text(
                        '${inboxField(item, 'department')} · ${item['submitted_at']} · ${item['reference']} · ${inboxTitle(item)}',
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
  void dispose() {
    api.close();
    super.dispose();
  }

  Future<void> load() async {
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
                                Text(
                                  s(form[ar ? 'title_ar' : 'title_en']).isEmpty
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
                                        (currentSection + 1) / sections.length,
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
                                    padding: const EdgeInsets.only(bottom: 16),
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
                                    padding: const EdgeInsets.only(bottom: 12),
                                    child: Text(
                                      error,
                                      style: const TextStyle(color: Colors.red),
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
                                Row(
                                  children: [
                                    if (sectionHistory.isNotEmpty)
                                      OutlinedButton.icon(
                                        onPressed: busy
                                            ? null
                                            : previousSection,
                                        icon: const Icon(Icons.arrow_back),
                                        label: Text(t('Back', 'السابق')),
                                      ),
                                    const Spacer(),
                                    if (!lastSection)
                                      FilledButton.icon(
                                        onPressed: busy ? null : nextSection,
                                        icon: const Icon(Icons.arrow_forward),
                                        label: Text(t('Continue', 'متابعة')),
                                      )
                                    else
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
