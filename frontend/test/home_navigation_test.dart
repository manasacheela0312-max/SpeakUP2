import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/main.dart';
import 'package:frontend/models/account.dart';
import 'package:frontend/screens/home_screen.dart';
import 'package:frontend/screens/practice_screen.dart';
import 'package:frontend/services/account_store.dart';
import 'package:frontend/services/auth_service.dart';
import 'package:frontend/services/speakup_api.dart';
import 'package:frontend/widgets/brand.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const profile = Profile('home-test', 'Asha', 'asha@example.org');

class _Auth extends LocalAuth {
  const _Auth(this.signedIn);
  final bool signedIn;
  @override
  Future<Profile?> restore() async => signedIn ? profile : null;
  @override
  Future<Profile> login(String email, String password) async => profile;
}

class _SessionApi extends SpeakUpApi {
  @override
  Future<({String text, String audio})> start(
    String id,
    String scenario,
    Map<String, dynamic> plan,
    String? token,
  ) async => (text: 'What did you study?', audio: '');
  @override
  Future<SessionSummary> getSessionSummary(
    String sessionId, {
    String? idToken,
  }) async => const SessionSummary(
    fluencyScore: 80,
    averageWpm: 115,
    totalFillerWords: 2,
    totalLongPauses: 1,
    turnCount: 1,
    grammarUpgrades: [],
    coachingTips: ['Take a short pause.'],
  );
}

Future<void> launch(
  WidgetTester tester,
  double width, {
  bool signedIn = false,
}) async {
  await tester.binding.setSurfaceSize(Size(width, 760));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await const AccountStore('home-test').save(profile);
  await tester.pumpWidget(SpeakUpApp(auth: _Auth(signedIn)));
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Finder brand({bool icon = false}) => find
    .descendant(
      of: find.byType(SpeakUpBrand),
      matching: icon
          ? find.byIcon(Icons.graphic_eq_rounded)
          : find.text('SpeakUp'),
    )
    .hitTestable()
    .first;

Future<void> link(WidgetTester tester, String label) async {
  final menu = find.byTooltip('Navigation menu');
  if (menu.evaluate().isNotEmpty) {
    await tap(tester, menu);
    await tap(tester, find.widgetWithText(PopupMenuItem<String>, label));
  } else {
    await tap(tester, find.widgetWithText(TextButton, label).first);
  }
}

void main() {
  setUp(
    () => SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty(),
  );
  for (final width in [320.0, 768.0, 1280.0]) {
    testWidgets('sticky navigation, animation and return to top at $width', (
      tester,
    ) async {
      await launch(tester, width);
      final controller = tester
          .widget<HomeScreen>(find.byType(HomeScreen))
          .controller;
      final headerY = tester.getTopLeft(brand()).dy;
      expect(find.text('Start Practicing'), findsOneWidget);
      await tester.ensureVisible(find.text('Explore Features'));
      await tester.pumpAndSettle();
      final before = controller.offset;
      await tester.tap(find.text('Explore Features'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      final moving = controller.offset;
      expect(moving, greaterThan(before));
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(moving));
      expect(tester.getTopLeft(brand()).dy, headerY);
      expect(find.text('AI-Led Conversations').hitTestable(), findsOneWidget);
      expect(find.byType(AnimatedSlide), findsWidgets);
      if (width > 1100) {
        final button = tester.widget<TextButton>(
          find.widgetWithText(TextButton, 'Features').first,
        );
        expect(button.style!.backgroundColor!.resolve({}), isNotNull);
      }
      await link(tester, 'How It Works');
      expect(
        find.text('Choose a speaking scenario.').hitTestable(),
        findsOneWidget,
      );
      await tap(tester, brand(icon: true));
      expect(controller.offset, 0);
      await link(tester, 'Features');
      expect(controller.offset, greaterThan(0));
      await link(tester, 'Home');
      expect(controller.offset, 0);
      await tester.ensureVisible(find.textContaining('©'));
      await tester.pumpAndSettle();
      await tap(tester, find.byType(SpeakUpBrand).last);
      expect(controller.offset, 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'registration and login brand return Home, login preserves intent',
    (tester) async {
      await launch(tester, 390);
      await tap(tester, find.text('Start Practicing'));
      expect(find.byType(TextFormField), findsNWidgets(3));
      await tap(tester, brand());
      await link(tester, 'Practice');
      expect(find.byType(TextFormField), findsNWidgets(2));
      await tap(tester, brand(icon: true));
      await link(tester, 'Pronunciation');
      await tester.enterText(find.byType(TextFormField).first, profile.email);
      await tester.enterText(find.byType(TextFormField).last, 'test-password');
      await tap(tester, find.byType(FilledButton));
      expect(find.text('English word'), findsOneWidget);
      await tap(tester, brand());
      expect(find.text('Create account'), findsNothing);
    },
  );

  testWidgets(
    'signed-in destinations, conversation and history sheet return Home',
    (tester) async {
      await launch(tester, 1280, signedIn: true);
      await tap(tester, brand(icon: true));
      await link(tester, 'Profile');
      expect(find.text('Edit profile'), findsOneWidget);
      await tap(tester, brand());
      await link(tester, 'Dashboard');
      expect(find.text('Hi, Asha!'), findsOneWidget);
      await tap(tester, find.text('Progress'));
      expect(find.text('Session history'), findsOneWidget);
      await tap(tester, brand());
      await link(tester, 'Pronunciation');
      expect(find.text('English word'), findsOneWidget);
      await tap(tester, brand());
      await link(tester, 'Practice');
      expect(find.text('AI-led conversation'), findsOneWidget);
      await tap(tester, find.text('Casual chat').last);
      expect(find.text('Tap to speak'), findsOneWidget);
      await tap(tester, find.byTooltip('View sessions'));
      await tap(tester, find.byType(SpeakUpBrand).last);
      expect(find.byType(HomeScreen), findsOneWidget);
      await tap(tester, find.text('Start Practicing'));
      await tap(tester, find.text('Casual chat').last);
      await tap(tester, brand());
      expect(find.byType(HomeScreen), findsOneWidget);
    },
  );

  testWidgets('scorecard and AI-led conversation brand return to Home', (
    tester,
  ) async {
    await launch(tester, 390, signedIn: true);
    for (final guided in [true, false]) {
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => PracticeScreen(
            api: _SessionApi(),
            plan: guided ? const {} : null,
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (!guided) {
        await tap(tester, find.text('End Session & View Scorecard'));
        expect(find.text('Your session scorecard'), findsOneWidget);
      }
      await tap(tester, find.byType(SpeakUpBrand).last);
      expect(find.byType(HomeScreen), findsOneWidget);
    }
  });
}
