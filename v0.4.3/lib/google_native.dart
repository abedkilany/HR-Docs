import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:url_launcher/url_launcher.dart';
import 'session_vault.dart';
import 'app_config.dart';

String randomToken([int count = 32]) => base64UrlEncode(
  List<int>.generate(count, (_) => Random.secure().nextInt(256)),
).replaceAll('=', '');
typedef TokenExchange =
    Future<Map<String, dynamic>> Function(Map<String, String> fields);

class GoogleRateLimitException implements Exception {
  const GoogleRateLimitException();

  @override
  String toString() =>
      'Google Sheets is temporarily rate-limiting requests (429). The app will retry automatically.';
}

class GoogleAuthorizationError implements Exception {
  const GoogleAuthorizationError(this.status, this.code);
  final int status;
  final String code;
  @override
  String toString() =>
      'Google authorization failed ($status). ${code == 'invalid_grant' ? 'Sign in again.' : 'Check connection or configuration and retry.'}';
}

class GoogleSession {
  GoogleSession({
    SessionVault? vault,
    TokenExchange? exchange,
    Future<bool> Function(Uri)? openBrowser,
  }) : _vault = vault ?? WindowsSessionVault(target: hrWindowsCredentialTarget),
       _exchangeOverride = exchange,
       _openBrowser = openBrowser;
  final SessionVault _vault;
  final TokenExchange? _exchangeOverride;
  final Future<bool> Function(Uri)? _openBrowser;
  Future<String>? _refreshing;
  String sessionWarning = '';

  static const sourceId = recruitmentFormsWindowsDebug
      ? hrSourceSpreadsheetId
      : '1A6BOYXn75BYGVX6fLiTKoAWfh5uqYSxINWee0YwhD3o';
  static const scope = recruitmentFormsWindowsDebug
      ? 'https://www.googleapis.com/auth/drive.file https://www.googleapis.com/auth/spreadsheets'
      : 'https://www.googleapis.com/auth/drive.readonly https://www.googleapis.com/auth/spreadsheets';
  static const hrId = recruitmentFormsWindowsDebug
      ? hrRecordsSpreadsheetId
      : '1gHAXQEa41iywlAP8K-qel2u5LVY01XWUYIe68r1w2lg';
  String? clientId, clientSecret, _access, _refresh;
  DateTime _expiry = DateTime.fromMillisecondsSinceEpoch(0);
  // A stored refresh token permits retries even when the network is offline.
  bool get connected => _access != null || _refresh != null;
  bool signingIn = false;
  void _clearMemory() {
    _access = null;
    _refresh = null;
    _expiry = DateTime.fromMillisecondsSinceEpoch(0);
  }

  void disconnect() {
    if (signingIn || _refreshing != null)
      throw StateError('Wait for the current Google authorization operation.');
    // Do not claim sign-out if Windows did not delete the saved token.
    _vault.clear();
    _clearMemory();
    sessionWarning = '';
  }

  void configure(Map<String, dynamic> config, {bool restoreExisting = false}) {
    final installed = config['installed'];
    if (installed is! Map ||
        installed['client_id'] is! String ||
        !(installed['client_id'] as String).endsWith(
          '.apps.googleusercontent.com',
        ) ||
        installed['client_secret'] is! String) {
      throw const FormatException(
        'Choose the OAuth client JSON for a Desktop app.',
      );
    }
    if (restoreExisting) {
      _clearMemory();
      sessionWarning = '';
    } else {
      disconnect();
    }
    clientId = installed['client_id'] as String;
    clientSecret = installed['client_secret'] as String;
  }

  Future<void> restoreSession() async => restore();
  Future<void> disconnectSession() async => disconnect();
  Future<Map<String, dynamic>> readSnapshot() async => {
    'user': await accountIdentity(),
    'applications': await applications(),
    'journal': await journal(),
  };
  void restore() {
    if (clientId == null) return;
    try {
      final raw = _vault.read();
      if (raw == null) return;
      final m = jsonDecode(raw);
      if (m is! Map ||
          m['client'] != clientId ||
          m['refresh'] is! String ||
          (m['refresh'] as String).isEmpty)
        throw const FormatException(
          'Saved Google session does not match the configured client.',
        );
      _refresh = m['refresh'] as String;
    } on FormatException {
      _vault.clear();
      _clearMemory();
      throw StateError('Saved Google session is invalid. Sign in again.');
    }
  }

  void _saveRefresh() {
    if (_refresh == null) {
      sessionWarning =
          'Google did not issue an offline session. Sign in again to remember this account.';
      return;
    }
    try {
      _vault.write(jsonEncode({'client': clientId, 'refresh': _refresh}));
      sessionWarning = '';
    } catch (_) {
      sessionWarning =
          'Windows could not save the Google session securely. This login may not survive restart.';
    }
  }

  void _invalidate() {
    _clearMemory();
    try {
      _vault.clear();
      sessionWarning = '';
    } catch (_) {
      sessionWarning =
          'Windows could not remove the expired Google session. Disconnect before closing the app.';
    }
  }

  Future<void> signIn() async {
    if (clientId == null || signingIn || _refreshing != null || connected)
      throw StateError(
        'Configure Desktop OAuth first, or wait for the existing sign-in.',
      );
    // Clear any obsolete credential before starting a new account authorization.
    _vault.clear();
    signingIn = true;
    HttpServer? server;
    StreamSubscription<HttpRequest>? sub;
    try {
      final listener = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server = listener;
      final redirect = 'http://127.0.0.1:${listener.port}/oauth2callback';
      final state = randomToken(), verifier = randomToken(48);
      final challenge = base64UrlEncode(
        sha256.convert(utf8.encode(verifier)).bytes,
      ).replaceAll('=', '');
      final result = Completer<String>();
      bool callbackReceived = false;
      sub = listener.listen((r) async {
        if (r.uri.path != '/oauth2callback' ||
            r.uri.queryParameters['state'] != state ||
            callbackReceived ||
            result.isCompleted) {
          r.response.statusCode = 400;
          await r.response.close();
          return;
        }
        callbackReceived = true;
        final code = r.uri.queryParameters['code'];
        r.response.headers.contentType = ContentType.html;
        r.response.write(
          '<!doctype html><meta charset="utf-8"><h2>${code == null ? 'Sign-in cancelled.' : 'Return to Ali Baba Recruitment.'}</h2>',
        );
        await r.response.close();
        if (code == null) {
          result.completeError(StateError('Google sign-in cancelled.'));
        } else {
          result.complete(code);
        }
      });
      final uri = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
        'client_id': clientId!,
        'redirect_uri': redirect,
        'response_type': 'code',
        'scope': scope,
        'state': state,
        'code_challenge': challenge,
        'code_challenge_method': 'S256',
        'access_type': 'offline',
        'prompt': 'consent select_account',
      });
      if (!await (_openBrowser?.call(uri) ??
          launchUrl(uri, mode: LaunchMode.externalApplication)))
        throw StateError('Could not open the system browser.');
      final code = await result.future.timeout(const Duration(minutes: 3));
      await _token({
        'code': code,
        'code_verifier': verifier,
        'redirect_uri': redirect,
        'grant_type': 'authorization_code',
      });
    } finally {
      await sub?.cancel();
      await server?.close(force: true);
      signingIn = false;
    }
  }

  Future<Map<String, dynamic>> _exchange(Map<String, String> fields) async {
    final args = {
      ...fields,
      'client_id': clientId!,
      'client_secret': clientSecret!,
    };
    if (_exchangeOverride != null) return _exchangeOverride(args);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await client.postUrl(
        Uri.https('oauth2.googleapis.com', '/token'),
      );
      req.followRedirects = false;
      req.headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
      );
      req.write(Uri(queryParameters: args).query);
      final res = await req.close().timeout(const Duration(seconds: 30));
      final bytes = await readBounded(res, 1024 * 1024);
      if (res.statusCode != 200) {
        String code = 'unknown';
        try {
          final m = jsonDecode(utf8.decode(bytes));
          if (m is Map && m['error'] is String) code = m['error'] as String;
        } catch (_) {}
        throw GoogleAuthorizationError(res.statusCode, code);
      }
      return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _token(Map<String, String> fields) async {
    final Map<String, dynamic> m;
    try {
      m = await _exchange(fields);
    } on GoogleAuthorizationError catch (e) {
      // Only an explicit invalid_grant invalidates a saved refresh token.
      // Network errors, rate limits and configuration errors do not delete it.
      if (fields['grant_type'] == 'refresh_token' && e.code == 'invalid_grant')
        _invalidate();
      rethrow;
    }
    final access = m['access_token'];
    if (access is! String || access.isEmpty)
      throw StateError('Google returned an invalid token response.');
    final issued = m['refresh_token'];
    if (issued is String && issued.isNotEmpty) _refresh = issued;
    _access = access;
    _expiry = DateTime.now().add(
      Duration(seconds: ((m['expires_in'] as num?)?.toInt() ?? 3600) - 60),
    );
    if (fields['grant_type'] == 'authorization_code' ||
        (issued is String && issued.isNotEmpty) ||
        sessionWarning.isNotEmpty)
      _saveRefresh();
  }

  Future<String> token() async {
    if (_access != null && DateTime.now().isBefore(_expiry)) return _access!;
    if (_refresh == null) {
      _clearMemory();
      throw StateError('Google session expired. Sign in again.');
    }
    final running = _refreshing;
    if (running != null) return running;
    final next = _refreshAccess();
    _refreshing = next;
    try {
      return await next;
    } finally {
      _refreshing = null;
    }
  }

  Future<String?> authorizationToken() async => connected ? token() : null;
  Future<String> _refreshAccess() async {
    await _token({'refresh_token': _refresh!, 'grant_type': 'refresh_token'});
    return _access!;
  }

  // A resource 401 invalidates only the access token; the next sync refreshes.
  void _rejectAccess(String used) {
    if (_access == used) {
      _access = null;
      _expiry = DateTime.fromMillisecondsSinceEpoch(0);
    }
  }

  Duration _retryDelay(String? retryAfter, int attempt) {
    final seconds = int.tryParse(retryAfter ?? '');
    if (seconds != null) return Duration(seconds: seconds.clamp(1, 30).toInt());
    final date = DateTime.tryParse(retryAfter ?? '')?.toUtc();
    if (date != null) {
      final remaining = date.difference(DateTime.now().toUtc()).inSeconds;
      return Duration(seconds: remaining.clamp(1, 30).toInt());
    }
    return Duration(seconds: 1 << attempt);
  }

  GoogleRateLimitException _rateLimited() => const GoogleRateLimitException();

  Future<List<int>> get(Uri uri, {int limit = 32 * 1024 * 1024}) async {
    if (uri.scheme != 'https' ||
        !['sheets.googleapis.com', 'www.googleapis.com'].contains(uri.host))
      throw StateError('Invalid Google endpoint.');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      for (var attempt = 0; attempt < 4; attempt++) {
        final req = await client.getUrl(uri);
        req.followRedirects = false;
        final used = await token();
        req.headers.set('Authorization', 'Bearer $used');
        final res = await req.close().timeout(const Duration(seconds: 45));
        if (res.statusCode == 200) return await readBounded(res, limit);
        if (res.statusCode == 401) _rejectAccess(used);
        if (res.statusCode == 429 && attempt < 3) {
          final delay = _retryDelay(res.headers.value('retry-after'), attempt);
          await res.drain<void>();
          await Future<void>.delayed(delay);
          continue;
        }
        await res.drain<void>();
        if (res.statusCode == 429) throw _rateLimited();
        throw StateError(
          'Google request failed (${res.statusCode}). Check account permissions.',
        );
      }
      throw _rateLimited();
    } finally {
      client.close(force: true);
    }
  }

  Future<dynamic> jsonGet(Uri uri) =>
      get(uri).then((b) => jsonDecode(utf8.decode(b)));
  Future<Map<String, dynamic>> accountIdentity() async {
    final response = await jsonGet(
      Uri.https('www.googleapis.com', '/drive/v3/about', {
        'fields': 'user(displayName,emailAddress,permissionId,me)',
      }),
    );
    final user = response is Map ? response['user'] : null;
    if (user is! Map ||
        user['me'] != true ||
        ((user['emailAddress'] ?? '').toString().isEmpty &&
            (user['permissionId'] ?? '').toString().isEmpty))
      throw StateError(
        'Unable to identify the Google account. Retry synchronization.',
      );
    return Map<String, dynamic>.from(user);
  }

  Future<dynamic> applications() async => jsonGet(
    Uri.https(
      'sheets.googleapis.com',
      '/v4/spreadsheets/$sourceId/values/\'Form Responses 1\'!A:EB',
      {'valueRenderOption': 'FORMATTED_VALUE', 'majorDimension': 'ROWS'},
    ),
  );
  Future<dynamic> journal() => jsonGet(
    Uri.https(
      'sheets.googleapis.com',
      "/v4/spreadsheets/$hrId/values/'App Journal'!A:H",
      {'valueRenderOption': 'UNFORMATTED_VALUE', 'majorDimension': 'ROWS'},
    ),
  );
  Future<Map<String, dynamic>> appendEvent(Map event) async {
    final id = event['id'],
        applicant = event['applicant'],
        parent = event['parent'],
        record = event['record'];
    if (id is! String ||
        !RegExp(r'^[a-f0-9-]{36}$').hasMatch(id) ||
        applicant is! String ||
        applicant.isEmpty ||
        applicant.length > 200 ||
        parent is! String ||
        (parent.isNotEmpty && !RegExp(r'^[a-f0-9-]{36}$').hasMatch(parent)) ||
        record is! Map ||
        record['id'] != applicant) {
      throw const FormatException('Invalid HR change');
    }
    final raw = jsonEncode(record);
    if (raw.length > 7500000)
      throw StateError('Record too large. Use a private Google Drive CV link.');
    // Split only on Unicode scalar boundaries, keeping each cell below Sheets' limit.
    final parts = <String>[];
    var buf = StringBuffer();
    for (final rune in raw.runes) {
      buf.writeCharCode(rune);
      if (buf.length >= 30000) {
        parts.add(buf.toString());
        buf = StringBuffer();
      }
    }
    if (buf.isNotEmpty) parts.add(buf.toString());
    final at = DateTime.now().toUtc().toIso8601String();
    final rows = List.generate(
      parts.length,
      (i) => [id, applicant, parent, i, parts.length, parts[i], at, 1],
    );
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final uri = Uri.https(
        'sheets.googleapis.com',
        "/v4/spreadsheets/$hrId/values/'App Journal'!A:H:append",
        {'valueInputOption': 'RAW', 'insertDataOption': 'INSERT_ROWS'},
      );
      for (var attempt = 0; attempt < 4; attempt++) {
        final req = await client.postUrl(uri);
        req.followRedirects = false;
        final used = await token();
        req.headers.set('Authorization', 'Bearer $used');
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode({'majorDimension': 'ROWS', 'values': rows}));
        final res = await req.close().timeout(const Duration(seconds: 90));
        if (res.statusCode == 200) {
          await readBounded(res, 1024 * 1024);
          return {'appended': true};
        }
        if (res.statusCode == 401) _rejectAccess(used);
        if (res.statusCode == 429 && attempt < 3) {
          final delay = _retryDelay(res.headers.value('retry-after'), attempt);
          await res.drain<void>();
          await Future<void>.delayed(delay);
          continue;
        }
        await res.drain<void>();
        if (res.statusCode == 429) throw _rateLimited();
        throw StateError(
          'Google HR save failed (${res.statusCode}). Check edit permission and reconnect.',
        );
      }
      throw _rateLimited();
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> cv(String id) async {
    if (!RegExp(r'^[-\w]{10,200}$').hasMatch(id))
      throw const FormatException('Invalid Drive file ID');
    final meta =
        await jsonGet(
              Uri.https('www.googleapis.com', '/drive/v3/files/$id', {
                'fields': 'name,mimeType,size,capabilities(canDownload)',
                'supportsAllDrives': 'true',
              }),
            )
            as Map<String, dynamic>;
    if (meta['capabilities'] is Map &&
        meta['capabilities']['canDownload'] == false)
      throw StateError('Download is disabled by the owner.');
    final native = (meta['mimeType'] as String? ?? '').startsWith(
      'application/vnd.google-apps.',
    );
    final bytes = await get(
      native
          ? Uri.https('www.googleapis.com', '/drive/v3/files/$id/export', {
              'mimeType': 'application/pdf',
            })
          : Uri.https('www.googleapis.com', '/drive/v3/files/$id', {
              'alt': 'media',
              'supportsAllDrives': 'true',
            }),
      limit: 30 * 1024 * 1024,
    );
    return {
      'name': native ? 'CV.pdf' : meta['name'],
      'mime': native ? 'application/pdf' : meta['mimeType'],
      'data': base64Encode(bytes),
    };
  }
}

Future<List<int>> readBounded(Stream<List<int>> stream, int limit) async {
  final result = <int>[];
  await for (final bytes in stream.timeout(const Duration(seconds: 45))) {
    if (result.length + bytes.length > limit)
      throw StateError('File exceeds the supported size.');
    result.addAll(bytes);
  }
  return result;
}
