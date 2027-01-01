import 'package:frontend/screens/practice_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/main.dart';
import 'package:frontend/models/account.dart';
import 'package:frontend/services/account_store.dart';
import 'package:frontend/services/auth_service.dart';
import 'package:frontend/services/speakup_api.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

PracticeRecord record(String id, int score, DateTime date) => PracticeRecord(
  SessionHistoryItem(
    sessionId: id,
    scenario: 'college_viva',
    turnCount: 4,
    averageWpm: 110,
    fluencyScore: score,
    lastActiveAt: date,
  ),
  const Duration(minutes: 2),
  ['Slow down between ideas.'],
);

class _SummaryApi extends SpeakUpApi {
  @override
  Future<SessionSummary> getSessionSummary(
    String sessionId, {
    String? idToken,
  }) async => const SessionSummary(
    fluencyScore: 86,
    averageWpm: 115,
    totalFillerWords: 2,
    totalLongPauses: 1,
    turnCount: 3,
    grammarUpgrades: [],
    coachingTips: ['Pause between sentences.'],
  );
}

void main() {
  setUp(
    () => SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty(),
  );

  test('Progress combines sessions but counts each calendar day once', () {
    final now = DateTime(2026, 1, 1);
    final p = Progress([
      record('a', 70, now),
      record('b', 80, now),
      record('c', 90, DateTime(2025, 12, 31)),
      record('d', 80, DateTime(2025, 12, 1)),
    ], now);
    expect(p.score, 80);
    expect(p.streak, 2);
    expect(p.week.last.inMinutes, 4);
    expect(p.week[5].inMinutes, 2);
    expect(p.total.inMinutes, 8);
    expect(p.tips.length, 1);
  });

  test('Wrong password leaves the device logged out', () async {
    const auth = LocalAuth();
    await auth.register('Asha', 'asha@example.org', 'test-only-secret');
    await auth.logout();
    await expectLater(
      auth.login('asha@example.org', 'wrong-password'),
      throwsA(isA<AuthError>()),
    );
    expect(await auth.restore(), isNull);
  });

  testWidgets('Scorecard saves the API summary to the practice owner', (
    tester,
  ) async {
    const owner = AccountStore('owner');
    await tester.pumpWidget(
      MaterialApp(
        home: PracticeScreen(
          api: _SummaryApi(),
          account: owner,
          initialScenario: 'college_viva',
        ),
      ),
    );
    await tester.tap(find.text('End Session & View Scorecard'));
    await tester.pumpAndSettle();
    expect(find.text('Your session scorecard'), findsOneWidget);
    final saved = (await owner.history()).single;
    expect(saved.item.scenario, 'college_viva');
    expect(saved.item.fluencyScore, 86);
    expect(saved.tips.single, 'Pause between sentences.');
    expect(await const AccountStore('other').history(), isEmpty);
  });

  testWidgets('Local registration, persistence, switching and practice', (
    tester,
  ) async {
    const auth = LocalAuth();
    const password = 'practice-only-123';
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> logout() async {
      await tap(find.byTooltip('Profile'));
      await tap(find.text('Log out'));
      expect(await auth.restore(), isNull);
    }

    Future<void> start() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(const SpeakUpApp());
      await tester.pumpAndSettle();
    }

    Future<Profile> enter(String name, {bool register = false}) async {
      await tap(
        find.text(
          register ? 'Create account' : 'Already have an account? Log in',
        ),
      );
      final fields = find.byType(TextFormField);
      if (register) await tester.enterText(fields.first, name);
      await tester.enterText(fields.at(register ? 1 : 0), '$name@example.org');
      await tester.enterText(fields.last, password);
      await tap(find.byType(FilledButton));
      expect(find.text('Hi, $name!'), findsOneWidget);
      return (await auth.restore())!;
    }

    await tester.binding.setSurfaceSize(const Size(360, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await start();
    final first = await enter('Anu', register: true);
    await logout();
    final second = await enter('Dev', register: true);
    expect(first.id, isNot(second.id));
    await logout();
    await expectLater(
      auth.register('Other', 'ANU@example.org', password),
      throwsA(isA<AuthError>()),
    );
    expect(
      (await SharedPreferencesAsync().getAll()).toString(),
      isNot(contains(password)),
    );
    expect((await enter('Anu')).id, first.id);
    final account = AccountStore(first.id);
    await account.record(record('one', 71, DateTime.now()));
    await account.record(record('one', 83, DateTime.now()));
    expect(await account.history(), hasLength(1));
    await start();
    expect(find.text('83 / 100'), findsOneWidget);
    expect(find.text('Slow down between ideas.'), findsOneWidget);
    await tap(find.byTooltip('Profile'));
    await tester.enterText(find.byType(TextFormField), 'Anusha');
    await tester.drag(
      find.byType(SingleChildScrollView).last,
      const Offset(0, -600),
    );
    await tester.pumpAndSettle();
    await tap(find.text('Save changes'));
    expect(find.text('Hi, Anusha!'), findsOneWidget);
    await logout();
    expect((await enter('Dev')).id, second.id);
    expect(find.text('83 / 100'), findsNothing);
    expect(find.text('Slow down between ideas.'), findsNothing);
    expect(find.text('— / 100'), findsOneWidget);
    await tap(find.text('Mock interview'));
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'HR screening'))
          .selected,
      isTrue,
    );
    expect(find.text('Casual chat'), findsOneWidget);
    expect(find.text('Tap to speak'), findsOneWidget);
    expect(find.text('End Session & View Scorecard'), findsOneWidget);
    await tap(find.byTooltip('View sessions'));
    expect(
      find.text('Your completed sessions will show up here.'),
      findsOneWidget,
    );
    expect((await account.profile()).name, 'Anusha');
  });
}
