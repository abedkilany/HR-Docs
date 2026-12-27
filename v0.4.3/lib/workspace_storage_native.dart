import 'dart:io';
import 'app_config.dart';

class WorkspaceStorage {
  WorkspaceStorage({Object? directory})
    : dir =
          (directory as Directory?) ??
          Directory(
            hrLocalProfile.isNotEmpty
                ? hrLocalProfile
                : '${Platform.environment['LOCALAPPDATA']}\\AliBabaRecruitment',
          );
  final Directory dir;
  File get _state =>
      File('${dir.path}${Platform.pathSeparator}cloud-state.json');
  File get _config =>
      File('${dir.path}${Platform.pathSeparator}oauth-client.json');
  File get _legacy =>
      File('${dir.path}${Platform.pathSeparator}workspace.json');
  void initialize() {
    dir.createSync(recursive: true);
  }

  String? readConfig() =>
      _config.existsSync() ? _config.readAsStringSync() : null;
  void writeConfig(String raw) => _config.writeAsStringSync(raw, flush: true);
  bool get legacyExists => _legacy.existsSync();
  String? readLegacy() => legacyExists ? _legacy.readAsStringSync() : null;
  String? readState() {
    final prev = File('${_state.path}.prev'), tmp = File('${_state.path}.tmp');
    final f = _state.existsSync()
        ? _state
        : prev.existsSync()
        ? prev
        : tmp.existsSync()
        ? tmp
        : null;
    return f?.readAsStringSync();
  }

  void writeState(String raw) {
    final tmp = File('${_state.path}.tmp'), prev = File('${_state.path}.prev');
    tmp.writeAsStringSync(raw, flush: true);
    if (_state.existsSync()) {
      _state.copySync(prev.path);
    }
    tmp.renameSync(_state.path);
  }
}
