import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

// The Worker holds Google OAuth tokens. The browser only uses a same-origin HttpOnly session.
class GoogleSession {
  GoogleSession({
    http.Client? client,
    Uri? origin,
    Future<bool> Function(Uri)? openBrowser,
  }) : _client = client ?? http.Client(),
       _origin = origin ?? Uri.base,
       _openBrowser = openBrowser;
  static const host = String.fromEnvironment(
    'HR_APP_WORKER_HOST',
    defaultValue: 'ali-baba-recruitment.alibabasupermarket13.workers.dev',
  );
  final http.Client _client;
  final Uri _origin;
  final Future<bool> Function(Uri)? _openBrowser;
  bool _connected = false;
  bool signingIn = false;
  bool get connected => _connected;
  bool get hosted =>
      _origin.scheme == 'https' && _origin.host == host && _origin.port == 443;
  String? get clientId => hosted ? 'server-managed' : null;
  String get sessionWarning => '';
  Never _unavailable() => throw UnsupportedError(
    'This operation requires the deployed HTTPS workspace.',
  );
  void configure(Map<String, dynamic> config, {bool restoreExisting = false}) =>
      _unavailable();
  Future<Map<String, dynamic>> _request(
    String path, {
    bool post = false,
    Map? body,
  }) async {
    if (!hosted) _unavailable();
    final uri = Uri.https(host, path);
    final headers = {
      'X-HR-Request': '1',
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json',
    };
    final r =
        await (post
                ? _client.post(
                    uri,
                    headers: headers,
                    body: body == null ? null : jsonEncode(body),
                  )
                : _client.get(uri, headers: headers))
            .timeout(const Duration(seconds: 90));
    if (r.statusCode == 401 ||
        (r.statusCode == 403 &&
            [
              '/auth/session',
              '/api/snapshot',
              '/api/journal',
            ].contains(path))) {
      _connected = false;
      throw StateError(
        'Google session is no longer authorized. Connect again.',
      );
    }
    if (r.statusCode != 200) {
      String code = '';
      try {
        final error = jsonDecode(utf8.decode(r.bodyBytes));
        if (error is Map) code = error['error']?.toString() ?? '';
      } catch (_) {}
      if (code == 'journal_capacity')
        throw StateError(
          'Journal capacity reached. No new event was written. Contact HR support.',
        );
      if (code == 'account_changed')
        throw StateError(
          'Google account identity changed. Keep this page open and review the pending save.',
        );
      if (r.statusCode == 403)
        throw StateError(
          'Google access denied. Check the spreadsheet edit permission or reconnect.',
        );
      throw StateError(
        'Web request failed (${r.statusCode}${code.isEmpty ? '' : ', $code'}). Retry synchronization.',
      );
    }
    final decoded = jsonDecode(utf8.decode(r.bodyBytes));
    if (decoded is! Map<String, dynamic>)
      throw const FormatException('Invalid Web response.');
    return decoded;
  }

  Future<void> restoreSession() async {
    if (!hosted) return;
    final result = await _request('/auth/session');
    _connected = result['connected'] == true;
  }

  Future<String?> authorizationToken() async => null;
  Future<void> disconnectSession() async {
    if (hosted) {
      await _request('/api/logout', post: true);
    }
    _connected = false;
  }

  Future<void> signIn() async {
    if (!hosted) _unavailable();
    signingIn = true;
    try {
      final uri = Uri.https(host, '/auth/check');
      final opened =
          await (_openBrowser?.call(uri) ??
              launchUrl(uri, webOnlyWindowName: '_self'));
      if (!opened) throw StateError('Unable to open Google sign-in.');
    } finally {
      signingIn = false;
    }
  }

  Future<Map<String, dynamic>> readSnapshot() async {
    final result = await _request('/api/snapshot');
    if (result['user'] is! Map ||
        result['applications'] is! Map ||
        result['journal'] is! Map)
      throw const FormatException('Invalid recruitment snapshot.');
    _connected = true;
    return result;
  }

  Future<Map<String, dynamic>> accountIdentity() async {
    final result = await _request('/auth/session');
    if (result['connected'] != true || result['user'] is! Map) {
      _connected = false;
      throw StateError('Connect Google first.');
    }
    return Map<String, dynamic>.from(result['user'] as Map);
  }

  Future<dynamic> applications() async =>
      (await readSnapshot())['applications'];
  Future<dynamic> journal() async => _request('/api/journal');
  Future<Map<String, dynamic>> appendEvent(Map event) async =>
      _request('/api/journal/append', post: true, body: event);
  Future<Map<String, dynamic>> cv(String id) async {
    if (!hosted) _unavailable();
    if (!RegExp(r'^[-\w]{10,200}$').hasMatch(id))
      throw const FormatException('Invalid Drive file ID');
    final r = await _client
        .get(
          Uri.https(host, '/api/cv/$id'),
          headers: {'X-HR-Request': '1', 'Accept': 'application/octet-stream'},
        )
        .timeout(const Duration(seconds: 90));
    if (r.statusCode == 401) {
      _connected = false;
      throw StateError('Connect Google first.');
    }
    if (r.statusCode != 200)
      throw StateError(
        'CV unavailable (${r.statusCode}). Save the Drive link first and check Google file permissions.',
      );
    final name = r.headers['x-hr-filename'];
    if (name == null || r.bodyBytes.length > 30 * 1024 * 1024)
      throw const FormatException('Invalid CV response');
    return {
      'name': Uri.decodeComponent(name),
      'mime': r.headers['x-hr-mime'],
      'data': base64Encode(r.bodyBytes),
    };
  }
}
