import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/models/account.dart';
import 'package:frontend/models/practice_modes.dart';
import 'package:frontend/screens/reading_practice_screen.dart';
import 'package:frontend/screens/scenario_practice_screen.dart';
import 'package:frontend/services/account_store.dart';
import 'package:frontend/widgets/brand.dart';
import 'package:material_ui/material_ui.dart';

const passage = ReadingPassage(
  id: 'easy-garden',
  title: 'A small garden',
  difficulty: 'Easy',
  text: 'Maya waters the garden. New leaves grow.',
);

void main() {
  testWidgets('reading display mode and pace controls update', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ReadingPracticeScreen(
            account: AccountStore('reader'),
            passages: [passage],
            initialSpeed: 1,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester
          .widgetList<RichText>(find.byType(RichText))
          .any(
            (richText) =>
                richText.text.toPlainText() ==
                'Maya waters the garden. New leaves grow.',
          ),
      isTrue,
    );
    final mode = find.byType(SegmentedButton<ReadingDisplayMode>);
    await tester.tap(find.text('Line by Line'));
    await tester.pumpAndSettle();
    expect(tester.widget<SegmentedButton<ReadingDisplayMode>>(mode).selected, {
      ReadingDisplayMode.lineByLine,
    });
    expect(
      tester
          .widgetList<RichText>(find.byType(RichText))
          .any(
            (richText) =>
                richText.text.toPlainText() == 'Maya waters the garden.',
          ),
      isTrue,
    );

    await tester.tap(find.byType(DropdownButton<double>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1.5x').last);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DropdownButton<double>>(find.byType(DropdownButton<double>))
          .value,
      1.5,
    );
  });

  testWidgets('word diff displays matched, misheard, and missed words', (
    tester,
  ) async {
    const evaluation = ReadingEvaluation(
      passageId: 'passage',
      transcript: 'Maya sees birds.',
      words: [
        ComparedWord(targetWord: 'Maya', status: 'correct', heardWord: 'Maya'),
        ComparedWord(
          targetWord: 'sees',
          status: 'incorrect',
          heardWord: 'says',
        ),
        ComparedWord(targetWord: 'birds', status: 'missed'),
      ],
      extraWords: [],
      accuracyPercent: 33.3,
      wpm: 120,
      mispronouncedCount: 1,
      missedWordCount: 1,
      totalIssueCount: 2,
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ReadingWordDiffText(
            text: 'Maya sees birds.',
            startWord: 0,
            activeWord: -1,
            evaluation: evaluation,
            style: TextStyle(fontSize: 20),
          ),
        ),
      ),
    );

    expect(find.byTooltip('Heard: says'), findsOneWidget);
    expect(find.byTooltip('Missed word'), findsOneWidget);
    final richText = tester
        .widgetList<RichText>(find.byType(RichText))
        .firstWhere(
          (richText) => (richText.text as TextSpan).children!
              .whereType<TextSpan>()
              .any((span) => span.text == 'Maya'),
        );
    final maya = (richText.text as TextSpan).children!
        .whereType<TextSpan>()
        .firstWhere((span) => span.text == 'Maya');
    expect(maya.style?.color, const Color(0xFF26714E));
  });

  testWidgets('scenario screen shows selected speaking prompt', (tester) async {
    const prompt = ScenarioPrompt(
      id: 'weekend_trip',
      title: 'A weekend trip',
      kind: 'text',
      prompt: 'Describe a weekend trip you took.',
      guidingQuestion: 'Where did you go?',
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ScenarioPracticeScreen(
            account: AccountStore('speaker'),
            prompts: [prompt],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Describe a weekend trip you took.'), findsOneWidget);
    expect(find.text('Where did you go?'), findsOneWidget);
    expect(find.text('Record your response'), findsOneWidget);
    expect(AppDestination.scenarios.label, 'Scenarios');
  });

  test(
    'profile serialization preserves new preferences and legacy defaults',
    () {
      const profile = Profile(
        'user',
        'Asha',
        'asha@example.org',
        avatarColor: 'teal',
        nativeLanguage: 'Hindi',
        readingSpeed: 1.25,
        audioHints: false,
        streakEnabled: false,
      );
      final restored = Profile.fromJson(profile.id, profile.toJson());
      expect(restored.avatarColor, 'teal');
      expect(restored.nativeLanguage, 'Hindi');
      expect(restored.readingSpeed, 1.25);
      expect(restored.audioHints, isFalse);
      expect(restored.streakEnabled, isFalse);

      final legacy = Profile.fromJson('legacy', {
        'name': 'Maya',
        'email': 'maya@example.org',
      });
      expect(legacy.dailyMinutes, 5);
      expect(legacy.readingSpeed, 1);
    },
  );
}
