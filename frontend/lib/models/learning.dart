import 'dart:math';

import 'account.dart';

const exercises = {
  'structure': 'Explain a point with a reason and an example.',
  'fillers': 'Take a breath, then give one uninterrupted explanation.',
  'pace': 'Give each point a clear ending at a steady pace.',
  'repetition': 'Compare two options with different sentence openings.',
  'pauses': 'Connect three events using first, then and finally.',
  'grammar': 'Describe a past experience and a future plan.',
};

class Weakness {
  Weakness(this.category, this.first) : last = first, due = first;
  final String category;
  final DateTime first;
  DateTime last, due;
  final examples = <String>{};
  int frequency = 0, step = 0;
  double severity = 0;
  String status = 'New';

  void observe(
    DateTime date,
    double value,
    Iterable<String> evidence,
    List<int> intervals,
  ) {
    final prior = severity;
    if (value > 0) {
      last = date;
      frequency++;
      examples.addAll(evidence.take(3));
    }
    status = frequency == 1 && value > 0
        ? 'New'
        : value == 0
        ? 'Improving'
        : value < prior
        ? 'Improving'
        : 'Persistent';
    severity = value;
    if (status == 'Improving') {
      step = min(step + 1, intervals.length - 1);
    } else {
      step = 0;
    }
    due = date.add(Duration(days: intervals[step]));
  }

  Map<String, dynamic> toJson() => {
    'category': category,
    'examples': examples.toList().reversed.take(3).toList(),
    'frequency': frequency,
    'severity': severity,
    'first': first.toIso8601String(),
    'last': last.toIso8601String(),
    'status': status,
    'due': due.toIso8601String(),
  };
}

/// Rebuild deterministically from the owner's completed sessions, oldest first.
/// Older scorecards lack event counts and cannot prove a weakness has improved.
class Learning {
  Learning(
    List<PracticeRecord> records,
    DateTime now, {
    List<int> intervals = const [1, 2, 4, 7, 14],
  }) {
    final openings = <String, int>{};
    for (final r in records.reversed) {
      if (r.words == 0) continue;
      final date = r.item.lastActiveAt.toLocal();
      void update(String category, double severity, Iterable<String> examples) {
        if (severity <= 0 && !areas.containsKey(category)) return;
        final area = areas.putIfAbsent(
          category,
          () => Weakness(category, date),
        );
        area.observe(date, severity.clamp(0, 1), examples, intervals);
      }

      final pace = r.item.averageWpm;
      if (pace > 0) {
        update('pace', max(0.0, max(100 - pace, pace - 155)) / 50, [
          '${pace.round()} WPM',
        ]);
      }
      update(
        'fillers',
        r.rate >= 3 ? r.rate / 12 : 0,
        r.counts('fillers').keys,
      );
      update('pauses', r.pauses * 20 / r.words, [
        '${r.pauses} long pauses in ${r.words} words',
      ]);
      update('grammar', r.grammar.length / 3, r.grammar);
      final repeats = r.counts('repeats');
      final starts = r.counts('openings');
      for (final key in starts.keys) {
        openings[key] = (openings[key] ?? 0) + 1;
      }
      final recurring = starts.keys.where(
        (k) => starts[k]! >= 3 || openings[k]! >= 3,
      );
      final count = repeats.values.fold(0, (a, b) => a + b);
      update('repetition', (count + recurring.length) * 20 / r.words, [
        ...repeats.keys,
        ...recurring,
      ]);
    }
    final recent = records.take(5);
    final score = recent.isEmpty
        ? null
        : recent.map((r) => r.item.fluencyScore).reduce((a, b) => a + b) /
              recent.length;
    level = score == null
        ? 'intermediate'
        : score < 65
        ? 'foundation'
        : score < 88
        ? 'intermediate'
        : 'advanced';
    final ranked = areas.values.toList();
    double priority(Weakness w) =>
        (w.due.isAfter(now) ? 0 : 3) +
        w.severity +
        min(w.frequency, 5) * 0.15 -
        (w.status == 'Improving' ? 1 : 0);
    ranked.sort((a, b) => priority(b).compareTo(priority(a)));
    final target = ranked
        .where(
          (w) =>
              !w.due.isAfter(now) ||
              w.status != 'Improving' &&
                  records.firstOrNull?.focus != w.category,
        )
        .firstOrNull;
    focus = target?.category ?? 'structure';
    variation = records.length;
    recurringOpenings.addAll(openings.keys.where((k) => openings[k]! >= 3));
  }
  final areas = <String, Weakness>{};
  final recurringOpenings = <String>[];
  late final String focus, level;
  late final int variation;
  String scenario(String preferred) {
    final options = switch (focus) {
      'pace' => ['ordering_food', 'office_standup', 'casual_chat'],
      'pauses' => ['casual_chat', 'college_viva', 'office_standup'],
      'grammar' => ['hr_screening', 'office_standup', 'college_viva'],
      'repetition' => ['college_viva', 'casual_chat', 'hr_screening'],
      'fillers' => ['hr_screening', 'college_viva', 'office_standup'],
      _ => [preferred, ...scenarios.keys.where((s) => s != preferred)],
    };
    return options[variation % options.length];
  }

  Map<String, dynamic> get plan => {
    'focus': focus,
    'level': level,
    'variation': variation,
  };
  Map<String, dynamic> toJson() => {
    'plan': plan,
    'weaknesses': areas.values.map((e) => e.toJson()).toList(),
    'openings': recurringOpenings,
  };
}
