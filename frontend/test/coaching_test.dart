import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/models/account.dart';
import 'package:frontend/models/learning.dart';
import 'package:frontend/screens/dashboard_screen.dart';
import 'package:frontend/screens/practice_screen.dart';
import 'package:frontend/services/account_store.dart';
import 'package:frontend/services/auth_service.dart';
import 'package:frontend/services/speakup_api.dart';
import 'package:frontend/services/word_recorder.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

PracticeRecord session(int day, int fillers) => PracticeRecord(
  SessionHistoryItem(
    sessionId: 's$day',
    scenario: 'college_viva',
    turnCount: 2,
    averageWpm: 120,
    fluencyScore: 100 - fillers,
    lastActiveAt: DateTime(2026, 1, day),
  ),
  const Duration(minutes: 2),
  [],
  metrics: {
    'words': 100,
    'rate': fillers,
    'fillers': {'um': fillers},
    'openings': {'i think': 1},
  },
);

void main() {
  setUp(
    () => SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty(),
  );
  test('persistent issues, improvement and spaced return', () {
    final history = [session(2, 10), session(1, 8)];
    final old = Learning(history, DateTime(2026, 1, 3));
    expect(old.focus, 'fillers');
    expect(old.areas['fillers']!.frequency, 2);
    history.insert(0, session(3, 0));
    final next = Learning(history, DateTime(2026, 1, 3));
    expect(next.areas['fillers']!.status, 'Improving');
    expect(next.areas['fillers']!.due, DateTime(2026, 1, 5));
    expect(next.recurringOpenings, ['i think']);
    expect(next.focus, 'repetition');
    expect(Progress(history, DateTime(2026, 1, 3)).xp, 35);
    expect(old.scenario('casual_chat'), 'office_standup');
    final clean = [session(2, 0), session(1, 8)];
    expect(Learning(clean, DateTime(2026, 1, 3)).focus, 'structure');
    expect(Learning(clean, DateTime(2026, 1, 4)).focus, 'fillers');
  });
  test(
    'only recordings earn word XP, once per word per day, scoped by owner',
    () async {
      const owner = AccountStore('owner');
      final now = DateTime(2026, 1, 2);
      await owner.logWord(WordPractice('coach', now, 'Listened'));
      expect(Progress([], now, await owner.words()).xp, 0);
      for (int i = 0; i < 2; i++) {
        await owner.logWord(WordPractice('coach', now, 'Recorded'));
        await owner.record(session(1, 7));
      }
      await owner.logWord(WordPractice('coach', now, 'Review later'));
      final words = await owner.words();
      final p = Progress(await owner.history(), now, words);
      expect(p.streak, 2);
      expect(p.xp, 13);
      expect(p.score, 93);
      expect(reviewWords(words), {'coach'});
      expect(await const AccountStore('other').words(), isEmpty);
      expect(WordRecorder.wave(Uint8List(6400)).length, 6444);
    },
  );
  test('guided start and reference audio use the same profile', () async {
    final api = SpeakUpApi(
      profileId: 'p',
      client: MockClient((r) async {
        expect(r.headers['X-Development-Profile'], 'p');
        final body = jsonDecode(r.body);
        if (r.url.path.endsWith('start')) {
          expect(body['focus'], 'pace');
        } else {
          expect(body['word'], 'coach');
        }
        return http.Response(
          '{"audio_base64":"AQI=","ai_reply_text":"Ready?"}',
          200,
        );
      }),
    );
    expect(
      (await api.start('id', 'college_viva', {'focus': 'pace'}, null)).text,
      'Ready?',
    );
    expect(await api.pronounce('coach'), [1, 2]);
  });
  testWidgets(
    'guided opening retries the same session and displays text during voice outage',
    (tester) async {
      final ids = <String>[];
      final api = SpeakUpApi(
        baseUrl: 'https://example.org/api/v1/',
        client: MockClient((r) async {
          expect(r.method, 'POST');
          expect(
            r.url.toString(),
            'https://example.org/api/v1/conversations/start',
          );
          ids.add(jsonDecode(r.body)['session_id']);
          if (ids.length == 1) {
            return http.Response('{"detail":"Not Found"}', 404);
          }
          return http.Response(
            '{"ai_reply_text":"What did you study?","audio_base64":""}',
            200,
          );
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: PracticeScreen(api: api, plan: const {'focus': 'pace'}),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('returned 404'), findsOneWidget);
      await tester.tap(find.text('Retry opening'));
      await tester.pumpAndSettle();
      expect(ids.length, 2);
      expect(ids.first, ids.last);
      expect(find.text('What did you study?'), findsOneWidget);
      expect(find.text('Tap to speak'), findsOneWidget);
    },
  );
  test('word request uses exact path and rejects missing audio', () async {
    final api = SpeakUpApi(
      baseUrl: 'https://example.org/',
      client: MockClient((r) async {
        expect(r.method, 'POST');
        expect(r.url.toString(), 'https://example.org/api/v1/pronunciation');
        expect(jsonDecode(r.body), {'word': 'hello'});
        return http.Response('{"audio_base64":""}', 200);
      }),
    );
    await expectLater(
      api.pronounce('hello'),
      throwsA(isA<SpeakUpApiException>()),
    );
  });
  for (final width in [360.0, 768.0, 1280.0]) {
    testWidgets('dashboard and practice navigation at $width', (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 740));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const profile = Profile('p', 'Asha', 'asha@example.org');
      const store = AccountStore('p');
      await store.save(profile);
      await store.record(session(1, 6));
      await tester.pumpWidget(
        MaterialApp(
          home: DashboardScreen(
            profile: profile,
            auth: const LocalAuth(),
            onLogout: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('94 / 100'), findsOneWidget);
      for (final icon in [
        Icons.mic_none_rounded,
        Icons.volume_up_outlined,
        Icons.insights_rounded,
      ]) {
        await tester.tap(find.byIcon(icon).first);
        await tester.pumpAndSettle();
        if (icon == Icons.mic_none_rounded) {
          expect(find.text('AI-led conversation'), findsOneWidget);
        }
        if (icon == Icons.volume_up_outlined) {
          await tester.enterText(find.byType(TextField), 'two words');
          await tester.tap(find.text('Listen'));
          await tester.pumpAndSettle();
          expect(find.textContaining('Enter one English word'), findsOneWidget);
        }
        if (icon == Icons.insights_rounded) {
          expect(find.text('Session history'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      }
    });
  }
}
