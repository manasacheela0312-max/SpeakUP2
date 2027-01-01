import '../services/speakup_api.dart';

const scenarios = {
  'casual_chat': 'Casual chat',
  'college_viva': 'College viva',
  'hr_screening': 'HR screening',
  'office_standup': 'Office standup',
  'ordering_food': 'Ordering food',
};

class Profile {
  const Profile(
    this.id,
    this.name,
    this.email, {
    this.scenario = 'casual_chat',
    this.dailyMinutes = 5,
    this.avatarColor = 'sky',
    this.nativeLanguage = 'English',
    this.readingSpeed = 1,
    this.audioHints = true,
    this.streakEnabled = true,
  });
  final String id, name, email, scenario;
  final int dailyMinutes;
  final String avatarColor, nativeLanguage;
  final double readingSpeed;
  final bool audioHints, streakEnabled;

  Map<String, dynamic> toJson() => {
    'name': name,
    'email': email,
    'scenario': scenario,
    'minutes': dailyMinutes,
    'avatar_color': avatarColor,
    'native_language': nativeLanguage,
    'reading_speed': readingSpeed,
    'audio_hints': audioHints,
    'streak_enabled': streakEnabled,
  };
  factory Profile.fromJson(String id, Map<String, dynamic> json) => Profile(
    id,
    json['name'],
    json['email'],
    scenario: json['scenario'] as String? ?? 'casual_chat',
    dailyMinutes: (json['minutes'] as num?)?.toInt() ?? 5,
    avatarColor: json['avatar_color'] as String? ?? 'sky',
    nativeLanguage: json['native_language'] as String? ?? 'English',
    readingSpeed: (json['reading_speed'] as num?)?.toDouble() ?? 1,
    audioHints: json['audio_hints'] as bool? ?? true,
    streakEnabled: json['streak_enabled'] as bool? ?? true,
  );

  Map<String, dynamic> toApiJson() => {
    'display_name': name,
    'avatar_color': avatarColor,
    'daily_goal_minutes': dailyMinutes,
    'preferred_scenario': scenario,
    'streak_enabled': streakEnabled,
    'timezone': 'Asia/Kolkata',
    'native_language': nativeLanguage,
    'reading_speed': readingSpeed,
    'audio_hints': audioHints,
  };
}

class PracticeRecord {
  const PracticeRecord(
    this.item,
    this.duration,
    this.tips, {
    this.metrics = const {},
    this.focus,
    this.mode = 'conversation',
  });
  final Map<String, dynamic> metrics;
  final String? focus;
  final String mode;
  int get words => metrics['words'] ?? 0;
  int get pauses => metrics['pauses'] ?? 0;
  double get rate => (metrics['rate'] as num?)?.toDouble() ?? 0;
  Map<String, int> counts(String key) =>
      Map<String, int>.from(metrics[key] ?? {});
  List<String> get grammar => List<String>.from(metrics['grammar'] ?? []);
  final SessionHistoryItem item;
  final Duration duration;
  final List<String> tips;

  factory PracticeRecord.completed(
    String id,
    String scenario,
    Duration duration,
    SessionSummary summary, {
    String? focus,
    String mode = 'conversation',
  }) => PracticeRecord(
    SessionHistoryItem(
      sessionId: id,
      scenario: scenario,
      turnCount: summary.turnCount,
      averageWpm: summary.averageWpm,
      fluencyScore: summary.fluencyScore,
      lastActiveAt: DateTime.now(),
    ),
    duration,
    summary.coachingTips,
    focus: focus,
    mode: mode,
    metrics: {
      'words': summary.words,
      'pauses': summary.totalLongPauses,
      'rate': summary.rate,
      'fillers': summary.fillers,
      'openings': summary.openings,
      'repeats': summary.repeats,
      'grammar': [for (final g in summary.grammarUpgrades) g.original],
    },
  );

  Map<String, dynamic> toJson() => {
    'session_id': item.sessionId,
    'scenario': item.scenario,
    'turn_count': item.turnCount,
    'average_wpm': item.averageWpm,
    'fluency_score': item.fluencyScore,
    'last_active_at': item.lastActiveAt.toUtc().toIso8601String(),
    'milliseconds': duration.inMilliseconds,
    'tips': tips,
    'metrics': metrics,
    'focus': focus,
    'mode': mode,
  };
  factory PracticeRecord.fromJson(Map<String, dynamic> json) => PracticeRecord(
    SessionHistoryItem.fromJson(json),
    Duration(milliseconds: json['milliseconds']),
    List<String>.from(json['tips']),
    metrics: json['metrics'] ?? const {},
    focus: json['focus'],
    mode: json['mode'] as String? ?? 'conversation',
  );
}

class Progress {
  Progress(this.records, DateTime now, [List<WordPractice> words = const []]) {
    // Compare local calendar dates without daylight-saving offsets.
    DateTime day(DateTime d) => DateTime.utc(d.year, d.month, d.day);
    final today = day(now.toLocal());
    final activeDays = <int>{};
    final attempts = <String>{};
    final trendWpmTotals = List<double>.filled(7, 0);
    final trendWpmCounts = List<int>.filled(7, 0);
    final trendFillers = List<int>.filled(7, 0);
    final trendReadingTotals = List<double>.filled(7, 0);
    final trendReadingCounts = List<int>.filled(7, 0);
    for (final w in words.where((w) => w.action == 'Recorded')) {
      final ago = today.difference(day(w.date.toLocal())).inDays;
      activeDays.add(ago);
      attempts.add('$ago:${w.word}');
    }
    xp = attempts.length * 3;
    if (attempts.isNotEmpty) badges.add('Word explorer');
    if (records.isNotEmpty) badges.add('First conversation');
    if (records.length >= 5) badges.add('Five sessions');
    if (records.length >= 20) badges.add('Twenty sessions');
    if (records.any((r) => r.focus != null)) badges.add('Guided practice');
    for (int i = 1; i < records.length; i++) {
      final previous = records[i], current = records[i - 1];
      if (previous.words >= 20 &&
          current.words >= 20 &&
          previous.rate >= 5 &&
          current.rate <= previous.rate / 2) {
        xp += 5;
        if (!badges.contains('Clearer speech')) badges.add('Clearer speech');
      }
    }
    var scores = 0;
    for (final record in records) {
      final daysAgo = today
          .difference(day(record.item.lastActiveAt.toLocal()))
          .inDays;
      activeDays.add(daysAgo);
      if (daysAgo >= 0 && daysAgo < 7) week[6 - daysAgo] += record.duration;
      if (daysAgo >= 0 && daysAgo < 7) {
        final index = 6 - daysAgo;
        if (record.item.averageWpm > 0) {
          trendWpmTotals[index] += record.item.averageWpm;
          trendWpmCounts[index]++;
        }
        trendFillers[index] += record
            .counts('fillers')
            .values
            .fold(0, (total, count) => total + count);
        final accuracy = (record.metrics['accuracy_percent'] as num?)
            ?.toDouble();
        if (record.mode == 'reading' && accuracy != null) {
          trendReadingTotals[index] += accuracy;
          trendReadingCounts[index]++;
        }
      }
      if (day(record.item.lastActiveAt.toLocal()) == today) {
        dailyDuration += record.duration;
      }
      total += record.duration;
      if (record.item.averageWpm > 0) {
        wpmTotal += record.item.averageWpm;
        wpmCount++;
      }
      if (record.mode == 'reading' &&
          record.metrics['accuracy_percent'] is num) {
        readingAccuracyTotal += (record.metrics['accuracy_percent'] as num)
            .toDouble();
        readingAccuracyCount++;
      }
      modeSessions[record.mode] = (modeSessions[record.mode] ?? 0) + 1;
      modeDurations[record.mode] =
          (modeDurations[record.mode] ?? Duration.zero) + record.duration;
      xp += record.focus == null ? 10 : 15;
      scores += record.item.fluencyScore;
    }
    trendWpm = [
      for (int i = 0; i < 7; i++)
        trendWpmCounts[i] == 0 ? 0 : trendWpmTotals[i] / trendWpmCounts[i],
    ];
    fillerTrend = trendFillers;
    readingAccuracyTrend = [
      for (int i = 0; i < 7; i++)
        trendReadingCounts[i] == 0
            ? 0
            : trendReadingTotals[i] / trendReadingCounts[i],
    ];
    if (records.isNotEmpty) score = (scores / records.length).round();
    final start = activeDays.contains(0) ? 0 : 1;
    while (activeDays.contains(start + streak)) {
      streak++;
    }
  }
  final List<PracticeRecord> records;
  final week = List.filled(7, Duration.zero);
  Duration total = Duration.zero;
  Duration dailyDuration = Duration.zero;
  final Map<String, int> modeSessions = {};
  final Map<String, Duration> modeDurations = {};
  late final List<double> trendWpm;
  late final List<int> fillerTrend;
  late final List<double> readingAccuracyTrend;
  double wpmTotal = 0, readingAccuracyTotal = 0;
  int wpmCount = 0, readingAccuracyCount = 0;
  double get averageWpm => wpmCount == 0 ? 0 : wpmTotal / wpmCount;
  double get averageReadingAccuracy => readingAccuracyCount == 0
      ? 0
      : readingAccuracyTotal / readingAccuracyCount;
  final badges = <String>[];
  int xp = 0;
  int streak = 0;
  int? score;
  Iterable<String> get tips => records
      .expand((r) => r.tips)
      .where((t) => t.trim().isNotEmpty)
      .toSet()
      .take(3);
}

class WordPractice {
  const WordPractice(this.word, this.date, this.action);
  final String word, action;
  final DateTime date;
  Map<String, dynamic> toJson() => {
    'word': word,
    'date': date.toUtc().toIso8601String(),
    'action': action,
  };
  factory WordPractice.fromJson(Map<String, dynamic> j) =>
      WordPractice(j['word'], DateTime.parse(j['date']), j['action']);
}

Set<String> reviewWords(List<WordPractice> history) {
  final pending = <String>{};
  for (final e in history.reversed) {
    if (e.action == 'Review later') pending.add(e.word);
    if (e.action == 'Reviewed') pending.remove(e.word);
  }
  return pending;
}
