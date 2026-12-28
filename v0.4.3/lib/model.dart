import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;
import 'package:timezone/timezone.dart' as tz;

typedef Record = Map<String, dynamic>;
Record copyRecord(Map r) =>
    Map<String, dynamic>.from(jsonDecode(jsonEncode(r)) as Map);
String formFieldAnswer(
  Map form,
  Map answers,
  String fieldKey, {
  required bool arabic,
}) {
  for (final dynamic raw in form['questions'] as List? ?? const []) {
    if (raw is! Map || raw['field_key'] != fieldKey) continue;
    final q = raw, value = answers[s(q['id'])];
    if (value == null) return '';
    if (value is Map && s(value['id']).isNotEmpty)
      return 'https://drive.google.com/file/d/${s(value['id'])}/view';
    if (value is List)
      return value
          .map((item) {
            if (item is Map && s(item['id']).isNotEmpty)
              return 'https://drive.google.com/file/d/${s(item['id'])}/view';
            for (final dynamic option in q['options'] as List? ?? const []) {
              if (option is Map && s(option['id']) == s(item))
                return s(option[arabic ? 'ar' : 'en']);
            }
            return s(item);
          })
          .join(', ');
    if (['choice', 'select', 'yes_no'].contains(q['type'])) {
      for (final dynamic item in q['options'] as List? ?? const []) {
        if (item is Map && s(item['id']) == s(value))
          return s(item[arabic ? 'ar' : 'en']);
      }
    }
    return s(value);
  }
  return '';
}

String s(dynamic x) => x?.toString() ?? '';
String uuid() {
  final b = List<int>.generate(16, (_) => Random.secure().nextInt(256));
  b[6] = (b[6] & 15) | 64;
  b[8] = (b[8] & 63) | 128;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

const departments = {
  'data': ['Data Entry', 'إدخال البيانات'],
  'cash': ['Cashier', 'الكاشير'],
  'buy': ['Procurement', 'المشتريات'],
  'fresh': ['Fresh Food', 'الأغذية الطازجة'],
  'market': ['Marketing', 'التسويق'],
  'warehouse': ['Warehouse', 'المستودع'],
  'manager': ['Manager / Supervisor', 'الإدارة والإشراف'],
  'hr': ['Human Resources', 'الموارد البشرية'],
  'account': ['Accounting', 'المحاسبة'],
  'events': ['Events', 'الفعاليات'],
  'sales': ['Sales', 'المبيعات'],
  'other': ['Other', 'أخرى'],
};
const defaultDepartments = departments;
const states = {
  'new': ['Not reviewed', 'لم يراجع'],
  'review': ['Under review', 'قيد المراجعة'],
  'interview': ['Interview scheduled', 'مقابلة مجدولة'],
  'done': ['Interview done', 'تمت المقابلة'],
  'hold': ['On hold', 'احتياط'],
  'approved': ['Approved', 'مقبول'],
  'hired': ['Hired', 'تم التوظيف'],
  'rejected': ['Rejected', 'مرفوض'],
  'noShow': ['Did not attend', 'لم يحضر'],
  'withdrawn': ['Withdrawn', 'انسحب'],
};
const trainingLabels = {
  'notStarted': ['Not started', 'لم يبدأ'],
  'training': ['Under training', 'قيد التدريب'],
  'finished': ['Finished training', 'أنهى التدريب'],
  'over30': ['30 days reached', 'بلغ 30 يوماً'],
  'legacy': ['Confirm start date', 'أكد تاريخ البدء'],
  'stopped': ['Training stopped', 'توقف التدريب'],
  'unknown': ['Not confirmed', 'غير مؤكدة'],
  'month': ['One month working', 'أكمل شهر عمل'],
};
const personalFields = [
  'en',
  'ar',
  'dep',
  'phone',
  'email',
  'date',
  'residence',
  'experience',
  'employmentStatus',
];
const hrFields = [
  'state',
  'rate',
  'expected',
  'notes',
  'recommendedDepartment',
  'decisionDate',
  'salary',
  'reason',
  'start',
  'meeting',
  'training',
  'trainingNotes',
  'trainingEnd',
  'trainingReview',
  'trainingStart',
  'trainingStopped',
  'archivedAt',
  'archiveReason',
  'autoArchivePaused',
  'trainingHistory',
  'history',
  'cvLinks',
  'cvAttachment',
  'profileOverrides',
  'deletedAt',
  'purgedAt',
  'trashAction',
];
String deptKey(String input) {
  final v = input.toLowerCase();
  for (final e in {
    'data': ['data entry'],
    'market': ['marketing'],
    'hr': ['human resources'],
    'manager': ['manager'],
    'account': ['accounting'],
    'buy': ['procurement', 'purchasing'],
    'events': ['events'],
    'cash': ['cashier'],
    'warehouse': ['warehouse'],
    'fresh': ['fresh food'],
    'sales': ['sales'],
  }.entries) {
    if (e.value.any(v.contains)) return e.key;
  }
  return 'other';
}

String norm(String v) => unorm
    .nfkc(v.trim())
    .toLowerCase()
    .replaceAll(RegExp(r'\s+', unicode: true), ' ');
String timestamp(String value) {
  final v = value.trim();
  final a = RegExp(
    r'^(\d{4})-(\d{1,2})-(\d{1,2})[ T](\d{1,2}):(\d{2}):(\d{2})(?:\.\d+)?$',
  ).firstMatch(v);
  int y, m, d, h, mi, se;
  if (a != null) {
    y = int.parse(a[1]!);
    m = int.parse(a[2]!);
    d = int.parse(a[3]!);
    h = int.parse(a[4]!);
    mi = int.parse(a[5]!);
    se = int.parse(a[6]!);
  } else {
    final b = RegExp(
      r'^(\d{1,2})/(\d{1,2})/(\d{4})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?(?:\s*(AM|PM))?$',
      caseSensitive: false,
    ).firstMatch(v);
    if (b == null) throw const FormatException('Unrecognized source timestamp');
    m = int.parse(b[1]!);
    d = int.parse(b[2]!);
    y = int.parse(b[3]!);
    h = int.parse(b[4]!);
    mi = int.parse(b[5]!);
    se = int.parse(b[6] ?? '0');
    if (b[7] != null) h = h % 12 + (b[7]!.toUpperCase() == 'PM' ? 12 : 0);
  }
  final dt = DateTime.utc(y, m, d, h, mi, se);
  if (dt.year != y ||
      dt.month != m ||
      dt.day != d ||
      dt.hour != h ||
      dt.minute != mi ||
      dt.second != se)
    throw const FormatException('Invalid source timestamp');
  return dt.toIso8601String().substring(0, 19);
}

String cell(List row, int i) => i < row.length ? s(row[i]) : '';
List<Record> mapSource(List rows) {
  if (rows.isEmpty || rows.first is! List)
    throw const FormatException('Source empty');
  final h = rows.first as List;
  if (cell(h, 0) != 'Timestamp' ||
      !cell(h, 1).contains('department') ||
      !cell(h, 2).contains('Full Name') ||
      !cell(h, 3).contains('Phone Number') ||
      !cell(h, 4).contains('Email Address'))
    throw const FormatException('Unexpected source headers');
  final occ = <String, int>{};
  final out = <Record>[];
  for (var i = 1; i < rows.length; i++) {
    final row = rows[i] as List;
    if (cell(row, 0).isEmpty) continue;
    final time = timestamp(cell(row, 0)),
        dep = deptKey(cell(row, 1)),
        name = cell(row, 2).trim(),
        phone = cell(row, 3),
        email = cell(row, 4);
    final identity = jsonEncode([
      dep,
      norm(name),
      phone.replaceAll(RegExp(r'[^0-9]'), '').replaceFirst(RegExp(r'^0+'), ''),
      norm(email),
    ]);
    final key = jsonEncode([identity, time]);
    final ordinal = occ.update(key, (v) => v + 1, ifAbsent: () => 1);
    final id =
        'G2-${sha256.convert(utf8.encode(jsonEncode([key, ordinal]))).toString().substring(0, 24)}';
    final answers = <List<String>>[];
    for (var j = 0; j < h.length; j++) {
      if (cell(h, j).trim().isNotEmpty && cell(row, j).trim().isNotEmpty)
        answers.add([cell(h, j), cell(row, j)]);
    }
    String answer(RegExp re) =>
        answers.where((a) => re.hasMatch(a[0])).map((a) => a[1]).firstOrNull ??
        '';
    out.add({
      'id': id,
      'en': name.isEmpty ? 'Unnamed applicant' : name,
      'ar': name.isEmpty ? 'Unnamed applicant' : name,
      'dep': dep,
      'phone': phone,
      'email': email,
      'date': time.substring(0, 10),
      'source': 'form',
      'sourceRef': 'Form Responses 1!${i + 1}',
      'sourceDepartment': cell(row, 1),
      'state': 'new',
      'expected': answer(
        RegExp('expected salary|الراتب المتوقع', caseSensitive: false),
      ),
      'residence': cell(row, 5),
      'employmentStatus': cell(row, 9),
      'answers': answers,
      'history': [],
      'matches': [],
    });
  }
  return out;
}

const journalHeaders = [
  'Event ID',
  'Applicant ID',
  'Parent revision',
  'Part index',
  'Part count',
  'Payload JSON',
  'Recorded UTC',
  'Schema',
];
const departmentCatalogId = 'SYS-DEPARTMENT-CATALOG';

class Ledger {
  final records = <String, Record>{};
  final revisions = <String, String>{};
  final accepted = <String>{}, rejected = <String>{}, seen = <String>{};
  final audit = <Record>[];
  Record? departmentCatalog;
}

Ledger replay(List rows) {
  if (rows.isEmpty ||
      rows.first is! List ||
      jsonEncode((rows.first as List).take(8).toList()) !=
          jsonEncode(journalHeaders))
    throw const FormatException('Invalid HR journal header');
  final groups = <String, Record>{};
  for (final dynamic line in rows.skip(1)) {
    final r = line as List;
    if (r.every((v) => v == null || v == '')) continue;
    if (r.length < 8 ||
        r[0] is! String ||
        r[1] is! String ||
        r[0] == '' ||
        r[1] == '' ||
        r[3] is! num ||
        r[4] is! num ||
        r[5] is! String ||
        r[7] != 1)
      throw const FormatException('Invalid HR journal row');
    final id = r[0] as String, app = r[1] as String, parent = s(r[2]);
    final index = (r[3] as num).toInt(), count = (r[4] as num).toInt();
    if (index != r[3] ||
        count != r[4] ||
        count < 1 ||
        count > 300 ||
        index < 0 ||
        index >= count)
      throw const FormatException('Invalid HR journal parts');
    final g = groups.putIfAbsent(
      id,
      () => {
        'app': app,
        'parent': parent,
        'count': count,
        'parts': <int, String>{},
        'recorded': s(r[6]),
      },
    );
    final parts = g['parts'] as Map<int, String>;
    if (g['app'] != app ||
        g['parent'] != parent ||
        g['count'] != count ||
        (parts.containsKey(index) && parts[index] != r[5]))
      throw const FormatException('Inconsistent HR event');
    parts[index] = r[5] as String;
  }
  final l = Ledger();
  for (final e in groups.entries) {
    final g = e.value,
        parts = g['parts'] as Map<int, String>,
        count = g['count'] as int,
        app = g['app'] as String;
    if (parts.length != count)
      throw const FormatException('Incomplete HR event');
    final p = copyRecord(
      jsonDecode(List.generate(count, (i) => parts[i]!).join()) as Map,
    );
    if (p['id'] != app || p['en'] is! String)
      throw const FormatException('Invalid HR record');
    l.seen.add(e.key);
    if ((l.revisions[app] ?? '') != g['parent'] ||
        !validLifecycleTransition(l.records[app], p)) {
      l.rejected.add(e.key);
      continue;
    }
    final a = p['auditV1'];
    if (a is Map && a['eventId'] == e.key) {
      l.audit.add({
        ...copyRecord(a),
        'eventId': e.key,
        'applicantId': app,
        'recorded': g['recorded'],
      });
    }
    l.records[app] = p;
    l.revisions[app] = e.key;
    l.accepted.add(e.key);
  }
  l.departmentCatalog = l.records[departmentCatalogId];
  return l;
}

Map<String, Record> compose(List<Record> source, Ledger ledger) {
  final out = {for (final p in source) s(p['id']): copyRecord(p)};
  final catalog = ledger.departmentCatalog?['departmentCatalog'];
  for (final p in out.values) {
    final sourceName = norm(s(p['sourceDepartment']));
    if (sourceName.isEmpty) continue;
    for (final e in departments.entries) {
      if (e.value.any((n) => norm(n) == sourceName)) {
        p['dep'] = e.key;
        break;
      }
    }
    if (catalog is Map) {
      for (final e in catalog.entries) {
        if (e.value is Map &&
            [
              s((e.value as Map)['en']),
              s((e.value as Map)['ar']),
            ].any((n) => n.isNotEmpty && norm(n) == sourceName)) {
          p['dep'] = s(e.key);
          break;
        }
      }
    }
  }
  for (final e in ledger.records.entries) {
    if (e.key == departmentCatalogId) continue;
    final p = e.value, fresh = out[e.key];
    if (purged(p)) {
      out[e.key] = copyRecord(p);
      continue;
    }
    if (fresh == null || p['source'] != 'form') {
      out[e.key] = copyRecord(p);
      continue;
    }
    for (final k in hrFields) {
      if (p.containsKey(k)) fresh[k] = p[k];
    }
    final overrides = p['profileOverrides'];
    if (overrides is Map) {
      for (final k in personalFields) {
        if (overrides[k] is String) fresh[k] = overrides[k];
      }
    }
  }
  return out;
}

String isoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
String today() => isoDate(tz.TZDateTime.now(tz.getLocation('Asia/Beirut')));
DateTime? parseDay(String v) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v)) return null;
  final d = DateTime.tryParse('${v}T00:00:00Z');
  return d != null && isoDate(d) == v ? d : null;
}

int? daysSince(Record p, String day) {
  final a = parseDay(day), b = parseDay(s(p['trainingStart']));
  return a == null || b == null ? null : a.difference(b).inDays;
}

String trainingStatus(Record p, String day) {
  if (p['trainingStopped'] == true) return 'stopped';
  final n = daysSince(p, day);
  if (n == null) {
    if (['approved', 'hired'].contains(p['state']) &&
        ['training', 'finished', 'month'].contains(p['training']))
      return 'legacy';
    return trainingLabels.containsKey(p['training'])
        ? s(p['training'])
        : 'notStarted';
  }
  return n < 0
      ? 'notStarted'
      : n < 15
      ? 'training'
      : n < 30
      ? 'finished'
      : 'over30';
}

bool archived(Record p) => s(p['archivedAt']).isNotEmpty;
bool trainee(Record p, String day) =>
    !archived(p) &&
    !trashed(p) &&
    !purged(p) &&
    p['trainingStopped'] != true &&
    (parseDay(s(p['trainingStart'])) != null ||
        trainingStatus(p, day) == 'legacy');
void eventHistory(Record p, String kind) {
  p['trainingHistory'] = [
    ...(p['trainingHistory'] is List ? p['trainingHistory'] as List : []),
    {
      'kind': kind,
      'at': DateTime.now().toUtc().toIso8601String(),
      'start': s(p['trainingStart']),
    },
  ];
}

void archive(Record p, {required bool automatic}) {
  p['archivedAt'] = DateTime.now().toUtc().toIso8601String();
  p['archiveReason'] = automatic ? 'automatic' : 'manual';
  p['autoArchivePaused'] = false;
  eventHistory(p, automatic ? 'archivedAuto' : 'archivedManual');
}

bool autoDue(Record p, String day) =>
    !archived(p) &&
    !trashed(p) &&
    !purged(p) &&
    p['trainingStopped'] != true &&
    p['autoArchivePaused'] != true &&
    (daysSince(p, day) ?? -1) >= 30;

// An irreversible application tombstone, not erasure of the source or journal history.
const trashRetention = Duration(days: 30);
bool purged(Record p) => s(p['purgedAt']).isNotEmpty;
bool trashed(Record p) => !purged(p) && s(p['deletedAt']).isNotEmpty;
DateTime? trashDeadline(Record p) =>
    DateTime.tryParse(s(p['deletedAt']))?.toUtc().add(trashRetention);
bool trashDue(Record p, DateTime now) {
  final end = trashDeadline(p);
  return trashed(p) && end != null && !now.toUtc().isBefore(end);
}

int? trashDaysLeft(Record p, DateTime now) {
  final end = trashDeadline(p);
  if (!trashed(p) || end == null) return null;
  final ms = end.difference(now.toUtc()).inMilliseconds;
  return ms <= 0
      ? 0
      : (ms + Duration.millisecondsPerDay - 1) ~/ Duration.millisecondsPerDay;
}

Record trashChange(Record p, String action, DateTime now) {
  final stamp = now.toUtc().toIso8601String();
  if (purged(p))
    throw StateError('This application has been permanently deleted.');
  if (action == 'delete' && archived(p) && !trashed(p))
    return copyRecord(p)
      ..['deletedAt'] = stamp
      ..['trashAction'] = 'delete';
  if (action == 'restore' &&
      trashed(p) &&
      !trashDue(p, now) &&
      trashDeadline(p) != null)
    return copyRecord(p)
      ..['deletedAt'] = ''
      ..['trashAction'] = 'restore';
  if ((action == 'purge' || action == 'expire') &&
      trashed(p) &&
      (action != 'expire' || trashDue(p, now)))
    return {
      'id': p['id'],
      'en': '',
      'source': p['source'],
      'purgedAt': stamp,
      'deletedAt': s(p['deletedAt']),
      'trashAction': action,
    };
  throw StateError(
    'Invalid deletion or restoration action. Refresh the record.',
  );
}

// Older clients or a stale conflict must not bring back a deleted application.
bool validLifecycleTransition(Record? previous, Record next) {
  if (previous != null && purged(previous)) return false;
  if (purged(next))
    return previous != null &&
        trashed(previous) &&
        s(next['deletedAt']) == s(previous['deletedAt']) &&
        ['purge', 'expire'].contains(next['trashAction']);
  if (previous != null && trashed(previous))
    return !trashed(next) && archived(next) && next['trashAction'] == 'restore';
  if (trashed(next))
    return previous != null &&
        archived(previous) &&
        archived(next) &&
        next['trashAction'] == 'delete' &&
        trashDeadline(next) != null;
  return true;
}

// A confirmed journal event carries its own audit metadata. No separate write,
// no duplicate log on retry, no fabricated attribution for older events.
const auditKinds = {
  'create': ['Created', 'إنشاء طلب'],
  'update': ['Updated', 'تعديل'],
  'decision': ['Recruitment decision', 'قرار التوظيف'],
  'archive': ['Archived', 'أرشفة'],
  'autoArchive': ['Automatic archive', 'أرشفة تلقائية'],
  'unarchive': ['Restored from archive', 'استعادة من الأرشيف'],
  'delete': ['Moved to trash', 'نقل إلى المحذوفات'],
  'restore': ['Restored to archive', 'استعادة إلى الأرشيف'],
  'purge': ['Permanently deleted in app', 'حذف نهائي من التطبيق'],
  'expire': ['Automatic deletion in app', 'حذف تلقائي من التطبيق'],
};
const auditFieldNames = {
  'en': ['Full name', 'الاسم الكامل'],
  'ar': ['Arabic name', 'الاسم بالعربية'],
  'dep': ['Department', 'القسم'],
  'phone': ['Phone', 'الهاتف'],
  'email': ['Email', 'البريد'],
  'date': ['Application date', 'تاريخ الطلب'],
  'residence': ['Residence', 'السكن'],
  'experience': ['Experience', 'الخبرة'],
  'employmentStatus': ['Employment status', 'الوضع الوظيفي'],
  'state': ['Status', 'الحالة'],
  'rate': ['Rating', 'التقييم'],
  'expected': ['Expected salary', 'الراتب المتوقع'],
  'notes': ['Notes', 'الملاحظات'],
  'recommendedDepartment': [
    'HR recommended department',
    'القسم الموصى به من HR',
  ],
  'decisionDate': ['Decision date', 'تاريخ القرار'],
  'salary': ['Salary', 'الراتب'],
  'reason': ['Reason', 'السبب'],
  'start': ['Start date', 'تاريخ المباشرة'],
  'meeting': ['Interview', 'المقابلة'],
  'training': ['Training', 'التدريب'],
  'trainingNotes': ['Training notes', 'ملاحظات التدريب'],
  'trainingEnd': ['Training end', 'نهاية التدريب'],
  'trainingReview': ['Training review', 'تقييم التدريب'],
  'trainingStart': ['Training start', 'بداية التدريب'],
  'trainingStopped': ['Training stopped', 'توقف التدريب'],
  'archivedAt': ['Archived at', 'تاريخ الأرشفة'],
  'archiveReason': ['Archive reason', 'سبب الأرشفة'],
  'autoArchivePaused': ['Auto archive paused', 'إيقاف الأرشفة التلقائية'],
  'cvLinks': ['CV links', 'روابط السيرة الذاتية'],
  'cvAttachment': ['CV attachment', 'مرفق السيرة الذاتية'],
  'deletedAt': ['Deleted at', 'تاريخ الحذف'],
  'purgedAt': ['Purged at', 'تاريخ الحذف النهائي'],
};
dynamic auditValue(Record? p, String k) {
  final v = p?[k];
  if (k == 'cvAttachment' && v is Map) {
    return {
      'name': s(v['name']),
      'sha256': sha256.convert(utf8.encode(s(v['data']))).toString(),
    };
  }
  return v;
}

Record withAudit(
  Record next,
  Record? before,
  Record? actor, {
  bool automatic = false,
  DateTime? now,
  required String eventId,
}) {
  final out = copyRecord(next)..remove('auditV1');
  String kind = 'update';
  if (purged(out)) {
    kind = out['trashAction'] == 'expire' ? 'expire' : 'purge';
  } else if (trashed(out) && !trashed(before ?? {})) {
    kind = 'delete';
  } else if (trashed(before ?? {}) && !trashed(out)) {
    kind = 'restore';
  } else if (archived(out) && !archived(before ?? {})) {
    kind = out['archiveReason'] == 'automatic' ? 'autoArchive' : 'archive';
  } else if (archived(before ?? {}) && !archived(out)) {
    kind = 'unarchive';
  } else if (before == null) {
    kind = 'create';
  } else if (s(before['state']) != s(out['state'])) {
    kind = 'decision';
  }
  final changes = <Record>[];
  // A permanent deletion stores lifecycle changes only, never copies CV bytes or
  // all the removed applicant fields into the tombstone.
  final fields = purged(out) ? ['deletedAt', 'purgedAt'] : auditFieldNames.keys;
  for (final k in fields) {
    final a = auditValue(before, k), b = auditValue(out, k);
    if (jsonEncode(a ?? '') != jsonEncode(b ?? '')) {
      changes.add({'field': k, 'before': a, 'after': b});
    }
  }
  out['auditV1'] = {
    'eventId': eventId,
    'kind': kind,
    'at': (now ?? DateTime.now()).toUtc().toIso8601String(),
    'automatic': automatic || kind == 'autoArchive' || kind == 'expire',
    'actorName': s(actor?['displayName']),
    'actorEmail': s(actor?['emailAddress']),
    'actorId': s(actor?['permissionId']),
    'applicantName': s(out['en']).isNotEmpty ? s(out['en']) : s(before?['en']),
    'changes': changes,
  };
  return out;
}
