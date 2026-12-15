import '../services/speakup_api.dart';

const scenarios = {
  'casual_chat': 'Casual chat',
  'college_viva': 'College viva',
  'hr_screening': 'HR screening',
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
  const PracticeRecord(this.item, this.duration, this.tips);
  final SessionHistoryItem item;
  final Duration duration;
  final List<String> tips;

  factory PracticeRecord.completed(
    String id,
    String scenario,
    Duration duration,
    SessionSummary summary,
  ) => PracticeRecord(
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
  };
  factory PracticeRecord.fromJson(Map<String, dynamic> json) => PracticeRecord(
    SessionHistoryItem.fromJson(json),
    Duration(milliseconds: json['milliseconds']),
    List<String>.from(json['tips']),
  );
}

class Progress {
  Progress(this.records, DateTime now) {
    // Compare local calendar dates without daylight-saving offsets.
    DateTime day(DateTime d) => DateTime.utc(d.year, d.month, d.day);
    final today = day(now.toLocal());
    final activeDays = <int>{};
    var scores = 0;
    for (final record in records) {
      final daysAgo = today
          .difference(day(record.item.lastActiveAt.toLocal()))
          .inDays;
      activeDays.add(daysAgo);
      if (daysAgo >= 0 && daysAgo < 7) week[6 - daysAgo] += record.duration;
      total += record.duration;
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
  int streak = 0;
  int? score;
  Iterable<String> get tips => records
      .expand((r) => r.tips)
      .where((t) => t.trim().isNotEmpty)
      .toSet()
      .take(3);
}
