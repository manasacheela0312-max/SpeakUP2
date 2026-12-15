// Opt-in test. Requires a running development backend and a browser with audio.
// The browser test runner does not generate a web plugin registrant.
// ignore_for_file: depend_on_referenced_packages

import 'package:audioplayers/audioplayers.dart';
import 'package:audioplayers_web/audioplayers_web.dart';
import 'package:flutter_web_plugins/flutter_web_plugins.dart';
import 'package:shared_preferences_web/shared_preferences_web.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/screens/pronunciation_screen.dart';
import 'package:frontend/services/account_store.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Listen, save, change word and replay history in Chrome', (
    tester,
  ) async {
    AudioplayersPlugin.registerWith(webPluginRegistrar);
    SharedPreferencesPlugin.registerWith(webPluginRegistrar);
    const account = AccountStore('YWJjZGVmZ2hpamtsbW5vcA==');
    final player = AudioPlayer();

    await account.clearPractice();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PronunciationScreen(
              account: account,
              history: const [],
              player: player,
            ),
          ),
        ),
      ),
    );
    Future<void> play(Finder button) async {
      await tester.ensureVisible(button);
      await tester.pump();
      final complete = player.onPlayerComplete.first;
      await tester.tap(button);
      await tester.pump();
      await complete.timeout(const Duration(seconds: 30));
      await tester.pump();
    }

    for (final word in ['hello', 'opportunity']) {
      await tester.enterText(find.byType(TextField), word);
      await tester.pump();
      await play(find.text('Listen'));
      expect((await account.words()).first.word, word);
    }
    await play(find.widgetWithText(ListTile, 'hello'));
    expect((await account.words()).map((e) => e.word), [
      'hello',
      'opportunity',
      'hello',
    ]);
    await account.clearPractice();
    await player.dispose();
  }, timeout: const Timeout(Duration(minutes: 2)));
}
