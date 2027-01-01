import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../models/practice_modes.dart';

class SpeakUpApiException implements Exception {
  const SpeakUpApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class TurnFluency {
  const TurnFluency({
    required this.wpm,
    required this.paceLabel,
    required this.fillerCount,
    required this.fillerWords,
    required this.longPauses,
  });

  final double wpm;
  final String paceLabel;
  final int fillerCount;
  final Map<String, int> fillerWords;
  final List<Map<String, dynamic>> longPauses;

  factory TurnFluency.fromJson(Map<String, dynamic> json) {
    final rawFillerWords = json['filler_words'] as Map<String, dynamic>? ?? {};
    return TurnFluency(
      wpm: (json['wpm'] as num).toDouble(),
      paceLabel: json['pace_label'] as String,
      fillerCount: (json['filler_count'] as num).toInt(),
      fillerWords: rawFillerWords.map(
        (word, count) => MapEntry(word, (count as num).toInt()),
      ),
      longPauses: (json['long_pauses'] as List<dynamic>? ?? [])
          .map((pause) => Map<String, dynamic>.from(pause as Map))
          .toList(),
    );
  }
}

class TurnResult {
  const TurnResult({
    required this.userTranscript,
    required this.aiReplyText,
    required this.audioBase64,
    required this.fluency,
  });

  final String userTranscript;
  final String aiReplyText;
  final String audioBase64;
  final TurnFluency fluency;

  factory TurnResult.fromJson(Map<String, dynamic> json) => TurnResult(
    userTranscript: json['user_transcript'] as String,
    aiReplyText: json['ai_reply_text'] as String,
    audioBase64: json['audio_base64'] as String,
    fluency: TurnFluency.fromJson(json['fluency'] as Map<String, dynamic>),
  );
}

class GrammarUpgrade {
  const GrammarUpgrade({
    required this.original,
    required this.improved,
    required this.reason,
  });

  final String original;
  final String improved;
  final String reason;

  factory GrammarUpgrade.fromJson(Map<String, dynamic> json) => GrammarUpgrade(
    original: json['original'] as String,
    improved: json['improved'] as String,
    reason: json['reason'] as String,
  );
}

class SessionSummary {
  const SessionSummary({
    required this.fluencyScore,
    required this.averageWpm,
    required this.totalFillerWords,
    required this.totalLongPauses,
    required this.turnCount,
    required this.grammarUpgrades,
    required this.coachingTips,
    this.words = 0,
    this.rate = 0,
    this.fillers = const {},
    this.repeats = const {},
    this.openings = const {},
  });

  final int words;
  final double rate;
  final Map<String, int> fillers, repeats, openings;
  Iterable<String> get examples => [
    for (final e in fillers.entries)
      'Possible filler · “${e.key}” × ${e.value}',
    for (final e in repeats.entries)
      'Possible restart · “${e.key}” × ${e.value}',
    for (final e in openings.entries)
      if (e.value > 1) 'Repeated opening · “${e.key}” × ${e.value}',
  ];
  final int fluencyScore;
  final double averageWpm;
  final int totalFillerWords;
  final int totalLongPauses;
  final int turnCount;
  final List<GrammarUpgrade> grammarUpgrades;
  final List<String> coachingTips;

  factory SessionSummary.fromJson(Map<String, dynamic> json) => SessionSummary(
    words: json['total_words'] ?? 0,
    rate: (json['filler_rate'] as num?)?.toDouble() ?? 0,
    fillers: Map<String, int>.from(json['filler_words'] ?? {}),
    repeats: Map<String, int>.from(json['repetitions'] ?? {}),
    openings: Map<String, int>.from(json['openings'] ?? {}),
    fluencyScore: (json['fluency_score'] as num).toInt(),
    averageWpm: (json['average_wpm'] as num).toDouble(),
    totalFillerWords: (json['total_filler_words'] as num).toInt(),
    totalLongPauses: (json['total_long_pauses'] as num).toInt(),
    turnCount: (json['turn_count'] as num).toInt(),
    grammarUpgrades: (json['grammar_upgrades'] as List<dynamic>)
        .map(
          (upgrade) => GrammarUpgrade.fromJson(upgrade as Map<String, dynamic>),
        )
        .toList(),
    coachingTips: (json['coaching_tips'] as List<dynamic>)
        .map((tip) => tip as String)
        .toList(),
  );
}

class SessionHistoryItem {
  const SessionHistoryItem({
    required this.sessionId,
    required this.scenario,
    required this.turnCount,
    required this.averageWpm,
    required this.fluencyScore,
    required this.lastActiveAt,
  });

  final String sessionId;
  final String scenario;
  final int turnCount;
  final double averageWpm;
  final int fluencyScore;
  final DateTime lastActiveAt;

  factory SessionHistoryItem.fromJson(Map<String, dynamic> json) =>
      SessionHistoryItem(
        sessionId: json['session_id'] as String,
        scenario: json['scenario'] as String,
        turnCount: (json['turn_count'] as num).toInt(),
        averageWpm: (json['average_wpm'] as num).toDouble(),
        fluencyScore: (json['fluency_score'] as num).toInt(),
        lastActiveAt: DateTime.parse(json['last_active_at'] as String),
      );
}

class ConversationMessage {
  const ConversationMessage({
    required this.role,
    required this.content,
    required this.createdAt,
  });

  final String role;
  final String content;
  final DateTime createdAt;

  factory ConversationMessage.fromJson(Map<String, dynamic> json) =>
      ConversationMessage(
        role: json['role'] as String,
        content: json['content'] as String,
        createdAt: DateTime.parse(json['created_at'] as String),
      );
}

class SessionDetail {
  const SessionDetail({
    required this.sessionId,
    required this.scenario,
    required this.messages,
    this.summary,
  });

  final String sessionId;
  final String scenario;
  final List<ConversationMessage> messages;
  final SessionSummary? summary;

  factory SessionDetail.fromJson(Map<String, dynamic> json) => SessionDetail(
    sessionId: json['session_id'] as String,
    scenario: json['scenario'] as String,
    messages: (json['messages'] as List<dynamic>)
        .map((row) => ConversationMessage.fromJson(row as Map<String, dynamic>))
        .toList(),
    summary: json['summary'] == null
        ? null
        : SessionSummary.fromJson(json['summary'] as Map<String, dynamic>),
  );
}

class SpeakUpApi {
  SpeakUpApi({this.profileId, String? baseUrl, http.Client? client})
    : baseUrl = _normalizeBaseUrl(baseUrl ?? defaultBaseUrl),
      _client = client ?? http.Client(),
      _ownsClient = client == null;

  final String? profileId;
  final String baseUrl;
  final http.Client _client;
  final bool _ownsClient;

  static String get defaultBaseUrl {
    const configured = String.fromEnvironment('SPEAKUP_API_URL');
    if (configured.trim().isNotEmpty) return configured;
    // Local debug builds must run against this checkout. Keep hosted builds
    // on the deployed API and allow an explicit host for physical devices.
    if (kDebugMode) {
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        return 'http://10.0.2.2:8000';
      }
      if (!kIsWeb ||
          ['localhost', '127.0.0.1', '::1'].contains(Uri.base.host)) {
        return 'http://127.0.0.1:8000';
      }
    }
    return 'https://speakup2.onrender.com';
  }

  static String _normalizeBaseUrl(String value) {
    final uri = Uri.parse(value.trim());
    if (!['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException(
        'SPEAKUP_API_URL must be an HTTP or HTTPS server URL.',
      );
    }
    return uri
        .toString()
        .replaceFirst(RegExp(r'/+$'), '')
        .replaceFirst(RegExp(r'/api/v1$'), '');
  }

  Map<String, String> _headers(String? idToken) {
    final headers = <String, String>{'Accept': 'application/json'};
    if (idToken != null && idToken.isNotEmpty) {
      headers['Authorization'] = 'Bearer $idToken';
    } else if (profileId != null) {
      headers['X-Development-Profile'] = profileId!;
    }
    return headers;
  }

  Uri _uri(String path) => Uri.parse('$baseUrl$path');

  Map<String, dynamic> _decodeObjectResponse(int statusCode, String body) {
    if (statusCode < 200 || statusCode >= 300) {
      var message = 'Request failed with status $statusCode.';
      try {
        final decoded = jsonDecode(body);
        if (decoded is Map<String, dynamic> && decoded['detail'] is String) {
          message = decoded['detail'] as String;
        }
      } on FormatException {
        // Keep the status message when the server does not return JSON.
      }
      throw SpeakUpApiException(message, statusCode: statusCode);
    }
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('The API returned an invalid object.');
    }
    return decoded;
  }

  Future<dynamic> _getJson(String path, String? token) async {
    final uri = _uri(path);
    late final http.Response response;
    try {
      response = await _client
          .get(uri, headers: _headers(token))
          .timeout(const Duration(seconds: 30));
    } on http.ClientException {
      throw SpeakUpApiException(
        'Cannot connect to $baseUrl. Check the server and your connection, then retry.',
      );
    } on TimeoutException {
      throw SpeakUpApiException('GET $uri timed out. Please retry.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      _decodeObjectResponse(
        response.statusCode,
        utf8.decode(response.bodyBytes),
      );
    }
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  Future<Map<String, dynamic>> _uploadForm({
    required String path,
    required Map<String, String> fields,
    String? filePath,
    String? idToken,
  }) async {
    final request = http.MultipartRequest('POST', _uri(path))
      ..headers.addAll(_headers(idToken))
      ..fields.addAll(fields);

    if (filePath != null) {
      if (kIsWeb) {
        final blobResponse = await _client.get(Uri.parse(filePath));
        if (blobResponse.statusCode < 200 || blobResponse.statusCode >= 300) {
          throw SpeakUpApiException(
            'Unable to read the recorded audio (status '
            '${blobResponse.statusCode}).',
            statusCode: blobResponse.statusCode,
          );
        }
        if (blobResponse.bodyBytes.isEmpty) {
          throw const SpeakUpApiException('The recorded audio is empty.');
        }
        request.files.add(
          http.MultipartFile.fromBytes(
            'audio',
            blobResponse.bodyBytes,
            filename: 'practice.wav',
            contentType: MediaType('audio', 'wav'),
          ),
        );
      } else {
        request.files.add(
          await http.MultipartFile.fromPath(
            'audio',
            filePath,
            filename: 'practice.wav',
            contentType: MediaType('audio', 'wav'),
          ),
        );
      }
    }

    late final http.StreamedResponse streamed;
    try {
      streamed = await _client
          .send(request)
          .timeout(const Duration(seconds: 120));
    } on http.ClientException {
      throw SpeakUpApiException(
        'Cannot connect to $baseUrl. Check the server and your connection, then retry.',
      );
    } on TimeoutException {
      throw SpeakUpApiException('POST ${request.url} timed out. Please retry.');
    }
    final body = await streamed.stream.bytesToString().timeout(
      const Duration(seconds: 30),
    );
    return _decodeObjectResponse(streamed.statusCode, body);
  }

  Future<List<ScenarioPrompt>> getScenarioPrompts({String? idToken}) async {
    final decoded = await _getJson('/api/v1/scenarios', idToken);
    if (decoded is! Map<String, dynamic> || decoded['prompts'] is! List) {
      throw const FormatException('The API returned invalid scenario prompts.');
    }
    return (decoded['prompts'] as List)
        .map((item) => ScenarioPrompt.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<ScenarioEvaluation> evaluateScenario({
    required String filePath,
    required String promptId,
    String? idToken,
  }) async {
    final result = await _uploadForm(
      path: '/api/v1/scenarios/evaluate',
      fields: {'prompt_id': promptId},
      filePath: filePath,
      idToken: idToken,
    );
    return ScenarioEvaluation.fromJson(result);
  }

  Future<List<ReadingPassage>> getReadingPassages({String? idToken}) async {
    final decoded = await _getJson('/api/v1/reading/passages', idToken);
    if (decoded is! Map<String, dynamic> || decoded['passages'] is! List) {
      throw const FormatException('The API returned invalid reading passages.');
    }
    return (decoded['passages'] as List)
        .map((item) => ReadingPassage.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<ReadingEvaluation> evaluateReading({
    String? filePath,
    required String passageId,
    String? idToken,
    double? durationSeconds,
  }) async {
    final result = await _uploadForm(
      path: '/api/v1/reading/evaluate',
      fields: {
        'passage_id': passageId,
        if (durationSeconds != null)
          'duration_seconds': durationSeconds.toString(),
      },
      filePath: filePath,
      idToken: idToken,
    );
    return ReadingEvaluation.fromJson(result);
  }

  Future<ReadingEvaluation> evaluateReadingTranscript({
    required String passageId,
    required String transcript,
    String? idToken,
    double? durationSeconds,
  }) async {
    final result = await _uploadForm(
      path: '/api/v1/reading/evaluate',
      fields: {
        'passage_id': passageId,
        'transcribed_text': transcript,
        if (durationSeconds != null)
          'duration_seconds': durationSeconds.toString(),
      },
      idToken: idToken,
    );
    return ReadingEvaluation.fromJson(result);
  }

  Future<Map<String, dynamic>> getProfile({String? idToken}) async {
    final decoded = await _getJson('/api/v1/profile', idToken);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('The API returned an invalid profile.');
    }
    return decoded;
  }

  Future<Map<String, dynamic>> updateProfile(
    Map<String, dynamic> profile, {
    String? idToken,
  }) async => _sendJson('profile', profile, idToken, put: true);

  Future<Map<String, dynamic>> getDashboardStats({String? idToken}) async {
    final decoded = await _getJson('/api/v1/dashboard/stats', idToken);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('The API returned invalid dashboard stats.');
    }
    return decoded;
  }

  Future<Map<String, dynamic>> _sendJson(
    String path,
    Map<String, dynamic> data,
    String? token, {
    bool put = false,
  }) async {
    final method = put ? 'PUT' : 'POST';
    final send = put ? _client.put : _client.post;
    final uri = _uri('/api/v1/$path');
    late final http.Response response;
    try {
      response = await send(
        uri,
        headers: {..._headers(token), 'Content-Type': 'application/json'},
        body: jsonEncode(data),
      ).timeout(const Duration(seconds: 60));
    } on http.ClientException catch (error) {
      throw SpeakUpApiException(
        'Cannot connect to $baseUrl. Network error: ${error.message}',
      );
    } on TimeoutException catch (error) {
      throw SpeakUpApiException('$method $uri timed out: $error');
    }
    if (response.statusCode == 404) {
      throw SpeakUpApiException(
        '$method $uri returned 404. This API route is missing on the selected backend. Deploy the updated backend or check SPEAKUP_API_URL.',
        statusCode: 404,
      );
    }
    return _decodeObjectResponse(
      response.statusCode,
      utf8.decode(response.bodyBytes),
    );
  }

  Future<Map<String, dynamic>> syncProfile(String idToken, {String? name}) =>
      _sendJson('users/me', {'name': ?name}, idToken);

  Future<Map<String, dynamic>> syncProgress(
    String token,
    Map<String, dynamic> data,
  ) => _sendJson('users/me/progress', data, token);

  Future<({String text, String audio})> start(
    String id,
    String scenario,
    Map<String, dynamic> plan,
    String? token,
  ) async {
    final result = await _sendJson('conversations/start', {
      ...plan,
      'session_id': id,
      'scenario': scenario,
    }, token);
    return (
      text: result['ai_reply_text'] as String,
      audio: result['audio_base64'] as String,
    );
  }

  Future<Uint8List> pronounce(String word, {String? idToken}) async {
    final result = await _sendJson('pronunciation', {'word': word}, idToken);
    final raw = result['audio_base64'];
    if (raw is! String || raw.trim().isEmpty) {
      throw const SpeakUpApiException(
        'The speech service returned no audio. Try again.',
      );
    }
    return base64Decode(raw);
  }

  Future<void> deletePractice({String? idToken}) async {
    final response = await _client
        .delete(_uri('/api/v1/user/data'), headers: _headers(idToken))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 204) {
      throw SpeakUpApiException(
        'Practice deletion was not confirmed (${response.statusCode}).',
      );
    }
  }

  Future<TurnResult> sendTurn({
    required String filePath,
    required String sessionId,
    String scenario = 'casual_chat',
    String? idToken,
  }) async {
    final request = http.MultipartRequest('POST', _uri('/api/v1/turn'))
      ..headers.addAll(_headers(idToken))
      ..fields['session_id'] = sessionId
      ..fields['scenario'] = scenario;

    if (kIsWeb) {
      final blobResponse = await _client.get(Uri.parse(filePath));
      if (blobResponse.statusCode < 200 || blobResponse.statusCode >= 300) {
        throw SpeakUpApiException(
          'Unable to read the recorded audio (status '
          '${blobResponse.statusCode}).',
          statusCode: blobResponse.statusCode,
        );
      }
      if (blobResponse.bodyBytes.isEmpty) {
        throw const SpeakUpApiException('The recorded audio is empty.');
      }
      request.files.add(
        http.MultipartFile.fromBytes(
          'audio',
          blobResponse.bodyBytes,
          filename: 'turn.wav',
          contentType: MediaType('audio', 'wav'),
        ),
      );
    } else {
      request.files.add(
        await http.MultipartFile.fromPath(
          'audio',
          filePath,
          filename: 'turn.wav',
          contentType: MediaType('audio', 'wav'),
        ),
      );
    }

    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 120));
    final body = await response.stream.bytesToString().timeout(
      const Duration(seconds: 30),
    );
    return TurnResult.fromJson(
      _decodeObjectResponse(response.statusCode, body),
    );
  }

  Future<SessionSummary> getSessionSummary(
    String sessionId, {
    String? idToken,
  }) async {
    final response = await _client.get(
      _uri('/api/v1/sessions/${Uri.encodeComponent(sessionId)}/summary'),
      headers: _headers(idToken),
    );
    return SessionSummary.fromJson(
      _decodeObjectResponse(response.statusCode, response.body),
    );
  }

  Future<List<SessionHistoryItem>> getSessions({String? idToken}) async {
    final response = await _client.get(
      _uri('/api/v1/sessions'),
      headers: _headers(idToken),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      _decodeObjectResponse(response.statusCode, response.body);
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! List<dynamic>) {
      throw const FormatException('The API returned an invalid session list.');
    }
    return decoded
        .map(
          (session) =>
              SessionHistoryItem.fromJson(session as Map<String, dynamic>),
        )
        .toList();
  }

  Future<SessionDetail> getSessionDetail(
    String sessionId, {
    String? idToken,
  }) async {
    final response = await _client.get(
      _uri('/api/v1/sessions/${Uri.encodeComponent(sessionId)}/detail'),
      headers: _headers(idToken),
    );
    return SessionDetail.fromJson(
      _decodeObjectResponse(response.statusCode, response.body),
    );
  }

  void close() {
    if (_ownsClient) {
      _client.close();
    }
  }
}
