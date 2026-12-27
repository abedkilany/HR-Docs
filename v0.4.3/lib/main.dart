import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:file_selector/file_selector.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'model.dart';
import 'department_settings.dart';
import 'store.dart';
import 'profile.dart';
import 'audit_page.dart';
import 'save_file.dart';
import 'forms_page.dart';
import 'forms_api.dart';
import 'app_config.dart';

const red = Color(0xffe91e2b),
    ink = Color(0xff20252e),
    background = Color(0xfff5f6f8),
    muted = Color(0xff687180),
    line = Color(0xffe8ebef);
// Keep Web typography bilingual regardless of the selected interface locale.
// Native Windows keeps its existing font selection and component styles.
const String? _webFontFamily = kIsWeb ? 'NotoSansArabic' : null;
const List<String>? _webFontFallback = kIsWeb ? ['Roboto'] : null;
const fieldBorder = OutlineInputBorder(
  borderRadius: BorderRadius.all(Radius.circular(8)),
  borderSide: BorderSide(color: Color(0xffdce1e7)),
);
Color statusColor(String k) => switch (k) {
  "new" => const Color(0xff3262a3),
  "review" => const Color(0xff936b0f),
  "interview" || "training" => const Color(0xff754bb1),
  "approved" || "hired" || "finished" => const Color(0xff18724b),
  "rejected" => const Color(0xffb32735),
  "done" => const Color(0xff345eaa),
  _ => const Color(0xff616c7a),
};
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  tzdata.initializeTimeZones();
  final formId = Uri.base.queryParameters['apply'];
  runApp(
    formId == null
        ? RecruitmentApp(store: WorkspaceStore())
        : PublicFormApp(formId: formId),
  );
}

class RecruitmentApp extends StatefulWidget {
  const RecruitmentApp({super.key, required this.store});
  final WorkspaceStore store;
  @override
  State<RecruitmentApp> createState() => _RecruitmentAppState();
}

class _RecruitmentAppState extends State<RecruitmentApp> {
  @override
  void initState() {
    super.initState();
    widget.store.addListener(update);
    unawaited(widget.store.initialize());
  }

  void update() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.store.removeListener(update);
    widget.store.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: hrApplicationTitle,
    locale: Locale(widget.store.ar ? 'ar' : 'en'),
    supportedLocales: const [Locale('en'), Locale('ar')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: red,
        primary: red,
        surface: Colors.white,
      ),
      scaffoldBackgroundColor: background,
      fontFamily: kIsWeb
          ? _webFontFamily
          : (widget.store.ar ? 'Tahoma' : 'Segoe UI'),
      fontFamilyFallback: _webFontFallback,
      textTheme: const TextTheme(
        bodyMedium: TextStyle(
          fontFamily: _webFontFamily,
          fontFamilyFallback: _webFontFallback,
          fontSize: 14,
          color: ink,
        ),
        bodySmall: TextStyle(
          fontFamily: _webFontFamily,
          fontFamilyFallback: _webFontFallback,
          fontSize: 12,
          color: muted,
        ),
        titleLarge: TextStyle(
          fontFamily: _webFontFamily,
          fontFamilyFallback: _webFontFallback,
          fontSize: 17,
          fontWeight: FontWeight.w700,
          color: ink,
        ),
        titleMedium: TextStyle(
          fontFamily: _webFontFamily,
          fontFamilyFallback: _webFontFallback,
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: ink,
        ),
      ),
      inputDecorationTheme: const InputDecorationTheme(
        border: fieldBorder,
        enabledBorder: fieldBorder,
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(8)),
          borderSide: BorderSide(color: red, width: 1.5),
        ),
        isDense: true,
        filled: true,
        fillColor: Colors.white,
        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        labelStyle: TextStyle(
          fontFamily: _webFontFamily,
          fontFamilyFallback: _webFontFallback,
          color: muted,
          fontSize: 12,
        ),
        hintStyle: TextStyle(
          fontFamily: _webFontFamily,
          fontFamilyFallback: _webFontFallback,
          color: muted,
          fontSize: 13,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: red,
          foregroundColor: Colors.white,
          minimumSize: const Size(0, 40),
          padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 11),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: const TextStyle(
            fontFamily: _webFontFamily,
            fontFamilyFallback: _webFontFallback,
            fontWeight: FontWeight.w600,
            fontSize: 14,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          backgroundColor: Colors.white,
          foregroundColor: ink,
          side: const BorderSide(color: Color(0xffdce1e7)),
          minimumSize: const Size(0, 38),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: const TextStyle(
            fontFamily: _webFontFamily,
            fontFamilyFallback: _webFontFallback,
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
        ),
      ),
      dividerTheme: const DividerThemeData(color: line, thickness: 1),
      cardTheme: CardThemeData(
        color: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(13),
          side: const BorderSide(color: line),
        ),
      ),
      dataTableTheme: const DataTableThemeData(
        headingRowColor: WidgetStatePropertyAll(Color(0xfffafbfc)),
        headingTextStyle: TextStyle(
          fontFamily: _webFontFamily,
          fontFamilyFallback: _webFontFallback,
          fontSize: 12,
          color: muted,
          fontWeight: FontWeight.w600,
        ),
        dataTextStyle: TextStyle(
          fontFamily: _webFontFamily,
          fontFamilyFallback: _webFontFallback,
          fontSize: 13,
          color: ink,
        ),
        dividerThickness: 1,
        dataRowMinHeight: 57,
        dataRowMaxHeight: 65,
        horizontalMargin: 17,
        columnSpacing: 24,
      ),
    ),
    home: Workspace(store: widget.store),
  );
}

const pages = {
  'overview': ['Overview', 'نظرة عامة', Icons.dashboard_outlined],
  'applicants': ['Applicants', 'المتقدمون', Icons.people_outline],
  'interviews': ['Interviews', 'المقابلات', Icons.calendar_month_outlined],
  'waiting': ['Waiting list', 'لائحة الانتظار', Icons.pause_circle_outline],
  'approved': ['Approved', 'المقبولون', Icons.check_circle_outline],
  'rejected': ['Rejected', 'المرفوضون', Icons.cancel_outlined],
  'training': ['Training', 'التدريب', Icons.school_outlined],
  'archive': ['Archive', 'الأرشيف', Icons.archive_outlined],
  'trash': ['Trash', 'الطلبات المحذوفة', Icons.delete_outline],
  'reports': ['Reports', 'التقارير', Icons.bar_chart_outlined],
  'forms': ['Recruitment forms', 'نماذج التوظيف', Icons.dynamic_form_outlined],
  'audit': ['Audit log', 'سجل العمليات', Icons.history],
  'settings': ['Settings', 'الإعدادات', Icons.settings_outlined],
};

class Workspace extends StatefulWidget {
  const Workspace({super.key, required this.store});
  final WorkspaceStore store;
  @override
  State<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<Workspace> {
  String page = 'overview', query = '', dep = '', status = '';
  int offset = 0;
  Record? profileRecord;
  String profileRevision = '';
  bool addingProfile = false;
  GlobalKey<ProfileEditorState> editorKey = GlobalKey<ProfileEditorState>();
  final search = TextEditingController();
  WorkspaceStore get store => widget.store;
  bool get ar => store.ar;
  String t(String a, String b) => ar ? b : a;
  String label(List<String> values) => values[ar ? 1 : 0];
  String name(Record p) => s(ar && s(p['ar']).isNotEmpty ? p['ar'] : p['en']);
  String department(Record p) =>
      label(store.departments[p['dep']] ?? store.departments['other']!);
  String state(Record p) => label(states[p['state']] ?? states['new']!);
  String title(String k) => pages[k]![ar ? 1 : 0] as String;
  String get crumb => profileRecord != null
      ? t('Applicant profile', 'ملف المتقدم')
      : title(page);
  List<Record> get active =>
      store.visible.values.where((p) => !archived(p) && !trashed(p)).toList();
  List<Record> subset(String k) {
    final a = active;
    switch (k) {
      case 'archive':
        return store.visible.values
            .where((p) => archived(p) && !trashed(p))
            .toList();
      case 'trash':
        return store.visible.values.where(trashed).toList();
      case 'interviews':
        return a
            .where(
              (p) =>
                  ['interview', 'done', 'noShow'].contains(p['state']) ||
                  s(p['meeting']).isNotEmpty,
            )
            .toList();
      case 'waiting':
        return a.where((p) => p['state'] == 'hold').toList();
      case 'approved':
        return a
            .where((p) => ['approved', 'hired'].contains(p['state']))
            .toList();
      case 'rejected':
        return a.where((p) => p['state'] == 'rejected').toList();
      case 'training':
        return a.where((p) => trainee(p, today())).toList();
      default:
        return a;
    }
  }

  List<Record> get alerts => active.where((p) {
    if (!trainee(p, today())) return false;
    final n = daysSince(p, today());
    return n == null || (n >= -3 && n < 0) || (n >= 12 && n < 30) || n >= 30;
  }).toList();
  Future<void> go(String p) async {
    if (profileRecord != null &&
        !(await (editorKey.currentState?.canLeave() ?? Future.value(true)))) {
      return;
    }
    if (!mounted) return;
    setState(() {
      profileRecord = null;
      page = p;
      query = '';
      search.clear();
      dep = '';
      status = '';
      offset = 0;
    });
  }

  void notice(String m) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
    }
  }

  Future<void> action(FutureOr<void> Function() fn) async {
    try {
      await fn();
    } catch (e) {
      notice(s(e));
    }
  }

  Future<void> open(Record p, {bool adding = false}) async {
    if (trashed(p) || purged(p)) return;
    if (profileRecord != null &&
        !(await (editorKey.currentState?.canLeave() ?? Future.value(true)))) {
      return;
    }
    if (!mounted) return;
    setState(() {
      editorKey = GlobalKey<ProfileEditorState>();
      profileRecord = copyRecord(p);
      profileRevision = store.revisions[s(p['id'])] ?? '';
      addingProfile = adding;
    });
  }

  void closeProfile() {
    if (mounted) setState(() => profileRecord = null);
  }

  void add() => open({
    'id': 'M-${uuid()}',
    'source': 'manual',
    'en': '',
    'ar': '',
    'dep': 'data',
    'date': today(),
    'state': 'new',
    'history': [],
    'answers': [],
  }, adding: true);
  Future<void> backup() async {
    final raw = jsonEncode({
      'schema': 1,
      'kind': 'ali-baba-recruitment',
      'records': store.visible.values.toList(),
      'pending': store.pending,
      'conflicts': store.conflicts,
    });
    if (await saveBytes(
      'Ali_Baba_HR_PRIVATE_Recovery.json',
      Uint8List.fromList(utf8.encode(raw)),
      mimeType: 'application/json',
      types: const [
        XTypeGroup(label: 'JSON', extensions: ['json']),
      ],
    )) {
      notice(t('Private backup saved', 'تم حفظ النسخة الخاصة'));
    }
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Widget card(Widget child) => Card(
    margin: EdgeInsets.zero,
    child: Padding(padding: const EdgeInsets.all(20), child: child),
  );
  Widget head(String h, String sub, {Widget? end}) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t('HR WORKSPACE', 'مساحة عمل الموارد البشرية'),
              style: const TextStyle(
                color: Colors.blueGrey,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              h,
              style: const TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w700,
                color: ink,
              ),
            ),
            const SizedBox(height: 5),
            Text(sub, style: const TextStyle(color: Colors.blueGrey)),
          ],
        ),
      ),
      if (end != null) end,
    ],
  );
  Widget chip(String text, {Color color = muted}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .10),
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(
      text,
      style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 12),
    ),
  );
  String get syncLabel => store.connecting
      ? t('Signing in…', 'جارٍ تسجيل الدخول…')
      : store.busy
      ? t('Synchronizing…', 'جارٍ المزامنة…')
      : store.error.isNotEmpty
      ? t('Sync / connection error', 'خطأ في المزامنة أو الاتصال')
      : store.pending.isNotEmpty
      ? t('Pending saves', 'حفظ غير مؤكد')
      : store.google.connected && store.loaded
      ? t('Google synced', 'Google · تمت المزامنة')
      : t('Google disconnected', 'Google غير متصل');
  Widget navigation() => Container(
    width: 238,
    color: Colors.white,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(29, 28, 29, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Image.asset(
                'assets/logo.png',
                width: 155,
                height: 48,
                fit: BoxFit.contain,
              ),
              const SizedBox(height: 10),
              Text(
                t('Recruitment management', 'نظام إدارة التوظيف'),
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: muted,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 28),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 29),
          child: Text(
            t('WORKSPACE', 'مساحة العمل'),
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: muted,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 17),
            children: [
              for (final e in pages.entries)
                if (e.key != 'forms' || FormsApi.availableForPlatform)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Material(
                      color: page == e.key
                          ? const Color(0xfffff0f0)
                          : Colors.white,
                      borderRadius: BorderRadius.circular(9),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(9),
                        onTap: () => go(e.key),
                        child: Container(
                          height: 41,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Row(
                            children: [
                              Icon(
                                e.value[2] as IconData,
                                size: 20,
                                color: page == e.key ? red : muted,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  title(e.key),
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: page == e.key
                                        ? const Color(0xffc71425)
                                        : const Color(0xff555f6d),
                                  ),
                                ),
                              ),
                              if ([
                                'waiting',
                                'approved',
                                'rejected',
                                'training',
                                'archive',
                                'trash',
                              ].contains(e.key))
                                Text(
                                  '${subset(e.key).length}',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: muted,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              if (page == e.key) ...[
                                const SizedBox(width: 6),
                                Container(
                                  width: 3,
                                  height: 28,
                                  decoration: BoxDecoration(
                                    color: red,
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(17, 12, 17, 25),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xfff7f8fa),
              border: Border.all(color: line),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color:
                            store.google.connected &&
                                store.error.isEmpty &&
                                store.loaded
                            ? const Color(0xff167a55)
                            : const Color(0xffe1a000),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Flexible(
                      child: Text(
                        kIsWeb ? 'Web · 0.4.5' : 'Windows · 0.4.5',
                        key: Key('sidebar-version'),
                        softWrap: true,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  syncLabel,
                  style: TextStyle(
                    fontSize: 12,
                    color: store.error.isNotEmpty ? red : muted,
                  ),
                ),
                if (store.pending.isNotEmpty || store.conflicts.isNotEmpty)
                  Text(
                    '${store.pending.length} / ${store.conflicts.length}',
                    style: const TextStyle(fontSize: 12),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
  Widget topBar() => Container(
    height: 76,
    decoration: const BoxDecoration(
      color: Colors.white,
      border: Border(bottom: BorderSide(color: line)),
    ),
    padding: const EdgeInsets.symmetric(horizontal: 34),
    child: Row(
      children: [
        Expanded(
          child: Text.rich(
            TextSpan(
              style: const TextStyle(fontSize: 13, color: muted),
              children: [
                TextSpan(text: '${t('Recruitment', 'التوظيف')} / '),
                TextSpan(
                  text: crumb,
                  style: const TextStyle(
                    color: ink,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
        chip(
          t('PRIVATE WORKSPACE', 'مساحة خاصة'),
          color: const Color(0xff947000),
        ),
        const SizedBox(width: 14),
        Badge(
          isLabelVisible: alerts.isNotEmpty,
          label: Text('${alerts.length}'),
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              border: Border.all(color: line),
              borderRadius: BorderRadius.circular(10),
            ),
            child: IconButton(
              onPressed: showAlerts,
              icon: const Icon(Icons.notifications_none, size: 21),
              padding: EdgeInsets.zero,
            ),
          ),
        ),
        const SizedBox(width: 14),
        OutlinedButton(
          onPressed: store.ready ? store.language : null,
          child: Text(ar ? 'English' : 'العربية'),
        ),
        const SizedBox(width: 14),
        const CircleAvatar(
          radius: 17,
          backgroundColor: Color(0xfffbe8e9),
          foregroundColor: Color(0xffb91624),
          child: Text(
            'HR',
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
          ),
        ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Row(
      children: [
        navigation(),
        const VerticalDivider(width: 1),
        Expanded(
          child: Column(
            children: [
              topBar(),
              SizedBox(
                height: 2,
                child: store.busy
                    ? const LinearProgressIndicator(minHeight: 2)
                    : null,
              ),
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: !store.ready
                          ? Center(
                              child: store.error.isEmpty
                                  ? const CircularProgressIndicator()
                                  : Text(store.error),
                            )
                          : profileRecord != null && (!kIsWeb || store.loaded)
                          ? ProfileEditor(
                              key: editorKey,
                              store: store,
                              record: profileRecord!,
                              revision: profileRevision,
                              adding: addingProfile,
                              onClosed: closeProfile,
                            )
                          : SingleChildScrollView(
                              key: PageStorageKey(page),
                              padding: const EdgeInsets.fromLTRB(
                                34,
                                30,
                                34,
                                48,
                              ),
                              child: Center(
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 1482,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      if (store.error.isNotEmpty)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            bottom: 14,
                                          ),
                                          child: card(
                                            Row(
                                              children: [
                                                const Icon(
                                                  Icons.warning_amber,
                                                  color: red,
                                                ),
                                                const SizedBox(width: 10),
                                                Expanded(
                                                  child: Text(store.error),
                                                ),
                                                if (store.google.connected)
                                                  TextButton(
                                                    onPressed: () =>
                                                        store.sync(),
                                                    child: Text(
                                                      t(
                                                        'Retry',
                                                        'إعادة المحاولة',
                                                      ),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      if (store.readOnly && store.loaded)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            bottom: 12,
                                          ),
                                          child: Text(
                                            t(
                                              'Connect before editing',
                                              'اتصل قبل التعديل',
                                            ),
                                            style: const TextStyle(
                                              color: Colors.blueGrey,
                                            ),
                                          ),
                                        ),
                                      if (page == 'settings')
                                        Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            settings(),
                                            const SizedBox(height: 18),
                                            DepartmentSettings(
                                              store: store,
                                              ar: ar,
                                            ),
                                          ],
                                        )
                                      else if (!store.loaded)
                                        card(
                                          Column(
                                            children: [
                                              head(
                                                t(
                                                  'Connect to Google',
                                                  'الاتصال مع Google',
                                                ),
                                                kIsWeb
                                                    ? t(
                                                        'Open the deployed HTTPS application to connect.',
                                                        'افتح رابط التطبيق المنشور للاتصال.',
                                                      )
                                                    : t(
                                                        'All applications and HR records load automatically.',
                                                        'تُجلب جميع الطلبات وسجلات HR تلقائياً.',
                                                      ),
                                              ),
                                              const SizedBox(height: 18),
                                              FilledButton(
                                                onPressed: () => go('settings'),
                                                child: Text(
                                                  t(
                                                    'Open settings',
                                                    'فتح الإعدادات',
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        )
                                      else if (page == 'overview')
                                        overview()
                                      else if (page == 'reports')
                                        reports()
                                      else if (page == 'forms')
                                        const SizedBox.shrink()
                                      else if (page == 'audit')
                                        AuditPage(entries: store.audit, ar: ar)
                                      else
                                        listing(),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                    ),
                    Positioned.fill(
                      child: Offstage(
                        offstage: page != 'forms' || !store.ready,
                        child: FormsAdminPage(ar: ar, store: store),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
  Widget overview() {
    final a = active;
    final stats = [
      (
        t('Active applications', 'الطلبات النشطة'),
        a.length,
        Icons.people_outline,
        'applicants',
        red,
      ),
      (
        t('Awaiting review', 'بانتظار المراجعة'),
        a.where((p) => ['new', 'review'].contains(p['state'])).length,
        Icons.inbox_outlined,
        'applicants',
        const Color(0xffa27808),
      ),
      (
        t('Interviews', 'المقابلات'),
        subset('interviews').length,
        Icons.calendar_month,
        'interviews',
        muted,
      ),
      (
        t('Training', 'التدريب'),
        subset('training').length,
        Icons.school_outlined,
        'training',
        const Color(0xff167a55),
      ),
    ];
    final ranked = store.departments.entries.toList()
      ..sort(
        (x, y) => a
            .where((p) => p['dep'] == y.key)
            .length
            .compareTo(a.where((p) => p['dep'] == x.key).length),
      );
    final deptCard = card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t('Applications by department', 'الطلبات حسب القسم'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 6),
          Text(
            t('Distribution of current applications', 'توزيع الطلبات الحالية'),
            style: const TextStyle(color: muted, fontSize: 12),
          ),
          const SizedBox(height: 16),
          for (final (i, e) in ranked.indexed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(
                children: [
                  SizedBox(
                    width: 135,
                    child: Text(
                      label(e.value),
                      style: const TextStyle(fontSize: 12),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: a.isEmpty
                            ? 0
                            : a.where((p) => p['dep'] == e.key).length /
                                  a.length,
                        color: i < 2 ? red : const Color(0xfff19a9d),
                        backgroundColor: const Color(0xfff0f2f5),
                        minHeight: 9,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 32,
                    child: Text(
                      '${a.where((p) => p['dep'] == e.key).length}',
                      textAlign: TextAlign.end,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    final statusCard = card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t('Application status', 'حالات الطلبات'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 6),
          Text(
            t('Manual HR decisions', 'قرارات الموارد البشرية اليدوية'),
            style: const TextStyle(color: muted, fontSize: 12),
          ),
          const SizedBox(height: 16),
          if (a.isNotEmpty)
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                height: 12,
                child: Row(
                  children: [
                    for (final e in states.entries)
                      if (a.any((p) => p['state'] == e.key))
                        Expanded(
                          flex: a.where((p) => p['state'] == e.key).length,
                          child: Container(color: statusColor(e.key)),
                        ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 10),
          for (final e in states.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: statusColor(e.key),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      label(e.value),
                      style: const TextStyle(fontSize: 12, color: muted),
                    ),
                  ),
                  Text(
                    '${a.where((p) => p['state'] == e.key).length}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    final recent = a.toList()
      ..sort((x, y) => s(y['date']).compareTo(s(x['date'])));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        head(
          t('Recruitment overview', 'نظرة عامة على التوظيف'),
          t(
            'Track applications and manage next steps.',
            'تابع طلبات التوظيف وخطوات العمل القادمة.',
          ),
          end: FilledButton.icon(
            onPressed: () => go('applicants'),
            icon: const Icon(Icons.arrow_forward, size: 17),
            label: Text(t('View applicants', 'عرض المتقدمين')),
          ),
        ),
        const SizedBox(height: 24),
        LayoutBuilder(
          builder: (c, b) {
            final cols = b.maxWidth >= 820 ? 4 : 2;
            final width = (b.maxWidth - (cols - 1) * 15) / cols;
            return Wrap(
              spacing: 15,
              runSpacing: 15,
              children: [
                for (final v in stats)
                  SizedBox(
                    width: width,
                    child: Card(
                      margin: EdgeInsets.zero,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(13),
                        onTap: () => go(v.$4),
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      v.$1,
                                      style: const TextStyle(
                                        color: muted,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  Container(
                                    width: 35,
                                    height: 35,
                                    decoration: BoxDecoration(
                                      color: v.$5.withValues(alpha: .10),
                                      borderRadius: BorderRadius.circular(9),
                                    ),
                                    child: Icon(v.$3, color: v.$5, size: 20),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Text(
                                '${v.$2}',
                                style: const TextStyle(
                                  fontSize: 34,
                                  fontWeight: FontWeight.w700,
                                  color: ink,
                                ),
                              ),
                              Text(
                                t('Current records', 'السجلات الحالية'),
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 20),
        LayoutBuilder(
          builder: (c, b) => b.maxWidth >= 750
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 12, child: deptCard),
                    const SizedBox(width: 18),
                    Expanded(flex: 9, child: statusCard),
                  ],
                )
              : Column(
                  children: [deptCard, const SizedBox(height: 18), statusCard],
                ),
        ),
        const SizedBox(height: 20),
        card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      t('Recent applications', 'أحدث الطلبات'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  TextButton(
                    onPressed: () => go('applicants'),
                    child: Text(t('View all', 'عرض الكل')),
                  ),
                ],
              ),
              for (final p in recent.take(5))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: initial(p),
                  title: Text(
                    name(p),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(department(p)),
                  trailing: chip(state(p), color: statusColor(s(p['state']))),
                  onTap: () => open(p),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget initial(Record p) {
    final n = name(p).trim();
    return Container(
      width: 32,
      height: 32,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0xfff1f2f5),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        n.isEmpty ? '—' : n.substring(0, 1),
        style: const TextStyle(
          fontSize: 12,
          color: muted,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  String remaining(Record p) {
    final days = trashDaysLeft(p, DateTime.now());
    return days == null
        ? t('Date needs review', 'تاريخ يحتاج مراجعة')
        : days == 0
        ? t('Awaiting removal', 'بانتظار الحذف')
        : t('$days days', '$days يوماً');
  }

  bool trashAllowed(Record p) =>
      !store.readOnly &&
      store.loaded &&
      store.google.connected &&
      !store.isPending(s(p['id'])) &&
      !store.hasConflict(s(p['id']));
  Future<void> trashOperation(Record p, String kind) async {
    final id = s(p['id']), revision = store.revisions[id] ?? '';
    final title = kind == 'delete'
        ? t('Move to Trash?', 'نقل إلى الطلبات المحذوفة؟')
        : kind == 'restore'
        ? t('Restore to Archive?', 'استعادة إلى الأرشيف؟')
        : t('Permanently delete from the app?', 'حذف نهائي من التطبيق؟');
    final detail = kind == 'delete'
        ? t(
            'The application will be recoverable for 30 days.',
            'يمكن استعادة الطلب لمدة 30 يوماً.',
          )
        : kind == 'restore'
        ? t(
            'The application will return to Archive.',
            'سيعود الطلب إلى الأرشيف.',
          )
        : t(
            'This cannot be undone in the app. Original Google Form responses, past journal entries and backups are retained.',
            'لا يمكن التراجع داخل التطبيق. تبقى إجابات النموذج الأصلية وسجل Google السابق والنسخ الاحتياطية.',
          );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(detail),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(t('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(t('Confirm', 'تأكيد')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await action(() {
      store.changeTrash(id, revision, kind);
    });
  }

  Widget rowActions(Record p) {
    final allowed = trashAllowed(p);
    if (page == 'trash') {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(
            key: ValueKey('trash-restore-${p['id']}'),
            onPressed:
                allowed &&
                    trashDeadline(p) != null &&
                    !trashDue(p, DateTime.now())
                ? () => trashOperation(p, 'restore')
                : null,
            child: Text(t('Restore', 'استعادة')),
          ),
          TextButton(
            key: ValueKey('trash-purge-${p['id']}'),
            onPressed: allowed ? () => trashOperation(p, 'purge') : null,
            style: TextButton.styleFrom(foregroundColor: red),
            child: Text(t('Delete permanently', 'حذف نهائي')),
          ),
        ],
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (page == 'archive')
          IconButton(
            key: ValueKey('archive-delete-${p['id']}'),
            tooltip: t('Move to Trash', 'حذف الطلب'),
            onPressed: allowed ? () => trashOperation(p, 'delete') : null,
            icon: const Icon(Icons.delete_outline, color: red, size: 20),
          ),
        IconButton(
          tooltip: t('Open applicant', 'فتح ملف المتقدم'),
          onPressed: () => open(p),
          icon: const Icon(Icons.chevron_right, size: 20),
        ),
      ],
    );
  }

  Widget listing() {
    final rows =
        subset(page)
            .where(
              (p) =>
                  (dep.isEmpty || p['dep'] == dep) &&
                  (status.isEmpty || p['state'] == status) &&
                  (query.isEmpty ||
                      [
                        p['en'],
                        p['ar'],
                        p['phone'],
                        p['email'],
                        p['id'],
                      ].any((v) => norm(s(v)).contains(norm(query)))),
            )
            .toList()
          ..sort((a, b) => s(b['date']).compareTo(s(a['date'])));
    final start = offset >= rows.length ? 0 : offset,
        end = (start + 40).clamp(0, rows.length).toInt();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        head(
          title(page),
          t('${rows.length} matching records', '${rows.length} سجلاً مطابقاً'),
          end: page == 'applicants'
              ? FilledButton.icon(
                  onPressed: store.readOnly ? null : add,
                  icon: const Icon(Icons.add),
                  label: Text(t('Add applicant', 'إضافة متقدم')),
                )
              : null,
        ),
        const SizedBox(height: 20),
        card(
          Column(
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 260,
                    child: TextField(
                      key: const Key('search'),
                      controller: search,
                      onChanged: (v) => setState(() {
                        query = v;
                        offset = 0;
                      }),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: t(
                          'Search name, phone, email',
                          'بحث بالاسم أو الهاتف أو البريد',
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 205,
                    child: DropdownButtonFormField<String>(
                      key: ValueKey('dep-$dep'),
                      initialValue: dep,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: t('Department', 'القسم'),
                      ),
                      items: [
                        DropdownMenuItem(
                          value: '',
                          child: Text(t('All departments', 'جميع الأقسام')),
                        ),
                        for (final e in store.departments.entries)
                          DropdownMenuItem(
                            value: e.key,
                            child: Text(
                              label(e.value),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) => setState(() {
                        dep = v ?? '';
                        offset = 0;
                      }),
                    ),
                  ),
                  SizedBox(
                    width: 205,
                    child: DropdownButtonFormField<String>(
                      key: ValueKey('state-$status'),
                      initialValue: status,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: t('Status', 'الحالة'),
                      ),
                      items: [
                        DropdownMenuItem(
                          value: '',
                          child: Text(t('All statuses', 'جميع الحالات')),
                        ),
                        for (final e in states.entries)
                          DropdownMenuItem(
                            value: e.key,
                            child: Text(
                              label(e.value),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) => setState(() {
                        status = v ?? '';
                        offset = 0;
                      }),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              LayoutBuilder(
                builder: (c, box) => SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: box.maxWidth),
                    child: DataTable(
                      headingRowColor: const WidgetStatePropertyAll(
                        Color(0xfffafbfc),
                      ),
                      columns: [
                        DataColumn(label: Text(t('Applicant', 'المتقدم'))),
                        DataColumn(label: Text(t('Department', 'القسم'))),
                        DataColumn(
                          label: Text(
                            page == 'trash'
                                ? t('Deleted on', 'تاريخ الحذف')
                                : page == 'interviews'
                                ? t('Interview', 'المقابلة')
                                : t('Date', 'التاريخ'),
                          ),
                        ),
                        DataColumn(
                          label: Text(
                            page == 'trash'
                                ? t('Days remaining', 'الأيام المتبقية')
                                : t('Status', 'الحالة'),
                          ),
                        ),
                        const DataColumn(label: Text('')),
                      ],
                      rows: [
                        for (final p in rows.sublist(start, end))
                          DataRow(
                            cells: [
                              DataCell(
                                SizedBox(
                                  width: 225,
                                  child: Row(
                                    children: [
                                      initial(p),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              name(p),
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            Text(
                                              s(p['id']),
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 10,
                                                color: muted,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                onTap: page == 'trash' ? null : () => open(p),
                              ),
                              DataCell(Text(department(p))),
                              DataCell(
                                Text(
                                  page == 'trash'
                                      ? s(p['deletedAt']).split('T').first
                                      : s(
                                          p[page == 'interviews'
                                              ? 'meeting'
                                              : 'date'],
                                        ).replaceFirst('T', ' '),
                                ),
                              ),
                              DataCell(
                                chip(
                                  page == 'trash'
                                      ? remaining(p)
                                      : page == 'training'
                                      ? label(
                                          trainingLabels[trainingStatus(
                                                p,
                                                today(),
                                              )] ??
                                              trainingLabels['unknown']!,
                                        )
                                      : page == 'archive'
                                      ? t('Archived', 'مؤرشف')
                                      : state(p),
                                  color: store.isPending(s(p['id']))
                                      ? Colors.orange
                                      : statusColor(
                                          page == 'training'
                                              ? trainingStatus(p, today())
                                              : s(p['state']),
                                        ),
                                ),
                              ),
                              DataCell(rowActions(p)),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (rows.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    t('No matching applications', 'لا توجد طلبات مطابقة'),
                  ),
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  IconButton(
                    onPressed: start == 0
                        ? null
                        : () => setState(
                            () => offset = (start - 40)
                                .clamp(0, rows.length)
                                .toInt(),
                          ),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text('${rows.isEmpty ? 0 : start + 1}–$end / ${rows.length}'),
                  IconButton(
                    onPressed: end >= rows.length
                        ? null
                        : () => setState(() => offset = end),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget reports() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      head(
        t('Reports', 'التقارير'),
        t('Current recruitment status', 'حالة التوظيف الحالية'),
        end: OutlinedButton.icon(
          onPressed: store.readOnly ? null : () => action(exportCsv),
          icon: const Icon(Icons.download),
          label: Text(t('Export CSV', 'تصدير CSV')),
        ),
      ),
      const SizedBox(height: 20),
      card(
        Column(
          children: [
            for (final e in states.entries)
              ListTile(
                title: Text(label(e.value)),
                trailing: Text(
                  '${active.where((p) => p['state'] == e.key).length}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ListTile(
              title: Text(t('Archived', 'الأرشيف')),
              trailing: Text('${subset('archive').length}'),
            ),
          ],
        ),
      ),
    ],
  );
  Future<void> exportCsv() async {
    String escape(dynamic v) {
      var str = s(v);
      if (RegExp(r'^\s*[=+\-@\t\r]').hasMatch(str)) str = "'$str";
      return '"${str.replaceAll('"', '""')}"';
    }

    final rows = [
      [
        'ID',
        'Name',
        'Department',
        'Status',
        'Interview',
        'Manual rating',
        'Salary',
        'Training',
        'Archived',
      ],
      for (final p in store.visible.values.where((p) => !trashed(p)))
        [
          p['id'],
          p['en'],
          department(p),
          state(p),
          p['meeting'],
          p['rate'],
          p['salary'],
          trainingStatus(p, today()),
          p['archivedAt'],
        ],
    ];
    if (await saveBytes(
      'Recruitment_Report.csv',
      Uint8List.fromList(
        utf8.encode(
          '\ufeff${rows.map((r) => r.map(escape).join(',')).join('\r\n')}',
        ),
      ),
      mimeType: 'text/csv',
    )) {
      notice(t('Report exported', 'تم تصدير التقرير'));
    }
  }

  Widget settings() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      head(
        t('Settings', 'الإعدادات'),
        t(
          'Google Sheets is the source of truth.',
          'Google Sheets هو مصدر البيانات الأساسي.',
        ),
      ),
      const SizedBox(height: 20),
      card(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Google Drive / Sheets',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 10),
            Text(syncLabel),
            if (store.actor != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: SelectableText(
                  '${t('Google account', 'حساب Google')}: ${s(store.actor?['displayName'])} · ${s(store.actor?['emailAddress']).isNotEmpty ? s(store.actor?['emailAddress']) : s(store.actor?['permissionId'])}',
                ),
              ),
            if (store.google.sessionWarning.isNotEmpty)
              Text(
                store.google.sessionWarning,
                style: const TextStyle(color: red),
              ),
            Text(
              kIsWeb
                  ? t(
                      'Web workspace — keep this page open until pending saves are confirmed.',
                      'مساحة عمل Web — أبقِ الصفحة مفتوحة حتى يتم تأكيد الحفظ.',
                    )
                  : store.google.clientId != null
                  ? t('Google configuration saved', 'تم حفظ إعداد Google')
                  : t(
                      'Choose the Desktop OAuth JSON once',
                      'اختر ملف Desktop OAuth JSON مرة واحدة',
                    ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: [
                if (!kIsWeb)
                  OutlinedButton(
                    onPressed:
                        store.busy ||
                            store.connecting ||
                            store.pending.isNotEmpty
                        ? null
                        : () => action(() async {
                            final f = await openFile(
                              acceptedTypeGroups: const [
                                XTypeGroup(label: 'JSON', extensions: ['json']),
                              ],
                            );
                            if (f != null) {
                              await store.configure(await f.readAsString());
                            }
                          }),
                    child: Text(t('Google setup', 'إعداد Google')),
                  ),
                FilledButton(
                  onPressed:
                      store.google.clientId == null ||
                          store.connecting ||
                          store.busy ||
                          store.google.connected
                      ? null
                      : () => store.connect(),
                  child: Text(t('Connect Google', 'ربط Google')),
                ),
                OutlinedButton(
                  onPressed:
                      (!store.google.connected &&
                              store.google.sessionWarning.isEmpty) ||
                          store.busy ||
                          store.connecting
                      ? null
                      : store.disconnect,
                  child: Text(t('Disconnect', 'فصل الاتصال')),
                ),
                OutlinedButton(
                  onPressed: !store.google.connected
                      ? null
                      : () => store.sync(),
                  child: Text(t('Sync now', 'مزامنة الآن')),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              t(
                'Pending saves: ${store.pending.length} · Conflicts: ${store.conflicts.length}',
                'بانتظار الحفظ: ${store.pending.length} · التعارضات: ${store.conflicts.length}',
              ),
            ),
            if (kIsWeb &&
                (store.pending.isNotEmpty || store.conflicts.isNotEmpty))
              Text(
                t(
                  'Keep this page open. Unconfirmed edits are kept in memory only; export a private recovery copy if synchronization fails.',
                  'أبقِ الصفحة مفتوحة. التعديلات غير المؤكدة محفوظة في الذاكرة فقط؛ احفظ نسخة استرداد خاصة عند تعذر المزامنة.',
                ),
                style: const TextStyle(color: red),
              ),
            if (store.legacyExists)
              Text(
                t(
                  'Earlier local data remains separate.',
                  'البيانات المحلية القديمة محفوظة بشكل مستقل.',
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      card(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t('Backup and recovery', 'النسخ الاحتياطي والاسترداد'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed:
                  (!store.loaded &&
                      store.pending.isEmpty &&
                      store.conflicts.isEmpty)
                  ? null
                  : () => action(backup),
              icon: const Icon(Icons.backup_outlined),
              label: Text(
                t('Save private recovery copy', 'حفظ نسخة استرداد خاصة'),
              ),
            ),
            for (final e in store.conflicts)
              ListTile(
                title: Text(s((e['record'] as Map)['en'])),
                subtitle: Text(
                  t(
                    'Conflicting local revision retained',
                    'تم الاحتفاظ بالتعديل المتعارض',
                  ),
                ),
                trailing: TextButton(
                  onPressed: () => reviewConflict(e),
                  child: Text(t('Review', 'مراجعة')),
                ),
              ),
          ],
        ),
      ),
    ],
  );
  Future<void> reviewConflict(Record e) async {
    final local = copyRecord(e['record'] as Map),
        remote = store.records[s(e['applicant'])],
        revision = store.revisions[s(e['applicant'])];
    final result = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(t('Resolve conflict', 'معالجة التعارض')),
        content: SizedBox(
          width: 700,
          height: 420,
          child: ListView(
            children: [
              Text(
                t(
                  'Choose Google or explicitly apply your retained changes.',
                  'اختر نسخة Google أو طبّق تعديلك المحفوظ صراحةً.',
                ),
              ),
              for (final k in {...personalFields, ...hrFields}.where(
                (k) => ![
                  'cvAttachment',
                  'answers',
                  'history',
                  'trainingHistory',
                ].contains(k),
              ))
                if (jsonEncode(local[k]) != jsonEncode(remote?[k]))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Text(
                      '$k\nGoogle: ${s(remote?[k])}\n${t('Your edit', 'تعديلك')}: ${s(local[k])}',
                    ),
                  ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(t('Cancel', 'إلغاء')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(t('Keep Google', 'اعتماد Google')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(t('Apply my revision', 'اعتماد تعديلي')),
          ),
        ],
      ),
    );
    if (result != null) {
      await action(() {
        if (revision != store.revisions[s(e['applicant'])]) {
          throw StateError('Google revision changed. Reopen conflict review.');
        }
        store.resolve(e, result);
      });
    }
  }

  void showAlerts() {
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(t('Training notifications', 'تنبيهات التدريب')),
        content: SizedBox(
          width: 520,
          height: 400,
          child: alerts.isEmpty
              ? Center(
                  child: Text(t('No active notifications', 'لا توجد تنبيهات')),
                )
              : ListView(
                  children: [
                    for (final p in alerts)
                      ListTile(
                        title: Text(name(p)),
                        subtitle: Text(
                          label(
                            trainingLabels[trainingStatus(p, today())] ??
                                trainingLabels['unknown']!,
                          ),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () {
                          Navigator.pop(c);
                          open(p);
                        },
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
}
