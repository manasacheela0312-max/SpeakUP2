import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/account.dart';
import '../models/learning.dart';

class AccountStore {
  const AccountStore(this.uid);
  final String uid;
  String get _prefix => 'speakup.v1.user.$uid';

  Future<Profile> profile() async {
    final raw = await SharedPreferencesAsync().getString('$_prefix.profile');
    if (raw == null) throw StateError('Missing profile');
    return Profile.fromJson(uid, jsonDecode(raw));
  }

  Future<void> save(Profile value) {
    if (value.id != uid) throw ArgumentError('Profile belongs to another user');
    return SharedPreferencesAsync().setString(
      '$_prefix.profile',
      jsonEncode(value),
    );
  }

  Future<List<WordPractice>> words() async {
    final raw = await SharedPreferencesAsync().getString('$_prefix.words');
    return [for (final j in jsonDecode(raw ?? '[]')) WordPractice.fromJson(j)];
  }

  Future<void> _snapshot(
    List<PracticeRecord> records,
    List<WordPractice> words,
  ) async {
    final now = DateTime.now();
    final p = Progress(records, now, words);
    await SharedPreferencesAsync().setString(
      '$_prefix.progress',
      jsonEncode({
        'xp': p.xp,
        'badges': p.badges,
        'streak': p.streak,
        'asOf': now.toIso8601String(),
        ...Learning(records, now).toJson(),
        'review': reviewWords(words).toList(),
      }),
    );
  }

  Future<void> logWord(WordPractice entry) async {
    final rows = [entry, ...await words()];
    await SharedPreferencesAsync().setString(
      '$_prefix.words',
      jsonEncode(rows),
    );
    await _snapshot(await history(), rows);
  }

  Future<List<PracticeRecord>> history() async {
    final raw = await SharedPreferencesAsync().getString('$_prefix.history');
    if (raw == null) return [];
    return (jsonDecode(raw) as List)
        .map((row) => PracticeRecord.fromJson(row))
        .toList();
  }

  Future<void> clearPractice() async {
    final prefs = SharedPreferencesAsync();
    for (final suffix in ['history', 'words', 'progress']) {
      await prefs.remove('$_prefix.$suffix');
    }
  }

  Future<void> record(PracticeRecord value) async {
    final rows = await history();
    final previous = rows
        .where((r) => r.item.sessionId == value.item.sessionId)
        .firstOrNull;
    if (previous != null &&
        previous.item.turnCount == value.item.turnCount &&
        previous.item.fluencyScore == value.item.fluencyScore) {
      await _snapshot(rows, await words());
      return;
    }
    rows.removeWhere((r) => r.item.sessionId == value.item.sessionId);
    rows.insert(0, value);
    await SharedPreferencesAsync().setString(
      '$_prefix.history',
      jsonEncode(rows),
    );
    await _snapshot(rows, await words());
  }
}
