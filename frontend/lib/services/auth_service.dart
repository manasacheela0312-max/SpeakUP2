import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/account.dart';
import 'account_store.dart';

abstract interface class AuthService {
  Future<Profile?> restore();
  Future<Profile> register(String name, String email, String password);
  Future<Profile> login(String email, String password);
  Future<void> logout();
}

class AuthError implements Exception {
  const AuthError(this.message);
  final String message;
}

class LocalAuth implements AuthService {
  const LocalAuth();
  static const _active = 'speakup.v1.active';
  String _key(String email) => 'speakup.v1.login.${email.trim().toLowerCase()}';
  String _randomId() {
    final rng = Random.secure();
    return base64UrlEncode(List.generate(16, (_) => rng.nextInt(256)));
  }

  Future<List<int>> _derive(String password, String salt) async {
    final algorithm = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: 600000,
      bits: 256,
    );
    final key = await algorithm.deriveKeyFromPassword(
      password: password,
      nonce: base64Url.decode(salt),
    );
    return key.extractBytes();
  }

  @override
  Future<Profile?> restore() async {
    final id = await SharedPreferencesAsync().getString(_active);
    if (id == null) return null;
    return AccountStore(id).profile();
  }

  @override
  Future<Profile> register(String name, String email, String password) async {
    final prefs = SharedPreferencesAsync();
    const duplicate = AuthError(
      'This email is registered here. Log in instead.',
    );
    if (await prefs.containsKey(_key(email))) throw duplicate;
    final profile = Profile(
      _randomId(),
      name.trim(),
      email.trim().toLowerCase(),
    );
    final salt = _randomId();
    final hash = await _derive(password, salt);
    if (await prefs.containsKey(_key(email))) throw duplicate;
    await AccountStore(profile.id).save(profile);
    await prefs.setString(
      _key(email),
      jsonEncode({'uid': profile.id, 'salt': salt, 'hash': base64Encode(hash)}),
    );
    await prefs.setString(_active, profile.id);
    return profile;
  }

  @override
  Future<Profile> login(String email, String password) async {
    final prefs = SharedPreferencesAsync();
    final raw = await prefs.getString(_key(email));
    const invalid = AuthError('Incorrect email or password.');
    if (raw == null) throw invalid;
    final data = jsonDecode(raw);
    final hash = await _derive(password, data['salt']);
    if (Mac(hash) != Mac(base64Decode(data['hash']))) throw invalid;
    final profile = await AccountStore(data['uid']).profile();
    await prefs.setString(_active, profile.id);
    return profile;
  }

  @override
  Future<void> logout() => SharedPreferencesAsync().remove(_active);
}
