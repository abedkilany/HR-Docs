import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';
import 'dart:ui' as ui;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:qr_flutter/qr_flutter.dart';

import 'package:url_launcher/url_launcher.dart';
import 'app_config.dart';
import 'forms_api.dart';
import 'form_builder_page.dart';
import 'model.dart';
import 'store.dart';
import 'profile.dart';
import 'public_form_page.dart';
import 'save_file.dart';

export 'public_form_page.dart' show PublicFormPage;

class FormsAdminPage extends StatefulWidget {
  const FormsAdminPage({
    super.key,
    required this.ar,
    required this.store,
    this.api,
  });
  final WorkspaceStore store;
  final bool ar;
  final FormsApi? api;
  @override
  State<FormsAdminPage> createState() => _FormsAdminPageState();
}

class _FormsAdminPageState extends State<FormsAdminPage> {
  late final api =
      widget.api ??
      FormsApi(authorizationToken: widget.store.google.authorizationToken);
  List<Record> forms = [], inbox = [];
  final converting = <String>{};
  bool _storeReady = false;
  Timer? refreshTimer;
  bool busy = false;
  bool refreshing = false;
  bool _loading = false;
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
    if (_loading ||
        !widget.store.loaded ||
        widget.store.readOnly ||
        !api.available)
      return;
    _loading = true;
    if (mounted) setState(() => refreshing = true);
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
        unawaited(_convertPending(items));
      }
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    } finally {
      _loading = false;
      if (mounted) setState(() => refreshing = false);
    }
  }

  Future<void> _convertPending(List<Record> items) async {
    for (final item in items.where(
      (item) => s(item['converted_application_id']).isEmpty,
    )) {
      await convertSubmission(item);
    }
  }

  Future<void> refreshFormsOnly() async {
    if (!widget.store.loaded || widget.store.readOnly || !api.available) return;
    try {
      final response = await api.get('staff/forms');
      if (mounted) {
        setState(() {
          forms = ((response['items'] as List?) ?? []).cast<Record>();
          error = '';
          loaded = true;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    }
  }

  Record fresh() => {
    'id': uuid(),
    'title_en': 'New recruitment form',
    'title_ar': 'نموذج توظيف جديد',
    'questions': <Record>[],
  };
  Future<void> edit([
    Record? source,
    bool active = false,
    bool hasPublishedVersion = false,
    bool hasUnpublishedChanges = false,
  ]) async {
    final draft = source == null ? fresh() : copyRecord(source);
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => FormBuilderPage(
          api: api,
          initial: draft,
          ar: ar,
          active: active,
          hasPublishedVersion: hasPublishedVersion,
          hasUnpublishedChanges: hasUnpublishedChanges,
          downloadPoster: (form, link) =>
              _downloadFormPoster({'form': form}, link),
        ),
      ),
    );
    if (saved == true) await load();
  }

  Future<void> copyForm(Record f) async {
    setState(() => busy = true);
    try {
      await api.post('staff/forms/${f['form_id']}/copy', {});
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (mounted) await refreshFormsOnly();
  }

  Future<void> publish(Record f, bool active) async {
    setState(() => busy = true);
    try {
      await api.post('staff/forms/${f['form_id']}/publish', {'active': active});
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (mounted) await refreshFormsOnly();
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
              onPressed: () => _downloadFormPoster(f, link),
              icon: const Icon(Icons.download_outlined),
              label: Text(t('Download PDF', 'تنزيل PDF')),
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

  Future<void> _downloadFormPoster(Record f, Uri link) async {
    try {
      final qr = await QrPainter(
        data: link.toString(),
        version: QrVersions.auto,
        errorCorrectionLevel: QrErrorCorrectLevel.M,
      ).toImageData(900, format: ui.ImageByteFormat.png);
      if (qr == null) throw StateError('Could not generate the QR code.');
      final arabic = pw.Font.ttf(
        await rootBundle.load('assets/fonts/recruitment_arabic.ttf'),
      );
      final logo = pw.MemoryImage(
        (await rootBundle.load('assets/logo.png')).buffer.asUint8List(),
      );
      final qrImage = pw.MemoryImage(qr.buffer.asUint8List());
      final titleEn = s(f['form']?['title_en']).trim();
      final titleAr = s(f['form']?['title_ar']).trim();
      final document = pw.Document();
      const red = PdfColor.fromInt(0xffd91b24);
      const pale = PdfColor.fromInt(0xfffff4f4);
      const gold = PdfColor.fromInt(0xfff0bd12);
      final theme = pw.ThemeData.withFont(
        base: arabic,
        bold: arabic,
        fontFallback: [pw.Font.helvetica()],
      );

      document.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: pw.EdgeInsets.zero,
          theme: theme,
          build: (_) => pw.Padding(
            padding: const pw.EdgeInsets.fromLTRB(42, 42, 42, 32),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                pw.SizedBox(
                  height: 72,
                  child: pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      pw.Row(
                        children: [
                          pw.Container(
                            width: 4,
                            height: 47,
                            decoration: pw.BoxDecoration(
                              color: gold,
                              borderRadius: pw.BorderRadius.circular(3),
                            ),
                          ),
                          pw.SizedBox(width: 12),
                          pw.Column(
                            mainAxisAlignment: pw.MainAxisAlignment.center,
                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                            children: [
                              pw.Text(
                                'فرص عمل',
                                textDirection: pw.TextDirection.rtl,
                                style: const pw.TextStyle(
                                  color: red,
                                  fontSize: 15,
                                  fontWeight: pw.FontWeight.bold,
                                ),
                              ),
                              pw.Text(
                                'C A R E E R S',
                                style: const pw.TextStyle(
                                  fontSize: 8,
                                  color: PdfColors.grey700,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      pw.Image(logo, width: 156, fit: pw.BoxFit.contain),
                    ],
                  ),
                ),
                pw.Container(
                  height: .6,
                  color: const PdfColor.fromInt(0xffe5e5e5),
                ),
                pw.SizedBox(height: 30),
                pw.Text(
                  'انضمّ إلى فريقنا',
                  textDirection: pw.TextDirection.rtl,
                  textAlign: pw.TextAlign.center,
                  style: const pw.TextStyle(
                    color: red,
                    fontSize: 31,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 2),
                pw.Text(
                  'Join our team',
                  textAlign: pw.TextAlign.center,
                  style: const pw.TextStyle(
                    fontSize: 23,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColor.fromInt(0xff272727),
                  ),
                ),
                pw.SizedBox(height: 24),
                pw.Text(
                  titleAr.isEmpty ? 'نموذج طلب التوظيف' : titleAr,
                  textDirection: pw.TextDirection.rtl,
                  textAlign: pw.TextAlign.center,
                  maxLines: 2,
                  style: const pw.TextStyle(
                    fontSize: 16,
                    color: PdfColor.fromInt(0xff242424),
                  ),
                ),
                pw.SizedBox(height: 4),
                pw.Text(
                  titleEn.isEmpty ? 'Job application form' : titleEn,
                  textAlign: pw.TextAlign.center,
                  maxLines: 2,
                  style: const pw.TextStyle(
                    fontSize: 10,
                    color: PdfColor.fromInt(0xff636363),
                  ),
                ),
                pw.SizedBox(height: 23),
                pw.Expanded(
                  child: pw.Container(
                    decoration: pw.BoxDecoration(
                      color: pale,
                      border: pw.Border.all(
                        color: const PdfColor.fromInt(0xfff4d9dc),
                        width: 1,
                      ),
                      borderRadius: pw.BorderRadius.circular(16),
                    ),
                    padding: const pw.EdgeInsets.fromLTRB(24, 23, 24, 0),
                    child: pw.Column(
                      children: [
                        pw.Expanded(
                          child: pw.Center(
                            child: pw.Container(
                              width: 240,
                              height: 240,
                              padding: const pw.EdgeInsets.all(10),
                              decoration: pw.BoxDecoration(
                                color: PdfColors.white,
                                border: pw.Border.all(
                                  color: const PdfColor.fromInt(0xffe5dfe0),
                                ),
                                borderRadius: pw.BorderRadius.circular(14),
                              ),
                              child: pw.Image(qrImage, fit: pw.BoxFit.contain),
                            ),
                          ),
                        ),
                        pw.Container(
                          height: 66,
                          width: double.infinity,
                          decoration: const pw.BoxDecoration(
                            color: red,
                            borderRadius: pw.BorderRadius.only(
                              bottomLeft: pw.Radius.circular(15),
                              bottomRight: pw.Radius.circular(15),
                            ),
                          ),
                          child: pw.Column(
                            mainAxisAlignment: pw.MainAxisAlignment.center,
                            children: [
                              pw.Text(
                                'امسح الرمز للتقديم',
                                textDirection: pw.TextDirection.rtl,
                                style: const pw.TextStyle(
                                  color: PdfColors.white,
                                  fontSize: 18,
                                  fontWeight: pw.FontWeight.bold,
                                ),
                              ),
                              pw.Text(
                                'Scan to apply',
                                style: const pw.TextStyle(
                                  color: PdfColors.white,
                                  fontSize: 10,
                                  fontWeight: pw.FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                pw.SizedBox(height: 16),
                pw.Text(
                  'أو استخدم رابط التقديم المباشر',
                  textDirection: pw.TextDirection.rtl,
                  textAlign: pw.TextAlign.center,
                  style: const pw.TextStyle(
                    fontSize: 10,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColor.fromInt(0xff272727),
                  ),
                ),
                pw.SizedBox(height: 5),
                pw.UrlLink(
                  destination: link.toString(),
                  child: pw.Text(
                    link.toString(),
                    textAlign: pw.TextAlign.center,
                    style: const pw.TextStyle(
                      fontSize: 8,
                      color: PdfColor.fromInt(0xff414141),
                    ),
                  ),
                ),
                pw.SizedBox(height: 17),
                pw.Center(
                  child: pw.Container(
                    width: 92,
                    height: 4,
                    decoration: pw.BoxDecoration(
                      color: gold,
                      borderRadius: pw.BorderRadius.circular(2),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      final name = (titleEn.isEmpty ? 'recruitment-form' : titleEn)
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
          .replaceAll(RegExp(r'^-+|-+$'), '');
      await saveBytes(
        '${name.isEmpty ? 'recruitment-form' : name}.pdf',
        await document.save(),
        mimeType: 'application/pdf',
      );
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    }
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
    setState(() => busy = true);
    try {
      if (restore) {
        await api.post('staff/forms/${f['form_id']}/restore', {});
      } else {
        await api.post('staff/forms/${f['form_id']}/archive', {});
      }
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (mounted) await refreshFormsOnly();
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
    final questions = kind == 'single'
        ? <Record>[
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
              'type': 'email',
              'field_key': 'email',
              'label_en': 'Email',
              'label_ar': 'البريد الإلكتروني',
            },
            {
              'type': 'text',
              'field_key': 'position',
              'label_en': 'Position applied for',
              'label_ar': 'الوظيفة المتقدم إليها',
            },
            {
              'type': 'attachments',
              'field_key': 'cv',
              'label_en': 'CV and documents',
              'label_ar': 'السيرة الذاتية والمستندات',
            },
          ]
        : definitions[kind] ?? definitions['general']!;
    template['questions'] = (kind == 'blank' ? <Record>[] : questions)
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
    if (f['deleted'] == true) return t('Deleted', 'محذوف');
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

  String statusKey(Record f) => f['active'] == true
      ? 'published'
      : s(f['latest_published_at']).isNotEmpty
      ? 'stopped'
      : 'draft';

  String formatDate(String value) {
    final date = DateTime.tryParse(value);
    return date == null
        ? value
        : MaterialLocalizations.of(context).formatMediumDate(date.toLocal());
  }

  List<Record> formsFor(String scope) {
    final items = forms.where((item) {
      final title =
          '${s(item['form']?['title_en'])} ${s(item['form']?['title_ar'])}'
              .toLowerCase();
      if (search.trim().isNotEmpty &&
          !title.contains(search.trim().toLowerCase()))
        return false;
      if (scope == 'deleted') return item['deleted'] == true;
      if (item['deleted'] == true) return false;
      if (scope == 'archived') return item['archived'] == true;
      if (item['archived'] == true) return false;
      if (formFilter == 'published') return item['active'] == true;
      if (formFilter == 'stopped')
        return item['active'] != true &&
            s(item['latest_published_at']).isNotEmpty;
      if (formFilter == 'draft')
        return item['active'] != true && s(item['latest_published_at']).isEmpty;
      return true;
    }).toList();
    items.sort(
      (a, b) =>
          s(b['form']?['updated_at']).compareTo(s(a['form']?['updated_at'])),
    );
    return items;
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 4,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (MediaQuery.sizeOf(context).width < 500)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    t('Recruitment forms', 'نماذج التوظيف'),
                    style: Theme.of(context).textTheme.titleLarge,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (refreshing)
                  const Padding(
                    padding: EdgeInsetsDirectional.only(end: 8),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                PopupMenuButton<String>(
                  tooltip: t('Form actions', 'إجراءات النماذج'),
                  onSelected: (value) {
                    if (value == 'refresh') load();
                    if (value == 'new') edit();
                    if (value == 'general' ||
                        value == 'cashier' ||
                        value == 'warehouse' ||
                        value == 'single' ||
                        value == 'blank')
                      createTemplate(value);
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'refresh',
                      child: Text(t('Refresh', 'تحديث')),
                    ),
                    PopupMenuItem(
                      value: 'new',
                      child: Text(t('New form', 'نموذج جديد')),
                    ),
                    PopupMenuItem(
                      value: 'general',
                      child: Text(
                        t('General application template', 'قالب طلب توظيف عام'),
                      ),
                    ),
                    PopupMenuItem(
                      value: 'single',
                      child: Text(t('Single job template', 'قالب وظيفة واحدة')),
                    ),
                    PopupMenuItem(
                      value: 'blank',
                      child: Text(t('Blank form', 'نموذج فارغ')),
                    ),
                    PopupMenuItem(
                      value: 'cashier',
                      child: Text(t('Cashier template', 'قالب كاشير')),
                    ),
                    PopupMenuItem(
                      value: 'warehouse',
                      child: Text(t('Warehouse template', 'قالب مستودع')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        if (MediaQuery.sizeOf(context).width >= 500)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 270,
                  child: Text(
                    t('Recruitment forms', 'نماذج التوظيف'),
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
                if (refreshing)
                  Tooltip(
                    message: t('Syncing quietly', 'مزامنة في الخلفية'),
                    child: const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                OutlinedButton.icon(
                  onPressed: refreshing ? null : load,
                  icon: const Icon(Icons.refresh),
                  label: Text(t('Refresh', 'تحديث')),
                ),
                FilledButton.icon(
                  onPressed: busy ? null : () => edit(),
                  icon: const Icon(Icons.add),
                  label: Text(t('New form', 'نموذج جديد')),
                ),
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
                      value: 'single',
                      child: Text(t('Single job', 'وظيفة واحدة')),
                    ),
                    PopupMenuItem(
                      value: 'blank',
                      child: Text(t('Blank form', 'نموذج فارغ')),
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
          ),
        if (error.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(error, style: const TextStyle(color: Colors.red)),
          ),
        TabBar(
          isScrollable: true,
          tabs: [
            Tab(text: t('Forms', 'النماذج')),
            Tab(text: t('Incoming applications', 'الطلبات الواردة')),
            Tab(text: t('Archived', 'الأرشيف')),
            Tab(text: t('Deleted', 'المحذوفة')),
          ],
        ),
        Expanded(
          child: TabBarView(
            children: [
              _formsTab('all'),
              _inboxTab(),
              _formsTab('archived'),
              _formsTab('deleted'),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _formsTab(String scope) {
    final items = formsFor(scope);
    final isDeleted = scope == 'deleted';
    return Column(
      children: [
        if (scope == 'all' || scope == 'archived' || scope == 'deleted')
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                SizedBox(
                  width: 280,
                  child: TextField(
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      labelText: t('Search forms', 'ابحث في النماذج'),
                    ),
                    onChanged: (v) => setState(() => search = v),
                  ),
                ),
                if (scope == 'all')
                  SizedBox(
                    width: 190,
                    child: DropdownButtonFormField<String>(
                      isExpanded: true,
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
                          child: Text(t('Draft', 'مسودة')),
                        ),
                        DropdownMenuItem(
                          value: 'published',
                          child: Text(t('Published', 'منشور')),
                        ),
                        DropdownMenuItem(
                          value: 'stopped',
                          child: Text(t('Stopped', 'متوقف')),
                        ),
                      ],
                      onChanged: (v) => setState(() => formFilter = v ?? 'all'),
                    ),
                  ),
              ],
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: load,
            child: ListView.builder(
              key: PageStorageKey('forms-$scope'),
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 18),
              itemCount: items.isEmpty ? 1 : items.length,
              itemBuilder: (context, index) {
                if (items.isEmpty)
                  return Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: Text(
                        refreshing
                            ? t('Loading forms…', 'جارٍ تحميل النماذج…')
                            : t('No forms here.', 'لا توجد نماذج هنا.'),
                      ),
                    ),
                  );
                final f = items[index],
                    title = s(f['form']?[ar ? 'title_ar' : 'title_en']).isEmpty
                        ? s(f['form']?['title_en'])
                        : s(f['form']?[ar ? 'title_ar' : 'title_en']);
                final dirty = f['has_unpublished_changes'] == true;
                return Card(
                  key: ValueKey('form-${f['form_id']}'),
                  margin: const EdgeInsets.symmetric(vertical: 5),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            SizedBox(
                              width: 290,
                              child: Text(
                                title.isEmpty
                                    ? t('Untitled form', 'نموذج بلا عنوان')
                                    : title,
                                style: Theme.of(context).textTheme.titleMedium,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Chip(
                                  label: Text(
                                    isDeleted
                                        ? t('Deleted', 'محذوف')
                                        : scope == 'archived'
                                        ? t('Archived', 'مؤرشف')
                                        : formStatus(f),
                                  ),
                                ),
                                if (dirty && !isDeleted)
                                  Chip(
                                    avatar: const Icon(
                                      Icons.edit_note,
                                      size: 18,
                                    ),
                                    label: Text(
                                      t(
                                        'Unpublished changes',
                                        'تعديلات غير منشورة',
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${f['submission_count'] ?? 0} ${t('responses', 'طلب')} · ${t('Updated', 'آخر تعديل')} ${formatDate(s(f['form']?['updated_at']))} · ${t('Last published', 'آخر نشر')} ${formatDate(s(f['latest_published_at']))}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (!isDeleted && scope != 'archived')
                              SizedBox(
                                width: 145,
                                child: DropdownButtonFormField<String>(
                                  isExpanded: true,
                                  items: [
                                    for (final value in switch (statusKey(f)) {
                                      'draft' => const ['draft', 'published'],
                                      'published' => const [
                                        'published',
                                        'stopped',
                                      ],
                                      _ => const ['stopped', 'published'],
                                    })
                                      DropdownMenuItem(
                                        value: value,
                                        child: Text(
                                          value == 'draft'
                                              ? t('Draft', 'مسودة')
                                              : value == 'published'
                                              ? t('Published', 'منشور')
                                              : t('Stopped', 'متوقف'),
                                        ),
                                      ),
                                  ],
                                  key: ValueKey(
                                    'status-${f['form_id']}-${statusKey(f)}',
                                  ),
                                  initialValue: statusKey(f),
                                  decoration: InputDecoration(
                                    labelText: t(
                                      'Receiving status',
                                      'حالة الاستقبال',
                                    ),
                                  ),
                                  onChanged: busy
                                      ? null
                                      : (value) {
                                          final current = statusKey(f);
                                          if (value == null || value == current)
                                            return;
                                          if (value == 'published') {
                                            if (current == 'draft') {
                                              publish(f, true);
                                            } else {
                                              setFormActive(f, true);
                                            }
                                          } else if (value == 'stopped' &&
                                              current == 'published') {
                                            setFormActive(f, false);
                                          }
                                        },
                                ),
                              ),
                            if (!isDeleted && scope != 'archived')
                              FilledButton.tonalIcon(
                                onPressed: busy
                                    ? null
                                    : () => edit(
                                        f['form'] as Record,
                                        f['active'] == true,
                                        s(f['latest_published_at']).isNotEmpty,
                                        f['has_unpublished_changes'] == true,
                                      ),
                                icon: const Icon(Icons.edit_outlined),
                                label: Text(t('Edit', 'تعديل')),
                              ),
                            if (!isDeleted && f['active'] == true)
                              OutlinedButton.icon(
                                onPressed: () => shareForm(f),
                                icon: const Icon(Icons.share_outlined),
                                label: Text(t('Share', 'مشاركة')),
                              ),
                            PopupMenuButton<String>(
                              tooltip: t('More actions', 'إجراءات أخرى'),
                              onSelected: (action) {
                                switch (action) {
                                  case 'preview':
                                    previewForm(f);
                                    break;
                                  case 'copy':
                                    copyForm(f);
                                    break;
                                  case 'versions':
                                    viewVersions(f);
                                    break;
                                  case 'publish':
                                    publish(f, true);
                                    break;
                                  case 'open':
                                    launchPublic(publicLink(f));
                                    break;
                                  case 'archive':
                                    archive(f);
                                    break;
                                  case 'restore':
                                    archive(f, restore: true);
                                    break;
                                  case 'delete':
                                    confirmDelete(f);
                                    break;
                                  case 'restore_deleted':
                                    restoreDeleted(f);
                                    break;
                                  case 'permanent_delete':
                                    permanentlyDelete(f);
                                    break;
                                }
                              },
                              itemBuilder: (_) => [
                                if (!isDeleted)
                                  PopupMenuItem(
                                    value: 'preview',
                                    child: Text(t('Preview', 'معاينة')),
                                  ),
                                if (!isDeleted)
                                  PopupMenuItem(
                                    value: 'copy',
                                    child: Text(
                                      t('Duplicate', 'تكرار النموذج'),
                                    ),
                                  ),
                                if (!isDeleted)
                                  PopupMenuItem(
                                    value: 'versions',
                                    child: Text(
                                      t('Version history', 'سجل الإصدارات'),
                                    ),
                                  ),
                                if (!isDeleted && dirty)
                                  PopupMenuItem(
                                    value: 'publish',
                                    child: Text(
                                      t(
                                        'Publish draft changes',
                                        'نشر تعديلات المسودة',
                                      ),
                                    ),
                                  ),
                                if (!isDeleted && f['active'] == true)
                                  PopupMenuItem(
                                    value: 'open',
                                    child: Text(
                                      t(
                                        'Open public form',
                                        'فتح النموذج العام',
                                      ),
                                    ),
                                  ),
                                if (scope == 'archived')
                                  PopupMenuItem(
                                    value: 'restore',
                                    child: Text(
                                      t(
                                        'Restore from archive',
                                        'استعادة من الأرشيف',
                                      ),
                                    ),
                                  ),
                                if (scope != 'archived' && !isDeleted)
                                  PopupMenuItem(
                                    value: 'archive',
                                    child: Text(t('Archive', 'أرشفة')),
                                  ),
                                if (isDeleted)
                                  PopupMenuItem(
                                    value: 'restore_deleted',
                                    child: Text(
                                      t(
                                        'Restore deleted form',
                                        'استعادة النموذج المحذوف',
                                      ),
                                    ),
                                  ),
                                if (isDeleted)
                                  PopupMenuItem(
                                    value: 'permanent_delete',
                                    child: Text(
                                      t('Delete permanently', 'حذف نهائي'),
                                      style: TextStyle(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.error,
                                      ),
                                    ),
                                  ),
                                if (!isDeleted)
                                  PopupMenuItem(
                                    value: 'delete',
                                    child: Text(
                                      t('Move to deleted', 'نقل إلى المحذوفات'),
                                    ),
                                  ),
                              ],
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 10,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.more_horiz),
                                    const SizedBox(width: 4),
                                    Text(t('More', 'المزيد')),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _inboxTab() => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
        child: Wrap(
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
                onChanged: (value) => setState(() => inboxSearch = value),
              ),
            ),
            SizedBox(
              width: 220,
              child: DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: inboxFormId,
                decoration: InputDecoration(labelText: t('Form', 'النموذج')),
                items: [
                  DropdownMenuItem(
                    value: 'all',
                    child: Text(t('All forms', 'كل النماذج')),
                  ),
                  for (final item in forms.where((f) => f['deleted'] != true))
                    DropdownMenuItem(
                      value: s(item['form_id']),
                      child: Text(
                        s(
                          (item['form'] as Map?)?[ar ? 'title_ar' : 'title_en'],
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
              width: 170,
              child: DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: inboxStatus,
                decoration: InputDecoration(
                  labelText: t('Insertion status', 'حالة الإدراج'),
                ),
                items: [
                  DropdownMenuItem(value: 'all', child: Text(t('All', 'الكل'))),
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
              width: 150,
              child: DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: inboxSort,
                decoration: InputDecoration(
                  labelText: t('Date order', 'ترتيب التاريخ'),
                ),
                items: [
                  DropdownMenuItem(
                    value: 'newest',
                    child: Text(t('Newest', 'الأحدث')),
                  ),
                  DropdownMenuItem(
                    value: 'oldest',
                    child: Text(t('Oldest', 'الأقدم')),
                  ),
                ],
                onChanged: (value) =>
                    setState(() => inboxSort = value ?? 'newest'),
              ),
            ),
          ],
        ),
      ),
      Expanded(
        child: RefreshIndicator(
          onRefresh: load,
          child: Builder(
            builder: (context) {
              final items = filteredInbox;
              return ListView.builder(
                key: const PageStorageKey('forms-inbox'),
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 18),
                itemCount: items.isEmpty ? 1 : items.length,
                itemBuilder: (context, index) {
                  if (items.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(24),
                      child: Center(
                        child: Text(
                          inbox.isEmpty
                              ? t('No submissions.', 'لا توجد طلبات.')
                              : t('No matches.', 'لا توجد نتائج مطابقة.'),
                        ),
                      ),
                    );
                  }
                  final item = items[index];
                  final name = inboxField(item, 'full_name');
                  final department = inboxField(item, 'department');
                  final converted = s(
                    item['converted_application_id'],
                  ).isNotEmpty;
                  return Card(
                    child: ListTile(
                      key: ValueKey('submission-${item['id']}'),
                      leading: Icon(
                        converted
                            ? Icons.check_circle_outline
                            : Icons.hourglass_top,
                        color: converted ? Colors.green : null,
                      ),
                      title: Text(
                        name.isEmpty ? s(item['reference']) : name,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${department.isEmpty ? t('Department not mapped', 'القسم غير محدد') : department} · ${formatDate(s(item['submitted_at']))} · ${s(item['reference'])} · ${inboxTitle(item)}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: TextButton(
                        onPressed: () => viewSubmission(item),
                        child: Text(
                          converted
                              ? t('Open applicant', 'فتح ملف المتقدم')
                              : t('Review', 'مراجعة'),
                        ),
                      ),
                      onTap: () => viewSubmission(item),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ),
    ],
  );
  Future<void> setFormActive(Record f, bool active) async {
    setState(() => busy = true);
    try {
      await api.post('staff/forms/${f['form_id']}/activation', {
        'active': active,
      });
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (mounted) await load();
  }

  Future<void> previewForm(Record f) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        child: SizedBox(
          width: 680,
          height: 820,
          child: PublicFormPage(
            formId: s(f['form_id']),
            previewForm: f['form'] as Record,
            api: api,
          ),
        ),
      ),
    );
  }

  Future<void> confirmDelete(Record f) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          t('Move form to deleted items?', 'نقل النموذج إلى المحذوفات؟'),
        ),
        content: Text(
          t(
            'Published versions and submitted applications will be preserved.',
            'ستبقى الإصدارات المنشورة والطلبات المرتبطة محفوظة.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(t('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(t('Move to deleted', 'نقل للمحذوفات')),
          ),
        ],
      ),
    );
    if (yes != true) return;
    setState(() => busy = true);
    try {
      await api.post('staff/forms/${f['form_id']}/delete', {});
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (mounted) await refreshFormsOnly();
  }

  Future<void> restoreDeleted(Record f) async {
    setState(() => busy = true);
    try {
      await api.post('staff/forms/${f['form_id']}/restore-deleted', {});
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (mounted) await refreshFormsOnly();
  }

  Future<void> permanentlyDelete(Record f) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('Delete form permanently?', 'حذف النموذج نهائياً؟')),
        content: Text(
          t(
            'The form and its version history will be removed permanently. Submitted applications and their attachments will remain in HR.',
            'سيُحذف النموذج وسجل إصداراته نهائياً. ستبقى الطلبات المقدمة ومرفقاتها محفوظة في HR.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(t('Cancel', 'إلغاء')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(t('Delete permanently', 'حذف نهائي')),
          ),
        ],
      ),
    );
    if (yes != true) return;
    setState(() => busy = true);
    try {
      await api.post('staff/forms/${f['form_id']}/permanent-delete', {});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t(
                'Form deleted; submissions were preserved.',
                'حُذف النموذج وبقيت الطلبات محفوظة.',
              ),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (mounted) await refreshFormsOnly();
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
    if (!converting.add(submissionId)) return;
    final applicantId = 'M-$submissionId';
    if (mounted) setState(() {});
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
