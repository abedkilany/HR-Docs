import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ali_baba_recruitment/forms_api.dart';

void main() {
  test(
    'Windows staff APIs use the configured HR-TEST Worker and Google token',
    () async {
      final requests = <http.Request>[];
      final api = FormsApi(
        enabled: true,
        origin: Uri.parse('https://hr-test.example.test'),
        authorizationToken: () async => 'synthetic-google-access-token',
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(
            jsonEncode({'status': 'PASS', 'items': <Object>[]}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      await api.get('staff/forms');
      expect(requests.single.url.origin, 'https://hr-test.example.test');
      expect(requests.single.url.path, '/api/forms/staff/forms');
      expect(
        requests.single.headers['Authorization'],
        'Bearer synthetic-google-access-token',
      );
      api.close();
    },
  );

  test('public application requests do not send staff authorization', () async {
    late http.Request received;
    final api = FormsApi(
      enabled: true,
      origin: Uri.parse('https://hr-test.example.test'),
      authorizationToken: () async => 'synthetic-google-access-token',
      client: MockClient((request) async {
        received = request;
        return http.Response(
          jsonEncode({'status': 'PASS', 'reference': 'HR-TEST-001'}),
          201,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    await api.post('public/forms/test/versions/version/submit', {});
    expect(received.headers.containsKey('Authorization'), isFalse);
    api.close();
  });
}
