 /*import 'package:material_ui/material_ui.dart';

import 'screens/practice_screen.dart';

void main() {
  runApp(const SpeakUpApp());
}

class SpeakUpApp extends StatelessWidget {
  const SpeakUpApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SpeakUp',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF5B56D6),
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      home: const PracticeScreen(),
    );
  }
}
*/
import 'package:flutter/material.dart';
import 'screens/home_screen.dart';

void main() {
  runApp(const SpeakUpApp());
}

class SpeakUpApp extends StatelessWidget {
  const SpeakUpApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'SpeakUp',
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFFFAF9FF),
      ),
      home: const HomeScreen(),
    );
  }
}