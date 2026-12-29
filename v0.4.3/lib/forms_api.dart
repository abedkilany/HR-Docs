import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'app_config.dart';
import 'model.dart';

class FormsApi {
  FormsApi({
    http.Client? client,
    bool? enabled,
    Uri? origin,
    Future<String?> Function()? authorizationToken,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _enabled = enabled,
       _origin = origin,
       _authorizationToken = authorizationToken;
  http.Client _client;
  final bool _ownsClient;
  final bool? _enabled;
  final Uri? _origin;
  final Future<String?> Function()? _authorizationToken;
  static bool get availableForPlatform => kIsWeb
      ? Uri.base.scheme == 'https' && recruitmentFormsEnabled
      : recruitmentFormsWindowsDebug &&
            recruitmentFormsEnabled &&
            recruitmentFormsApiOrigin.startsWith('https://');
  bool get available => _enabled ?? availableForPlatform;
  Uri uri(String path) =>
      (_origin ??
              (kIsWeb
                  ? Uri.base
                  : Uri.parse(
                      recruitmentFormsApiOrigin.isEmpty
                          ? 'https://forms-test.invalid'
                          : recruitmentFormsApiOrigin,
                    )))
          .replace(path: '/api/forms/$path', query: null, fragment: null);
  Future<Record> get(String path) async => _request('GET', path);
  Future<Record> post(String path, Record body) async =>
      _request('POST', path, body: body);
  Future<Record> delete(String path) async => _request('DELETE', path);
  Future<Record> _request(String method, String path, {Record? body}) async {
    if (!available) {
      throw StateError('Forms are available in the deployed Web workspace.');
    }
    final target = uri(path),
        headers = <String, String>{
          'X-HR-Request': '1',
          'Accept': 'application/json',
          if (body != null) 'Content-Type': 'application/json',
        };
    if (!kIsWeb && path.startsWith('staff/')) {
      final token = await _authorizationToken?.call();
      if (token == null || token.isEmpty) {
        throw StateError('Connect the HR-TEST Google account first.');
      }
      headers['Authorization'] = 'Bearer $token';
    }
    Future<http.Response> send() => method == 'GET'
        ? _client
              .get(target, headers: headers)
              .timeout(const Duration(seconds: 30))
        : method == 'DELETE'
        ? _client
              .delete(target, headers: headers)
              .timeout(const Duration(seconds: 90))
        : _client
              .post(target, headers: headers, body: jsonEncode(body))
              .timeout(const Duration(seconds: 90));
    late final http.Response response;
    try {
      response = await send();
    } on http.ClientException catch (error) {
      if (!_ownsClient ||
          !error.message.toLowerCase().contains('client is already closed')) {
        rethrow;
      }
      _client = http.Client();
      response = await send();
    }
    Record value;
    try {
      value = jsonDecode(utf8.decode(response.bodyBytes)) as Record;
    } catch (_) {
      throw StateError('Forms service returned an invalid response.');
    }
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        value['status'] != 'PASS') {
      throw StateError(
        s(value['error']).isEmpty
            ? 'Forms request failed (${response.statusCode}).'
            : s(value['error']),
      );
    }
    return value;
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}
