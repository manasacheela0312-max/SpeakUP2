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
  });
  final String id, name, email, scenario;
  final int dailyMinutes;

  Map<String, dynamic> toJson() => {
    'name': name,
    'email': email,
    'scenario': scenario,
    'minutes': dailyMinutes,
  };
  factory Profile.fromJson(String id, Map<String, dynamic> json) => Profile(
    id,
    json['name'],
    json['email'],
    scenario: json['scenario'],
    dailyMinutes: json['minutes'],
  );
}

class PracticeRecord {
  const PracticeRecord(
    this.item,
    this.duration,
    this.tips, {
    this.metrics = const {},
    this.focus,
  });
  final Map<String, dynamic> metrics;
  final String? focus;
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
  };
  factory PracticeRecord.fromJson(Map<String, dynamic> json) => PracticeRecord(
    SessionHistoryItem.fromJson(json),
    Duration(milliseconds: json['milliseconds']),
    List<String>.from(json['tips']),
    metrics: json['metrics'] ?? const {},
    focus: json['focus'],
  );
}

class Progress {
  Progress(this.records, DateTime now, [List<WordPractice> words = const []]) {
    // Compare local calendar dates without daylight-saving offsets.
    DateTime day(DateTime d) => DateTime.utc(d.year, d.month, d.day);
    final today = day(now.toLocal());
    final activeDays = <int>{};
    final attempts = <String>{};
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
      total += record.duration;
      xp += record.focus == null ? 10 : 15;
      scores += record.item.fluencyScore;
    }
    if (records.isNotEmpty) score = (scores / records.length).round();
    final start = activeDays.contains(0) ? 0 : 1;
    while (activeDays.contains(start + streak)) {
      streak++;
    }
  }
  final List<PracticeRecord> records;
  final week = List.filled(7, Duration.zero);
  Duration total = Duration.zero;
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
