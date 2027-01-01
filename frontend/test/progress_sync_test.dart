import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/models/account.dart';
import 'package:frontend/models/learning.dart';
import 'package:frontend/services/account_store.dart';
import 'package:frontend/services/speakup_api.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  setUp(
    () => SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty(),
  );

  test('failed upload retains local records, retry restores coaching and preferences', () async {
    const cached = AccountStore('alice');
    final remote = AccountStore('alice', tokenForOwner: () async => 'fixture');
    final now = DateTime.now();
    await cached.logWord(WordPractice('focus', now, 'Recorded'));
    final item = PracticeRecord(
      SessionHistoryItem(
        sessionId: 's1',
        scenario: 'college_viva',
        turnCount: 1,
        averageWpm: 115,
        fluencyScore: 79,
        lastActiveAt: now,
      ),
      const Duration(seconds: 12),
      ['tip'],
      metrics: {
        'words': 30,
        'rate': 12,
        'fillers': {'um': 4},
      },
      focus: 'structure',
    );
    await cached.record(item);
    int attempts = 0;
    final api = SpeakUpApi(
      client: MockClient((request) async {
        expect(request.headers['authorization'], 'Bearer fixture');
        expect(request.url.path, '/api/v1/users/me/progress');
        final body = jsonDecode(request.body);
        if (++attempts == 1) return http.Response('{}', 503);
        if (attempts == 2) expect(body['legacy'].length, 1);
        if (attempts == 3) expect(body.containsKey('legacy'), false);
        return http.Response(
          jsonEncode({
            'uid': 'alice',
            'generation': 0,
            'preferences': {'scenario': 'college_viva', 'minutes': 15},
            'profile_settings': {
              'avatar_color': 'teal',
              'native_language': 'Telugu',
              'streak_enabled': false,
              'audio_hints': false,
              'reading_speed': 1.25,
            },
            'records': [item.toJson()],
            'words': body['words'],
          }),
          200,
        );
      }),
    );
    await expectLater(
      remote.synchronize(client: api),
      throwsA(isA<SpeakUpApiException>()),
    );
    expect(await cached.history(), hasLength(1));
    await remote.synchronize(
      client: api,
      preferences: const Profile('alice', 'Alice', 'alice@example.com'),
    );
    await remote.synchronize(client: api);
    final rows = await cached.history();
    final restored = await cached.profile();
    expect(restored.dailyMinutes, 15);
    expect(restored.avatarColor, 'teal');
    expect(restored.nativeLanguage, 'Telugu');
    expect(restored.audioHints, isFalse);
    expect(restored.streakEnabled, isFalse);
    expect(restored.readingSpeed, 1.25);
    expect(Progress(rows, now, await cached.words()).xp, 18);
    expect(Learning(rows, now).focus, 'fillers');
    expect(await const AccountStore('bob').history(), isEmpty);
  });

  test(
    'rejects a response for another Firebase owner before replacing the cache',
    () async {
      final store = AccountStore('alice', tokenForOwner: () async => 'fixture');
      final api = SpeakUpApi(
        client: MockClient(
          (_) async => http.Response(
            '{"uid":"bob","records":[],"words":[],"generation":0}',
            200,
          ),
        ),
      );
      await expectLater(store.synchronize(client: api), throwsStateError);
    },
  );
}
