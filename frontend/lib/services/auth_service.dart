import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:google_sign_in/google_sign_in.dart';

import '../models/account.dart';
import 'account_store.dart';
import 'speakup_api.dart';

abstract interface class AuthService {
  Future<Profile?> restore();
  Future<Profile> register(String name, String email, String password);
  Future<Profile> login(String email, String password);
  Future<Profile> signInWithGoogle();
  Future<String?> idToken();
  Stream<Profile?> get profileChanges;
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

  @override
  Future<Profile> signInWithGoogle() =>
      throw const AuthError('Google Sign-In requires Firebase authentication.');

  @override
  Future<String?> idToken() async => null;

  @override
  Stream<Profile?> get profileChanges => const Stream.empty();
}

class FirebaseAuthService implements AuthService {
  FirebaseAuthService({FirebaseAuth? auth, GoogleSignIn? googleSignIn})
    : _auth = auth ?? FirebaseAuth.instance,
      _google = googleSignIn ?? GoogleSignIn.instance;

  final FirebaseAuth _auth;
  final GoogleSignIn _google;
  Future<void>? _googleInit;

  bool _signingIn = false;

  AccountStore storeFor(String uid) => AccountStore(
    uid,
    tokenForOwner: () async {
      final user = _auth.currentUser;
      if (user == null || user.uid != uid) {
        throw const AuthError('Sign in again.');
      }
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) {
        throw const AuthError('Sign in again.');
      }
      return token;
    },
  );

  @override
  Future<Profile?> restore() async {
    // Wait for persisted web credentials before deciding that we are signed out.
    final user = await _auth.authStateChanges().first;
    return user == null ? null : _syncProfile(user);
  }

  @override
  Stream<Profile?> get profileChanges => _auth
      .authStateChanges()
      .distinct((a, b) => a?.uid == b?.uid)
      .skip(1)
      .where((user) => user == null || !_signingIn)
      .asyncMap((user) => user == null ? null : _syncProfile(user));

  Future<Profile> savePreferences(Profile profile) => _syncProfile(
    _auth.currentUser!,
    requestedName: profile.name,
    edit: profile,
  );

  Future<Profile> _syncProfile(
    User user, {
    String? requestedName,
    Profile? edit,
  }) async {
    if (edit != null && user.uid != edit.id) {
      throw const AuthError('Account changed.');
    }
    for (var attempt = 0; ; attempt++) {
      try {
        return await _syncOnce(user, requestedName, edit, attempt > 0);
      } on SpeakUpApiException catch (e) {
        if (attempt == 0 &&
            (e.statusCode == null ||
                e.statusCode == 401 ||
                e.statusCode == 409 ||
                e.statusCode! >= 500)) {
          await Future<void>.delayed(const Duration(milliseconds: 350));
          continue;
        }
        throw AuthError('Profile sync failed. Please retry. ${e.message}');
      }
    }
  }

  Future<Profile> _syncOnce(
    User user,
    String? requestedName,
    Profile? edit,
    bool refresh,
  ) async {
    late final String? token;
    try {
      token = await user.getIdToken(refresh);
    } on FirebaseAuthException catch (error) {
      throw AuthError(
        'Firebase signed you in, but ID token retrieval failed '
        '(${error.code}): ${error.message ?? error.code}',
      );
    }
    if (token == null || token.isEmpty) {
      throw const AuthError(
        'Firebase signed you in, but returned an empty ID token. Sign in again and retry.',
      );
    }
    final api = SpeakUpApi();
    late final Map<String, dynamic> remote;
    try {
      remote = await api.syncProfile(token, name: requestedName);
    } on FormatException catch (error) {
      throw AuthError('The backend returned an invalid profile: $error');
    } finally {
      api.close();
    }
    if (remote['uid'] != user.uid || _auth.currentUser?.uid != user.uid) {
      throw const AuthError('Account changed. Sign in again.');
    }
    final store = storeFor(user.uid);
    Profile? previous;
    try {
      previous = edit ?? await store.profile();
    } on StateError {
      previous = null;
    }
    final profile = Profile.fromJson(user.uid, {
      ...?previous?.toJson(),
      'name': remote['name'],
      'email': remote['email'],
    });
    final restored = await store.synchronize(
      preferences: profile,
      edit: edit != null,
    );
    if (_auth.currentUser?.uid != user.uid) {
      throw const AuthError('Account changed.');
    }
    return restored!;
  }

  @override
  Future<Profile> register(String name, String email, String password) async {
    var accountCreated = false;
    _signingIn = true;
    try {
      final credential = await _auth.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      accountCreated = true;
      await credential.user?.updateDisplayName(name.trim());
      await credential.user?.reload();
      return await _syncProfile(_auth.currentUser!, requestedName: name.trim());
    } on FirebaseAuthException catch (error) {
      final detail = _firebaseMessage(error);
      throw AuthError(
        accountCreated
            ? 'Your Firebase account was created, but setup stopped afterward. '
                  'Do not sign up again. Log in with this account to finish profile setup. $detail'
            : detail,
      );
    } finally {
      _signingIn = false;
    }
  }

  @override
  Future<Profile> login(String email, String password) async {
    _signingIn = true;
    try {
      Future<UserCredential> authenticate() => _auth.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      late final UserCredential credential;
      try {
        credential = await authenticate();
      } on FirebaseAuthException catch (error) {
        if (error.code != 'network-request-failed') rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 350));
        credential = await authenticate();
      }
      return await _syncProfile(credential.user!);
    } on FirebaseAuthException catch (error) {
      throw AuthError(_firebaseMessage(error));
    } finally {
      _signingIn = false;
    }
  }

  @override
  Future<Profile> signInWithGoogle() async {
    _signingIn = true;
    try {
      late final UserCredential result;
      if (kIsWeb) {
        result = await _auth.signInWithPopup(GoogleAuthProvider());
      } else {
        _googleInit ??= _google.initialize(
          serverClientId: '1031019378266-vl1frf7k8giloqhl9mgd57j38lnd0i32.apps.googleusercontent.com',
        );
        await _googleInit;
        final googleUser = await _google.authenticate();
        final credential = GoogleAuthProvider.credential(
          idToken: googleUser.authentication.idToken,
        );
        result = await _auth.signInWithCredential(credential);
      }
      return await _syncProfile(result.user!);
    } on FirebaseAuthException catch (error) {
      throw AuthError(_firebaseMessage(error));
    } on GoogleSignInException catch (error) {
      if (error.code == GoogleSignInExceptionCode.canceled) {
        throw const AuthError('Google Sign-In was cancelled.');
      }
      throw AuthError(
        'Google Sign-In failed (${error.code})'
        '${error.description == null ? '.' : ': ${error.description}'}',
      );
    } on SpeakUpApiException catch (error) {
      throw AuthError(error.message);
    } finally {
      _signingIn = false;
    }
  }

  static String _firebaseMessage(FirebaseAuthException error) =>
      switch (error.code) {
        'email-already-in-use' =>
          'This email already has an account. Log in instead.',
        'invalid-email' => 'Enter a valid email address.',
        'weak-password' => 'Choose a stronger password.',
        'user-not-found' ||
        'wrong-password' ||
        'invalid-credential' => 'Incorrect email or password.',
        'network-request-failed' => 'Check your internet connection and retry.',
        'too-many-requests' => 'Too many attempts. Wait a little and retry.',
        'popup-closed-by-user' ||
        'web-context-cancelled' => 'Google Sign-In was cancelled.',
        _ =>
          'Firebase authentication failed (${error.code})'
              '${error.message == null ? '.' : ': ${error.message}'}',
      };

  @override
  Future<String?> idToken() =>
      _auth.currentUser?.getIdToken() ?? Future.value(null);

  @override
  Future<void> logout() async {
    await _auth.signOut();
    if (_googleInit != null && _google.supportsAuthenticate()) {
      await _google.signOut();
    }
  }
}
