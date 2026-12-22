import 'dart:convert';
import 'web_guard.dart';

// Browser outbox and conflicts live in memory only, never in localStorage or IndexedDB.
class WorkspaceStorage {
  WorkspaceStorage({Object? directory}) {
    if (directory != null) {
      throw UnsupportedError('Native directories are unavailable on Web.');
    }
  }
  String? _state;
  void initialize() {}
  String? readConfig() => null;
  void writeConfig(String raw) => throw UnsupportedError('Desktop OAuth configuration is not accepted on Web.');
  bool get legacyExists => false;
  String? readLegacy() => null;
  String? readState() => _state;
  void writeState(String raw) {
    final value = jsonDecode(raw) as Map;
    final pending=value['pending'] as List,conflicts=value['conflicts'] as List;
    _state=jsonEncode({'language':value['language'],'pending':pending,'conflicts':conflicts,'legacyExists':false});
    setPendingGuard(pending.isNotEmpty||conflicts.isNotEmpty);
  }
}
