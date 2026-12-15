import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../models/account.dart';
import '../models/learning.dart';
import '../services/account_store.dart';
import '../services/auth_service.dart';
import 'practice_screen.dart';
import 'pronunciation_screen.dart';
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
  late final account = AccountStore(widget.profile.id);
  late Future<(Profile, List<PracticeRecord>, List<WordPractice>)> data =
      _load();
  Future<(Profile, List<PracticeRecord>, List<WordPractice>)> _load() async =>
      (await account.profile(), await account.history(), await account.words());
  void refresh() => setState(() {
    data = _load();
  });

  Future<void> practice(String scenario, {Map<String, dynamic>? plan}) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PracticeScreen(
          plan: plan,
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
          if (previous == 2 && i != 2) refresh();
          if (i == 4) {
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
    final learning = Learning(records, DateTime.now());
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
                records.firstOrNull?.item.scenario ?? preferred,
                plan: records.firstOrNull?.focus == null ? null : guide,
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
              if (tab == 2)
                PronunciationScreen(account: account, history: words),
              if (tab == 3) ...[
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
                    onPressed: () => setState(() => tab = 2),
                    child: const Text('Practise a word'),
                  ),
                ]),
                _panel('Session history', [
                  Text('${_time(progress.total)} spoken overall'),
                  if (records.isEmpty)
                    const Text('Your completed sessions will show up here.'),
                  for (final r in records)
                    ExpansionTile(
                      title: Text(
                        scenarios[r.item.scenario] ?? r.item.scenario,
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
                        for (final t in r.tips) ListTile(title: Text(t)),
                      ],
                    ),
                ]),
              ],
            ],
          ),
        ),
      ),
    );
  }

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
