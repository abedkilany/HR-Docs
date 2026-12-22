import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'app_config.dart';
import 'model.dart';

class FormsApi {
  FormsApi({http.Client? client, bool? enabled})
    : _client = client ?? http.Client(),
      _enabled = enabled;
  final http.Client _client;
  final bool? _enabled;
  bool get available =>
      _enabled ??
      (kIsWeb && Uri.base.scheme == 'https' && recruitmentFormsEnabled);
  Uri uri(String path) =>
      Uri.base.replace(path: path, query: null, fragment: null);
  Future<Record> get(String path) async => _request('GET', path);
  Future<Record> post(String path, Record body) async =>
      _request('POST', path, body: body);
  Future<Record> _request(String method, String path, {Record? body}) async {
    if (!available) {
      throw StateError('Forms are available in the deployed Web workspace.');
    }
    final target = uri('/api/forms/$path'),
        headers = {
          'X-HR-Request': '1',
          'Accept': 'application/json',
          if (body != null) 'Content-Type': 'application/json',
        };
    final response = method == 'GET'
        ? await _client
              .get(target, headers: headers)
              .timeout(const Duration(seconds: 30))
        : await _client
              .post(target, headers: headers, body: jsonEncode(body))
              .timeout(const Duration(seconds: 90));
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

  void close() => _client.close();
}
