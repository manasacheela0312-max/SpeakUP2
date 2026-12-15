import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/account.dart';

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

  Future<List<PracticeRecord>> history() async {
    final raw = await SharedPreferencesAsync().getString('$_prefix.history');
    if (raw == null) return [];
    return (jsonDecode(raw) as List)
        .map((row) => PracticeRecord.fromJson(row))
        .toList();
  }

  Future<void> record(PracticeRecord value) async {
    final rows = await history();
    rows.removeWhere((r) => r.item.sessionId == value.item.sessionId);
    rows.insert(0, value);
    await SharedPreferencesAsync().setString(
      '$_prefix.history',
      jsonEncode(rows),
    );
  }
}
