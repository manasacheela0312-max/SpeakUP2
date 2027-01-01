import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:frontend/services/speakup_api.dart';

void main() {
  test('extended profile uses PUT with the Firebase identity', () async {
    final client = MockClient((request) async {
      expect(request.method, 'PUT');
      expect(request.url.path, '/api/v1/profile');
      expect(request.headers['authorization'], 'Bearer fixture');
      expect(request.headers.containsKey('x-development-profile'), isFalse);
      return http.Response(request.body, 200);
    });
    final api = SpeakUpApi(
      profileId: 'test',
      baseUrl: 'https://example.org',
      client: client,
    );
    final saved = await api.updateProfile({
      'avatar_color': 'teal',
    }, idToken: 'fixture');
    expect(saved['avatar_color'], 'teal');
    api.close();
  });

  test('profile sync sends the Firebase bearer token to FastAPI', () async {
    late http.Request captured;
    final client = MockClient((request) async {
      captured = request;
      return http.Response(
        jsonEncode({
          'uid': 'firebase-uid-1',
          'name': 'Asha',
          'email': 'asha@example.org',
        }),
        200,
      );
    });
    final api = SpeakUpApi(baseUrl: 'https://api.example.org', client: client);
    await api.syncProfile('firebase-id-token', name: 'Asha');
    api.close();

    expect(captured.url.path, '/api/v1/users/me');
    expect(captured.headers['authorization'], 'Bearer firebase-id-token');
    expect(jsonDecode(captured.body), {'name': 'Asha'});
  });

  test('profile sync exposes HTTP status and backend detail', () async {
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode({'detail': 'Invalid Firebase ID token'}),
        401,
      ),
    );
    final api = SpeakUpApi(baseUrl: 'https://api.example.org', client: client);

    await expectLater(
      api.syncProfile('expired-id-token'),
      throwsA(
        isA<SpeakUpApiException>()
            .having((error) => error.statusCode, 'statusCode', 401)
            .having(
              (error) => error.message,
              'message',
              'Invalid Firebase ID token',
            ),
      ),
    );
    api.close();
  });
}
