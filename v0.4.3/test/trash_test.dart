import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:ali_baba_recruitment/model.dart';
import 'package:ali_baba_recruitment/google.dart';
import 'package:ali_baba_recruitment/store.dart';

Record sample({String source = 'form'}) => {
  'id': 'G2-example',
  'en': 'Example',
  'source': source,
  'archivedAt': '2026-01-01T00:00:00Z',
  'state': 'approved',
  'notes': 'private',
};
List<dynamic> row(String event, String parent, Record record) => [
  event,
  record['id'],
  parent,
  0,
  1,
  jsonEncode(record),
  '2026-01-01',
  1,
];

class FakeTrashGoogle extends GoogleSession {
  final List<List<dynamic>> rows;
  FakeTrashGoogle(this.rows);
  @override
  bool get connected => true;
  @override
  Future<Map<String, dynamic>> accountIdentity() async => {
    'displayName': 'Test HR',
    'emailAddress': 'hr@example.invalid',
    'permissionId': 'test-account',
    'me': true,
  };
  @override
  Future<dynamic> applications() async => {
    'values': [
      [
        'Timestamp',
        'Which department',
        'Full Name',
        'Phone Number',
        'Email Address',
      ],
    ],
  };
  @override
  Future<dynamic> journal() async => {'values': rows};
  @override
  Future<Map<String, dynamic>> appendEvent(Map event) async {
    rows.add(
      row(
        s(event['id']),
        s(event['parent']),
        copyRecord(event['record'] as Map),
      ),
    );
    return {'appended': true};
  }
}

void main() {
  final start = DateTime.utc(2026, 1, 1, 12);
  test('Trash starts only from archive and restores original archive', () {
    final p = sample();
    expect(
      () => trashChange({...p, 'archivedAt': ''}, 'delete', start),
      throwsStateError,
    );
    final d = trashChange(p, 'delete', start);
    expect(trashed(d), true);
    expect(archived(d), true);
    expect(trashDaysLeft(d, start), 30);
    expect(trashDaysLeft(d, start.add(const Duration(hours: 23))), 30);
    expect(trashDaysLeft(d, start.add(const Duration(days: 1))), 29);
    final r = trashChange(d, 'restore', start.add(const Duration(days: 29)));
    expect(trashed(r), false);
    expect(r['archivedAt'], p['archivedAt']);
    expect(r['notes'], p['notes']);
    expect(p.containsKey('deletedAt'), false);
  });
  test('30-day cutoff is exact and expiry cannot be restored', () {
    final d = trashChange(sample(), 'delete', start),
        end = start.add(trashRetention);
    expect(trashDue(d, end.subtract(const Duration(seconds: 1))), false);
    expect(trashDue(d, end), true);
    expect(trashDaysLeft(d, end), 0);
    expect(() => trashChange(d, 'restore', end), throwsStateError);
    expect(() => trashChange(d, 'expire', start), throwsStateError);
    expect(purged(trashChange(d, 'expire', end)), true);
  });
  test(
    'Permanent app deletion keeps minimal tombstone and rejects restoration',
    () {
      final d = trashChange(sample(), 'delete', start),
          p = trashChange(d, 'purge', start);
      expect(purged(p), true);
      expect(p.containsKey('notes'), false);
      expect(p['en'], '');
      expect(() => trashChange(p, 'restore', start), throwsStateError);
    },
  );
  test(
    'Journal overlay preserves trash and suppresses purged form despite original response',
    () {
      final p = sample(),
          d = trashChange(p, 'delete', start),
          x = trashChange(d, 'purge', start);
      final source = [
        {
          'id': p['id'],
          'en': 'Original',
          'source': 'form',
          'answers': [
            ['Question', 'Private'],
          ],
        },
      ];
      final trashedLedger = replay([
        journalHeaders,
        row('a', '', p),
        row('b', 'a', d),
      ]);
      expect(trashed(compose(source, trashedLedger).values.single), true);
      final l = replay([
        journalHeaders,
        row('a', '', p),
        row('b', 'a', d),
        row('c', 'b', x),
        row('c', 'b', x),
        row('d', 'c', p),
      ]);
      expect(l.revisions[p['id']], 'c');
      expect(l.rejected, {'d'});
      final result = compose(source, l).values.single;
      expect(purged(result), true);
      expect(result.containsKey('answers'), false);
    },
  );
  test(
    'Journal rejects an older client editing a trashed record; explicit restore works',
    () {
      final p = sample(),
          d = trashChange(p, 'delete', start),
          r = trashChange(d, 'restore', start);
      final l = replay([
        journalHeaders,
        row('a', '', p),
        row('b', 'a', d),
        row('c', 'b', p),
        row('d', 'b', r),
      ]);
      expect(l.rejected, {'c'});
      expect(l.revisions[p['id']], 'd');
      expect(trashed(l.records[p['id']]!), false);
      expect(archived(l.records[p['id']]!), true);
    },
  );
  test(
    'Store hides purge and rejects stale saves and conflict reapplication',
    () {
      final dir = Directory.systemTemp.createTempSync('hr-trash-test');
      final store = WorkspaceStore(directory: dir)
        ..ready = true
        ..loaded = true;
      addTearDown(() {
        store.dispose();
        dir.deleteSync(recursive: true);
      });
      final p = sample(),
          d = trashChange(p, 'delete', start),
          x = trashChange(d, 'purge', start);
      final id = s(p['id']);
      store.records[id] = x;
      store.revisions[id] = 'latest';
      final conflict = {
        'id': 'old',
        'applicant': id,
        'parent': 'before',
        'record': p,
      };
      store.conflicts.add(conflict);
      expect(store.visible.containsKey(id), false);
      expect(() => store.enqueue(p, 'before'), throwsStateError);
      expect(() => store.resolve(conflict, true), throwsStateError);
      expect(
        () => store.changeTrash(id, 'before', 'restore'),
        throwsStateError,
      );
    },
  );
  test(
    'Successful sync processes expired trash and does not expose it again',
    () async {
      tz.initializeTimeZones();
      final p = sample(),
          d = trashChange(
            p,
            'delete',
            DateTime.now().toUtc().subtract(const Duration(days: 31)),
          );
      final fake = FakeTrashGoogle([
        journalHeaders,
        row('a', '', p),
        row('b', 'a', d),
      ]);
      final dir = Directory.systemTemp.createTempSync('hr-trash-sync');
      final store = WorkspaceStore(directory: dir, session: fake)..ready = true;
      addTearDown(() {
        store.dispose();
        dir.deleteSync(recursive: true);
      });
      await store.sync();
      for (
        var i = 0;
        i < 200 && (store.busy || store.pending.isNotEmpty);
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(store.pending, isEmpty);
      expect(store.conflicts, isEmpty);
      expect(fake.rows.length, 4);
      expect(store.audit.single['kind'], 'expire');
      expect(store.audit.single['automatic'], true);
      expect(purged(replay(fake.rows).records[s(p['id'])]!), true);
      expect(store.visible.containsKey(p['id']), false);
      await store.sync();
      expect(fake.rows.length, 4);
    },
  );
}
