import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/account.dart';
import '../models/learning.dart';
import 'speakup_api.dart';

class AccountStore {
  const AccountStore(this.uid, {this.tokenForOwner});
  final Future<String> Function()? tokenForOwner;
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
        ...Learning(
          records.where((r) => r.mode == 'conversation').toList(),
          now,
        ).toJson(),
        'review': reviewWords(words).toList(),
      }),
    );
  }

  // Local writes precede sync so a failed request can be retried on next login.
  Future<Profile?> synchronize({
    Profile? preferences,
    bool edit = false,
    SpeakUpApi? client,
  }) async {
    final getToken = tokenForOwner;
    if (getToken == null) return null;
    final token = await getToken();
    final prefs = SharedPreferencesAsync();
    final generation = await prefs.getInt('$_prefix.generation');
    final records = await history();
    final events = await words();
    final api = client ?? SpeakUpApi();
    try {
      final remote = await api.syncProgress(token, {
        'generation': generation ?? 0,
        if (generation == null) 'legacy': [for (final r in records) r.toJson()],
        'offset_minutes': DateTime.now().timeZoneOffset.inMinutes,
        'sessions': [
          for (final r in records)
            {
              'session_id': r.item.sessionId,
              'turn_count': r.item.turnCount,
              'milliseconds': r.duration.inMilliseconds,
            },
        ],
        'words': [for (final w in events) w.toJson()],
        if (preferences != null)
          'preferences': {
            'scenario': preferences.scenario,
            'minutes': preferences.dailyMinutes,
          },
        if (preferences != null) 'profile_settings': preferences.toApiJson(),
        'edit_preferences': edit,
      });
      if (remote['uid'] != uid) throw StateError('Unexpected profile owner');
      final restored = [
        for (final r in remote['records']) PracticeRecord.fromJson(r),
      ];
      final practice = [
        for (final w in remote['words']) WordPractice.fromJson(w),
      ];
      final next = remote['generation'] as int;
      await prefs.setString('$_prefix.history', jsonEncode(restored));
      await prefs.setString('$_prefix.words', jsonEncode(practice));
      await _snapshot(restored, practice);
      await prefs.setInt('$_prefix.generation', next);
      if (preferences == null) return null;
      final settings = remote['preferences'];
      final value = Profile.fromJson(uid, {
        ...preferences.toJson(),
        ...?remote['profile_settings'] as Map<String, dynamic>?,
        'scenario': settings?['scenario'] ?? preferences.scenario,
        'minutes': settings?['minutes'] ?? preferences.dailyMinutes,
      });
      await save(value);
      return value;
    } finally {
      if (client == null) api.close();
    }
  }

  Future<void> logWord(WordPractice entry) async {
    final rows = [entry, ...await words()];
    await SharedPreferencesAsync().setString(
      '$_prefix.words',
      jsonEncode(rows),
    );
    await _snapshot(await history(), rows);
    await synchronize();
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
      await synchronize();
      return;
    }
    rows.removeWhere((r) => r.item.sessionId == value.item.sessionId);
    rows.insert(0, value);
    await SharedPreferencesAsync().setString(
      '$_prefix.history',
      jsonEncode(rows),
    );
    await _snapshot(rows, await words());
    await synchronize();
  }
}
