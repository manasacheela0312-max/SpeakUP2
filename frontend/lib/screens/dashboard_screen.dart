import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../models/account.dart';
import '../models/learning.dart';
import '../services/account_store.dart';
import '../services/auth_service.dart';
import '../services/speakup_api.dart';
import 'practice_screen.dart';
import 'pronunciation_screen.dart';
import 'reading_practice_screen.dart';
import 'scenario_practice_screen.dart';
import '../widgets/brand.dart';
import 'profile_screen.dart';

String _time(Duration value) {
  if (value.inSeconds < 60) return '${value.inSeconds}s';
  if (value.inMinutes < 60) {
    return '${value.inMinutes}m ${value.inSeconds % 60}s';
  }
  return '${value.inHours}h ${value.inMinutes % 60}m';
}

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    required this.profile,
    required this.auth,
    required this.onLogout,
    this.initialDestination = AppDestination.dashboard,
  });
  final AppDestination initialDestination;
  final Profile profile;
  final AuthService auth;
  final VoidCallback onLogout;
  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  late final account = widget.auth is FirebaseAuthService
      ? (widget.auth as FirebaseAuthService).storeFor(widget.profile.id)
      : AccountStore(widget.profile.id);
  late Future<(Profile, List<PracticeRecord>, List<WordPractice>)> data =
      _load();
  late Future<List<SessionHistoryItem>> sessionList = _loadSessions();
  Future<(Profile, List<PracticeRecord>, List<WordPractice>)> _load() async =>
      (await account.profile(), await account.history(), await account.words());
  Future<List<SessionHistoryItem>> _loadSessions() async {
    final token = await widget.auth.idToken();
    if (token == null) {
      return (await account.history()).map((record) => record.item).toList();
    }
    final api = SpeakUpApi();
    try {
      return await api.getSessions(idToken: token);
    } finally {
      api.close();
    }
  }

  void refresh() => setState(() {
    data = _load();
    sessionList = _loadSessions();
  });

  Future<void> _openSession(SessionHistoryItem session) async {
    final token = await widget.auth.idToken();
    final api = SpeakUpApi(profileId: token == null ? widget.profile.id : null);
    try {
      final detail = await api.getSessionDetail(
        session.sessionId,
        idToken: token,
      );
      if (!mounted) return;
      final summary = detail.summary;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(scenarios[detail.scenario] ?? detail.scenario),
          content: SizedBox(
            width: 560,
            height: 540,
            child: ListView(
              children: [
                if (summary != null) ...[
                  Text(
                    'Fluency ${summary.fluencyScore}/100 · '
                    '${summary.averageWpm.toStringAsFixed(0)} WPM',
                  ),
                  Text(
                    '${summary.words} words · ${summary.totalFillerWords} fillers · '
                    '${summary.totalLongPauses} long pauses',
                  ),
                  for (final correction in summary.grammarUpgrades)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${correction.original} → ${correction.improved}',
                      ),
                      subtitle: Text(correction.reason),
                    ),
                  for (final tip in summary.coachingTips)
                    ListTile(contentPadding: EdgeInsets.zero, title: Text(tip)),
                  const Divider(),
                ],
                const Text(
                  'Transcript',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                for (final message in detail.messages)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(message.role == 'user' ? 'You' : 'SpeakUp'),
                    subtitle: Text(message.content),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open session: $error')),
        );
      }
    } finally {
      api.close();
    }
  }

  Future<void> practice(String scenario, {Map<String, dynamic>? plan}) async {
    final navigator = Navigator.of(context);
    final token = await widget.auth.idToken();
    await navigator.push(
      MaterialPageRoute(
        builder: (_) => PracticeScreen(
          plan: plan,
          idToken: token,
          account: account,
          initialScenario: scenario,
        ),
      ),
    );
    if (mounted) refresh();
  }

  Future<void> edit(Profile profile) async {
    final logout = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ProfileScreen(profile: profile, auth: widget.auth),
      ),
    );
    if (!mounted) return;
    if (logout == true) {
      widget.onLogout();
    } else if (logout == false) {
      refresh();
    }
  }

  late int tab = widget.initialDestination == AppDestination.profile
      ? 0
      : widget.initialDestination.index;
  static final labels = AppDestination.values.map((d) => d.label).toList();

  @override
  void initState() {
    super.initState();
    if (widget.initialDestination == AppDestination.profile) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          final (current, _, _) = await data;
          if (mounted && ModalRoute.of(context)?.isCurrent == true) {
            await edit(current);
          }
        } catch (_) {
          // The FutureBuilder displays the storage error and retry action.
        }
      });
    }
  }

  static const icons = [
    Icons.space_dashboard_outlined,
    Icons.mic_none_rounded,
    Icons.image_search_outlined,
    Icons.menu_book_outlined,
    Icons.volume_up_outlined,
    Icons.insights_rounded,
    Icons.person_outline,
  ];

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => FutureBuilder(
      future: data,
      builder: (context, snapshot) {
        final wide = box.maxWidth >= 820;
        final profile = snapshot.data?.$1 ?? widget.profile;
        Future<void> select(int i) async {
          final previous = tab;
          setState(() => tab = i);
          if (previous >= 2 && previous <= 4 && previous != i) refresh();
          if (i == 6) {
            await edit(profile);
            if (mounted) setState(() => tab = previous);
          }
        }

        final body = snapshot.hasError
            ? Center(
                child: TextButton(
                  onPressed: refresh,
                  child: const Text('Unable to load progress. Retry'),
                ),
              )
            : snapshot.connectionState != ConnectionState.done
            ? const Center(child: CircularProgressIndicator())
            : _content(
                profile,
                Progress(snapshot.data!.$2, DateTime.now(), snapshot.data!.$3),
                snapshot.data!.$3,
              );
        return Scaffold(
          appBar: AppBar(title: const SpeakUpBrand()),
          bottomNavigationBar: wide
              ? null
              : Material(
                  color: Colors.white,
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 8,
                        horizontal: 4,
                      ),
                      child: Row(
                        children: [
                          for (int i = 0; i < labels.length; i++)
                            Expanded(
                              flex: i == tab ? 2 : 1,
                              child: Tooltip(
                                message: labels[i],
                                child: Semantics(
                                  selected: i == tab,
                                  button: true,
                                  child: InkWell(
                                    onTap: () => select(i),
                                    borderRadius: BorderRadius.circular(18),
                                    child: AnimatedContainer(
                                      duration: const Duration(
                                        milliseconds: 160,
                                      ),
                                      height: 56,
                                      decoration: BoxDecoration(
                                        color: i == tab
                                            ? sky
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(18),
                                      ),
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Icon(icons[i], color: navy),
                                          if (i == tab)
                                            FittedBox(
                                              child: Text(
                                                labels[i],
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
          body: SafeArea(
            child: Row(
              children: [
                if (wide)
                  SingleChildScrollView(
                    child: IntrinsicHeight(
                      child: NavigationRail(
                        extended: true,
                        minExtendedWidth: 206,
                        selectedIndex: tab,
                        onDestinationSelected: select,
                        destinations: [
                          for (int i = 0; i < labels.length; i++)
                            NavigationRailDestination(
                              icon: Icon(icons[i]),
                              label: Text(labels[i]),
                            ),
                        ],
                      ),
                    ),
                  ),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: KeyedSubtree(key: ValueKey(tab), child: body),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );

  Widget _content(
    Profile profile,
    Progress progress,
    List<WordPractice> words,
  ) {
    final records = progress.records;
    final weekly = progress.week.fold(Duration.zero, (sum, d) => sum + d);
    final goal = profile.dailyMinutes * 7;
    final conversations = records
        .where((r) => r.mode == 'conversation')
        .toList();
    final learning = Learning(conversations, DateTime.now());
    final guide = learning.plan;
    final recommended = learning.scenario(profile.scenario);
    final pending = reviewWords(words);
    final attempts = words.where((e) => e.action == 'Recorded').length;
    final preferred = profile.scenario;
    final title = Theme.of(context).textTheme.headlineMedium
        ?.copyWith(fontWeight: FontWeight.bold);
    final weeklyPanel = _panel('Last 7 days', [
      Text('${_time(weekly)} spoken  ·  $goal min goal'),
      LinearProgressIndicator(
        value: (weekly.inSeconds / (goal * 60)).clamp(0, 1),
        color: teal,
        backgroundColor: beige,
        borderRadius: BorderRadius.circular(6),
      ),
      _WeekChart(progress.week),
    ]);
    final hero = Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: navy,
        borderRadius: BorderRadius.circular(22),
      ),
      child: DefaultTextStyle.merge(
        style: const TextStyle(color: Colors.white),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            const Text(
              'Overall fluency',
              style: TextStyle(color: sky, fontSize: 16),
            ),
            Text(
              '${progress.score ?? "—"} / 100',
              style: const TextStyle(fontSize: 36, fontWeight: FontWeight.bold),
            ),
            Text('${progress.streak} day streak  ·  ${progress.xp} XP'),
            if (progress.badges.isNotEmpty)
              Text(progress.badges.last, style: const TextStyle(color: sky)),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: sky,
                foregroundColor: navy,
              ),
              onPressed: () => practice(
                conversations.firstOrNull?.item.scenario ?? preferred,
                plan: conversations.firstOrNull?.focus == null ? null : guide,
              ),
              icon: const Icon(Icons.mic_none),
              label: const Text('Continue practicing'),
            ),
          ],
        ),
      ),
    );
    return Align(
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 940),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 18,
            children: [
              Text(
                tab == 0 ? 'Hi, ${profile.name}!' : labels[tab],
                style: title,
              ),
              if (tab == 0) ...[
                LayoutBuilder(
                  builder: (_, box) => box.maxWidth > 660
                      ? Row(
                          children: [
                            Expanded(child: hero),
                            const SizedBox(width: 18),
                            Expanded(child: weeklyPanel),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 16,
                          children: [hero, weeklyPanel],
                        ),
                ),
                _panel('Recommended practice', [
                  Text(
                    learning.areas.isEmpty && progress.tips.isNotEmpty
                        ? progress.tips.first
                        : exercises[learning.focus]!,
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const CircleAvatar(
                      child: Icon(Icons.forum_outlined),
                    ),
                    title: Text('AI-led · ${scenarios[recommended]}'),
                    trailing: const Icon(Icons.arrow_forward),
                    onTap: () => practice(recommended, plan: guide),
                  ),
                ]),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => practice('hr_screening'),
                    icon: const Icon(Icons.work_outline),
                    label: const Text('Mock interview'),
                  ),
                ),
              ],
              if (tab == 1) ...[
                _panel('AI-led conversation', [
                  const Text(
                    'Start with a spoken question tailored to your practice.',
                  ),
                  for (final scenario in scenarios.entries)
                    ListTile(
                      title: Text(scenario.value),
                      trailing: const Icon(Icons.graphic_eq),
                      onTap: () => practice(scenario.key, plan: guide),
                    ),
                ]),
                _panel('You lead', [
                  for (final scenario in scenarios.entries)
                    ListTile(
                      title: Text(scenario.value),
                      trailing: const Icon(Icons.arrow_forward),
                      onTap: () => practice(scenario.key),
                    ),
                ]),
              ],
              if (tab == 2) ScenarioPracticeScreen(account: account),
              if (tab == 3)
                ReadingPracticeScreen(
                  account: account,
                  initialSpeed: profile.readingSpeed,
                ),
              if (tab == 4)
                PronunciationScreen(
                  account: account,
                  history: words,
                  getIdToken: widget.auth.idToken,
                ),
              if (tab == 5) ...[
                _statsCards(progress),
                _goalProgress(progress, profile.dailyMinutes),
                _modeBreakdown(progress),
                _trends(progress),
                weeklyPanel,
                _panel('Speaking trends', [
                  Text('${progress.xp} XP · ${progress.streak} day streak'),
                  const Text(
                    '10 XP per conversation, 15 for guided practice and 3 per word recorded each day. Earn 5 extra XP for cutting a high filler rate in half.',
                  ),
                  if (records.length > 1)
                    Text(
                      'Latest fluency change: ${records.first.item.fluencyScore - records[1].item.fluencyScore} points',
                    ),
                  if (learning.areas.isEmpty)
                    Text(
                      records.isEmpty
                          ? 'Complete a conversation to track coaching priorities.'
                          : 'No current coaching priorities.',
                    ),
                  for (final w in learning.areas.values)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('${w.category} · ${w.status}'),
                      subtitle: Text(
                        '${w.frequency} sessions · review ${w.due.toString().split(" ").first}\n${w.examples.take(3).join(" · ")}',
                      ),
                    ),
                  if (learning.recurringOpenings.isNotEmpty)
                    Text(
                      'Frequent openings: ${learning.recurringOpenings.take(4).join(", ")}',
                    ),
                ]),
                _panel('Pronunciation', [
                  Text(
                    '${words.map((e) => e.word).toSet().length} words · $attempts recordings',
                  ),
                  if (pending.isNotEmpty)
                    Text('For review: ${pending.join(", ")}'),
                  TextButton(
                    onPressed: () => setState(() => tab = 4),
                    child: const Text('Practise a word'),
                  ),
                ]),
                _panel('Recent activity', [
                  if (records.isEmpty)
                    const Text('Your completed sessions will show up here.'),
                  for (final record in records.take(5))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        record.mode == 'reading'
                            ? Icons.menu_book_outlined
                            : record.mode == 'scenario'
                            ? Icons.image_search_outlined
                            : Icons.mic_none_rounded,
                      ),
                      title: Text(
                        record.mode == 'reading'
                            ? 'Reading practice'
                            : record.mode == 'scenario'
                            ? record.item.scenario.replaceAll('_', ' ')
                            : scenarios[record.item.scenario] ??
                                  record.item.scenario,
                      ),
                      subtitle: Text(
                        '${record.item.averageWpm.round()} WPM · '
                        '${record.item.lastActiveAt.toLocal().toString().split(".").first}',
                      ),
                      trailing: Text('${record.item.fluencyScore}/100'),
                      onTap: () => _showRecordCard(record),
                    ),
                ]),
                _panel('Session history', [
                  Text('${_time(progress.total)} spoken overall'),
                  FutureBuilder<List<SessionHistoryItem>>(
                    future: sessionList,
                    builder: (context, sessions) {
                      final known = records
                          .map((r) => r.item.sessionId)
                          .toSet();
                      final items =
                          (sessions.data ?? const <SessionHistoryItem>[]).where(
                            (item) => !known.contains(item.sessionId),
                          );
                      return Column(
                        children: [
                          if (sessions.connectionState != ConnectionState.done)
                            const LinearProgressIndicator()
                          else if (sessions.hasError)
                            TextButton(
                              onPressed: () => setState(() {
                                sessionList = _loadSessions();
                              }),
                              child: const Text(
                                'Session history unavailable. Retry.',
                              ),
                            )
                          else if (items.isEmpty && records.isEmpty)
                            const Text(
                              'Your completed sessions will show up here.',
                            ),
                          for (final r in records)
                            ExpansionTile(
                              leading: CircleAvatar(
                                backgroundColor: r.mode == 'reading'
                                    ? sky
                                    : beige,
                                child: Icon(
                                  r.mode == 'reading'
                                      ? Icons.menu_book_outlined
                                      : r.mode == 'scenario'
                                      ? Icons.image_search_outlined
                                      : Icons.mic_none_rounded,
                                ),
                              ),
                              title: Text(
                                r.mode == 'reading'
                                    ? 'Reading practice'
                                    : r.mode == 'scenario'
                                    ? r.item.scenario.replaceAll('_', ' ')
                                    : scenarios[r.item.scenario] ??
                                          r.item.scenario,
                              ),
                              subtitle: Text(
                                '${r.item.lastActiveAt.toLocal().toString().split(".").first} · ${r.item.averageWpm.round()} WPM',
                              ),
                              trailing: Text('${r.item.fluencyScore}/100'),
                              children: [
                                if (r.words > 0)
                                  Text(
                                    '${r.words} words · ${r.rate.toStringAsFixed(1)} fillers per 100 words · ${r.pauses} long pauses',
                                  ),
                                for (final key in ['fillers', 'repeats'])
                                  for (final e in r.counts(key).entries)
                                    Text('$key · ${e.key} × ${e.value}'),
                                for (final t in r.tips)
                                  ListTile(title: Text(t)),
                                if (r.mode == 'conversation')
                                  TextButton(
                                    onPressed: () => _openSession(r.item),
                                    child: const Text('View transcript'),
                                  )
                                else
                                  TextButton(
                                    onPressed: () => _showRecordCard(r),
                                    child: const Text('View scorecard'),
                                  ),
                              ],
                            ),
                          for (final item in items)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                scenarios[item.scenario] ?? item.scenario,
                              ),
                              subtitle: Text(
                                '${item.lastActiveAt.toLocal().toString().split(".").first} · '
                                '${item.turnCount} turns · ${item.averageWpm.round()} WPM',
                              ),
                              trailing: Text('${item.fluencyScore}/100'),
                              onTap: () => _openSession(item),
                            ),
                        ],
                      );
                    },
                  ),
                ]),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _statsCards(Progress progress) {
    final totalMinutes = progress.total.inMinutes;
    final accuracy = progress.score;
    final items = [
      (
        '${progress.streak}',
        'day streak',
        Icons.local_fire_department_outlined,
      ),
      ('$totalMinutes', 'practice min', Icons.timer_outlined),
      ('${progress.averageWpm.round()}', 'average WPM', Icons.speed_rounded),
      (
        accuracy == null ? '—' : '$accuracy%',
        'average score',
        Icons.insights_outlined,
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final columns = box.maxWidth >= 680 ? 4 : 2;
        final width = (box.maxWidth - 12 * (columns - 1)) / columns;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final item in items)
              SizedBox(
                width: width,
                child: _panel(item.$2, [
                  Row(
                    children: [
                      Icon(item.$3, color: teal),
                      const SizedBox(width: 8),
                      Text(
                        item.$1,
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ]),
              ),
          ],
        );
      },
    );
  }

  Future<void> _showRecordCard(
    PracticeRecord record,
  ) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Text(
              record.mode == 'reading'
                  ? 'Reading scorecard'
                  : 'Practice scorecard',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text(
              '${record.item.fluencyScore}/100 · '
              '${record.item.averageWpm.round()} WPM',
            ),
            if (record.mode == 'reading')
              Text(
                '${(record.metrics['accuracy_percent'] as num?)?.round() ?? 0}% reading accuracy',
              ),
            for (final tip in record.tips) Text(tip),
          ],
        ),
      ),
    ),
  );

  Widget _goalProgress(Progress progress, int dailyGoal) {
    final fraction = dailyGoal == 0
        ? 0.0
        : (progress.dailyDuration.inSeconds / (dailyGoal * 60))
              .clamp(0, 1)
              .toDouble();
    return _panel('Today’s goal', [
      Row(
        children: [
          SizedBox(
            width: 84,
            height: 84,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CircularProgressIndicator(
                  value: fraction,
                  strokeWidth: 9,
                  color: teal,
                  backgroundColor: sky,
                ),
                Text('${(fraction * 100).round()}%'),
              ],
            ),
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Text(
              '${_time(progress.dailyDuration)} of $dailyGoal minutes today',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        ],
      ),
    ]);
  }

  Widget _modeBreakdown(Progress progress) {
    const modes = {
      'conversation': ('Casual / AI Chat', Icons.forum_outlined, teal),
      'scenario': ('Scenarios / Pictures', Icons.image_search_outlined, navy),
      'reading': ('Reading Practice', Icons.menu_book_outlined, sky),
    };
    final total = modes.keys.fold<int>(
      0,
      (sum, mode) => sum + (progress.modeSessions[mode] ?? 0),
    );
    return _panel('Practice breakdown', [
      if (total == 0)
        const Text('Complete a practice session to see your mode breakdown.')
      else
        Row(
          children: [
            SizedBox(
              width: 128,
              height: 128,
              child: CustomPaint(
                painter: _DonutPainter([
                  for (final mode in modes.keys)
                    progress.modeSessions[mode] ?? 0,
                ]),
                child: Center(
                  child: Text('$total\nsessions', textAlign: TextAlign.center),
                ),
              ),
            ),
            const SizedBox(width: 18),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final entry in modes.entries)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        children: [
                          Icon(entry.value.$2, size: 18, color: entry.value.$3),
                          const SizedBox(width: 8),
                          Expanded(child: Text(entry.value.$1)),
                          Text('${progress.modeSessions[entry.key] ?? 0}'),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
    ]);
  }

  Widget _trends(Progress progress) => _panel('Last 7 days', [
    const Text('Speaking pace (WPM)'),
    SizedBox(height: 110, child: _TrendBars(progress.trendWpm, color: teal)),
    const Text('Filler words per day'),
    SizedBox(
      height: 75,
      child: _TrendBars([
        for (final value in progress.fillerTrend) value.toDouble(),
      ], color: const Color(0xFFB97456)),
    ),
    const Text('Reading accuracy'),
    SizedBox(
      height: 75,
      child: _TrendBars(progress.readingAccuracyTrend, color: navy),
    ),
    if (progress.records.isEmpty)
      const Text('Your practice trends will appear after your first session.'),
  ]);

  Widget _panel(String label, List<Widget> children) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      boxShadow: const [
        BoxShadow(
          color: Color(0x082F4156),
          blurRadius: 14,
          offset: Offset(0, 4),
        ),
      ],
      border: Border.all(color: const Color(0xFFE2E9EF)),
    ),
    child: Material(
      color: Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Text(
            label,
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          ...children,
        ],
      ),
    ),
  );
}

class _WeekChart extends StatelessWidget {
  const _WeekChart(this.week);
  final List<Duration> week;
  @override
  Widget build(BuildContext context) {
    final peak = week.map((d) => d.inMilliseconds).fold<int>(1, max);
    final today = DateTime.now().weekday;
    final colors = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (int i = 0; i < 7; i++)
          Expanded(
            child: Tooltip(
              message: _time(week[i]),
              child: Column(
                children: [
                  SizedBox(
                    height: 86,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Container(
                        width: 18,
                        height: 4 + 82 * week[i].inMilliseconds / peak,
                        decoration: BoxDecoration(
                          color: week[i] == Duration.zero
                              ? colors.surfaceContainerHighest
                              : colors.primary,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    const [
                      'Mo',
                      'Tu',
                      'We',
                      'Th',
                      'Fr',
                      'Sa',
                      'Su',
                    ][(today + i) % 7],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _DonutPainter extends CustomPainter {
  const _DonutPainter(this.values);
  final List<int> values;
  static const colors = [teal, navy, sky];

  @override
  void paint(Canvas canvas, Size size) {
    final total = values.fold<int>(0, (sum, value) => sum + value);
    final bounds = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: size.shortestSide / 2 - 12,
    );
    final brush = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 20;
    if (total == 0) {
      canvas.drawArc(
        bounds,
        0,
        2 * pi,
        false,
        brush..color = const Color(0xFFE2E9EF),
      );
      return;
    }
    var start = -pi / 2;
    for (var index = 0; index < values.length; index++) {
      final sweep = 2 * pi * values[index] / total;
      canvas.drawArc(
        bounds,
        start,
        sweep,
        false,
        brush..color = colors[index % colors.length],
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter oldDelegate) =>
      oldDelegate.values.toString() != values.toString();
}

class _TrendBars extends StatelessWidget {
  const _TrendBars(this.values, {required this.color});
  final List<double> values;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final peak = values.fold<double>(
      1,
      (current, value) => value > current ? value : current,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final value in values)
          Expanded(
            child: Tooltip(
              message: value.toStringAsFixed(0),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Container(
                    height: value == 0 ? 3 : 8 + 68 * value / peak,
                    decoration: BoxDecoration(
                      color: value == 0 ? const Color(0xFFE2E9EF) : color,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
