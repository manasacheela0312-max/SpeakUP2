import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../models/account.dart';
import '../services/account_store.dart';
import '../services/auth_service.dart';
import 'practice_screen.dart';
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
  });
  final Profile profile;
  final AuthService auth;
  final VoidCallback onLogout;
  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  late final account = AccountStore(widget.profile.id);
  late Future<(Profile, List<PracticeRecord>)> data = _load();
  Future<(Profile, List<PracticeRecord>)> _load() async =>
      (await account.profile(), await account.history());
  void refresh() => setState(() {
    data = _load();
  });

  Future<void> practice(String scenario) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            PracticeScreen(account: account, initialScenario: scenario),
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

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: data,
    builder: (context, snapshot) {
      final profile = snapshot.data?.$1 ?? widget.profile;
      return Scaffold(
        appBar: AppBar(
          title: const Row(
            children: [
              Icon(Icons.graphic_eq_rounded, color: Color(0xFF7656D6)),
              SizedBox(width: 8),
              Text('SpeakUp'),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Profile',
              onPressed: () => edit(profile),
              icon: const Icon(Icons.account_circle_outlined, size: 30),
            ),
            const SizedBox(width: 12),
          ],
        ),
        body: SafeArea(
          child: snapshot.hasError
              ? Center(
                  child: TextButton(
                    onPressed: refresh,
                    child: const Text('Unable to load progress. Retry'),
                  ),
                )
              : snapshot.connectionState != ConnectionState.done
              ? const Center(child: CircularProgressIndicator())
              : _content(profile, Progress(snapshot.data!.$2, DateTime.now())),
        ),
      );
    },
  );

  Widget _content(Profile profile, Progress progress) {
    final style = Theme.of(context).textTheme;
    final records = progress.records;
    final preferred = profile.scenario;
    return Align(
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              Text(
                'Hi, ${profile.name}!',
                style: style.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              Container(
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  gradient: const LinearGradient(
                    colors: [Color(0xFF8061DF), Color(0xFF6244C3)],
                  ),
                ),
                child: DefaultTextStyle(
                  style: const TextStyle(color: Colors.white),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 12,
                    children: [
                      const Text('Overall speaking score'),
                      Text(
                        progress.score == null
                            ? '— / 100'
                            : '${progress.score} / 100',
                        style: const TextStyle(
                          fontSize: 36,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const Text('Average fluency across completed sessions'),
                      const Divider(color: Colors.white38),
                      Wrap(
                        spacing: 28,
                        runSpacing: 12,
                        children: [
                          _metric('Sessions', '${records.length}'),
                          _metric('Speaking time', _time(progress.total)),
                          _metric('Current streak', '${progress.streak}d'),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              FilledButton.icon(
                onPressed: () => practice(preferred),
                icon: const Icon(Icons.mic_rounded),
                label: Text('Start Practicing · ${scenarios[preferred]}'),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final s in scenarios.entries)
                    ActionChip(
                      avatar: Icon(
                        s.key == 'hr_screening'
                            ? Icons.work_outline
                            : Icons.chat_bubble_outline,
                        size: 18,
                      ),
                      label: Text(
                        s.key == 'hr_screening' ? 'Mock interview' : s.value,
                      ),
                      onPressed: () => practice(s.key),
                    ),
                ],
              ),
              _panel('Weekly progress', [
                Text(
                  'Today · ${_time(progress.week.last)} of ${profile.dailyMinutes} min',
                ),
                LinearProgressIndicator(
                  value: min(
                    1,
                    progress.week.last.inSeconds / (profile.dailyMinutes * 60),
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                _WeekChart(progress.week),
              ]),
              _panel('Recent sessions', [
                if (records.isEmpty)
                  const Text(
                    'End a practice session and view your scorecard to see your progress here.',
                  ),
                for (final r in records.take(3))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const CircleAvatar(child: Icon(Icons.mic_none)),
                    title: Text(scenarios[r.item.scenario] ?? r.item.scenario),
                    subtitle: Text(
                      '${MaterialLocalizations.of(context).formatShortDate(r.item.lastActiveAt.toLocal())} · ${_time(r.duration)}',
                    ),
                    trailing: Text(
                      '${r.item.fluencyScore}/100',
                      style: style.titleMedium,
                    ),
                  ),
              ]),
              _panel('Areas to improve', [
                if (progress.tips.isEmpty)
                  const Text(
                    'Coaching tips will appear here when your scorecard includes feedback.',
                  ),
                for (final tip in progress.tips)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.auto_awesome_outlined,
                        color: Theme.of(context).colorScheme.primary,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: Text(tip)),
                    ],
                  ),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  Widget _metric(String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        value,
        style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
      ),
      Text(label),
    ],
  );
  Widget _panel(String label, List<Widget> children) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: const Color(0xFFECE8F7)),
    ),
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
