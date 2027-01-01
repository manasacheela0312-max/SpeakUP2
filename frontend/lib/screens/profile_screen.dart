import 'package:material_ui/material_ui.dart';

import '../widgets/brand.dart';

import '../models/account.dart';
import '../services/account_store.dart';
import '../services/speakup_api.dart';
import '../services/auth_service.dart';
import 'account_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, required this.profile, required this.auth});
  final Profile profile;
  final AuthService auth;
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late final stats = _stats();
  Future<Progress> _stats() async {
    final account = AccountStore(widget.profile.id);
    final words = await account.words();
    return Progress(await account.history(), DateTime.now(), words);
  }

  final form = GlobalKey<FormState>();
  late String name = widget.profile.name, scenario = widget.profile.scenario;
  late int minutes = widget.profile.dailyMinutes;
  late String avatarColor = widget.profile.avatarColor;
  late String nativeLanguage = widget.profile.nativeLanguage;
  late double readingSpeed = widget.profile.readingSpeed;
  late bool audioHints = widget.profile.audioHints;
  late bool streakEnabled = widget.profile.streakEnabled;
  bool busy = false;
  String? error;

  static const avatarColors = {
    'navy': navy,
    'teal': teal,
    'sky': sky,
    'beige': beige,
  };
  static const languages = [
    'English',
    'Hindi',
    'Telugu',
    'Tamil',
    'Kannada',
    'Other',
  ];

  String get initials {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty);
    final words = parts.toList();
    if (words.isEmpty) return '?';
    return words.take(2).map((part) => part[0].toUpperCase()).join();
  }

  Future<void> clearPractice() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete practice data?'),
        content: const Text(
          'This permanently removes your server conversations and local scorecards, word history, badges and progress. Your sign-in and preferences stay on this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() {
      busy = true;
      error = null;
    });
    final api = SpeakUpApi(profileId: widget.profile.id);
    try {
      await api.deletePractice(idToken: await widget.auth.idToken());
      await AccountStore(widget.profile.id).clearPractice();
      if (widget.auth is FirebaseAuthService) {
        await (widget.auth as FirebaseAuthService)
            .storeFor(widget.profile.id)
            .synchronize();
      }
      if (mounted) Navigator.pop(context, false);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'Could not confirm full deletion. Please retry.';
        });
      }
    } finally {
      api.close();
    }
  }

  Future<void> finish({bool logout = false}) async {
    if (busy || (!logout && !form.currentState!.validate())) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (logout) {
        await widget.auth.logout();
      } else {
        final p = widget.profile;
        final updated = Profile(
          p.id,
          name.trim(),
          p.email,
          scenario: scenario,
          dailyMinutes: minutes,
          avatarColor: avatarColor,
          nativeLanguage: nativeLanguage,
          readingSpeed: readingSpeed,
          audioHints: audioHints,
          streakEnabled: streakEnabled,
        );
        if (widget.auth is FirebaseAuthService) {
          await (widget.auth as FirebaseAuthService).savePreferences(updated);
        } else {
          await AccountStore(p.id).save(updated);
        }
      }
      if (mounted) Navigator.pop(context, logout);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'Could not update your profile. Try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.titleLarge;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: SpeakUpBrand(enabled: !busy)),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Card(
                  elevation: 1,
                  shadowColor: Colors.black12,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Form(
                      key: form,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 18,
                        children: [
                          Text('Edit profile', style: style),
                          Text(widget.profile.email),
                          FutureBuilder<Progress>(
                            future: stats,
                            builder: (_, s) {
                              if (s.hasError) {
                                return const Text('Progress unavailable');
                              }
                              final progress = s.data;
                              if (progress == null) {
                                return const LinearProgressIndicator();
                              }
                              final fraction =
                                  (progress.dailyDuration.inSeconds /
                                          (minutes * 60))
                                      .clamp(0, 1)
                                      .toDouble();
                              return Row(
                                children: [
                                  SizedBox(
                                    width: 76,
                                    height: 76,
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        CircularProgressIndicator(
                                          value: fraction,
                                          strokeWidth: 4,
                                          color: teal,
                                          backgroundColor: sky,
                                        ),
                                        CircleAvatar(
                                          radius: 29,
                                          backgroundColor:
                                              avatarColors[avatarColor] ?? sky,
                                          child: Text(
                                            initials,
                                            style: const TextStyle(
                                              color: navy,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${progress.xp} XP · ${progress.streak} day streak',
                                        ),
                                        Text(
                                          '${progress.dailyDuration.inMinutes} of $minutes daily minutes',
                                        ),
                                        Text(
                                          '${(fraction * 100).round()}% complete',
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                          TextFormField(
                            initialValue: name,
                            enabled: !busy,
                            validator: validateName,
                            onChanged: (v) => setState(() => name = v),
                            decoration: const InputDecoration(
                              labelText: 'Name',
                            ),
                          ),
                          Text('Learning preferences', style: style),
                          Text(
                            'Initials avatar',
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                          Wrap(
                            spacing: 8,
                            children: [
                              for (final entry in avatarColors.entries)
                                ChoiceChip(
                                  label: CircleAvatar(
                                    radius: 11,
                                    backgroundColor: entry.value,
                                    child: Text(
                                      initials,
                                      style: const TextStyle(
                                        fontSize: 8,
                                        color: navy,
                                      ),
                                    ),
                                  ),
                                  selected: avatarColor == entry.key,
                                  onSelected: busy
                                      ? null
                                      : (_) => setState(
                                          () => avatarColor = entry.key,
                                        ),
                                ),
                            ],
                          ),
                          DropdownButtonFormField<String>(
                            initialValue: scenario,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Preferred scenario',
                            ),
                            items: [
                              for (final s in scenarios.entries)
                                DropdownMenuItem(
                                  value: s.key,
                                  child: Text(s.value),
                                ),
                            ],
                            onChanged: busy
                                ? null
                                : (v) => setState(() => scenario = v!),
                          ),
                          DropdownButtonFormField<int>(
                            initialValue: minutes,
                            decoration: const InputDecoration(
                              labelText: 'Daily speaking goal',
                            ),
                            items: [
                              for (final m in [5, 10, 15, 20, 30])
                                DropdownMenuItem(
                                  value: m,
                                  child: Text('$m minutes'),
                                ),
                            ],
                            onChanged: busy
                                ? null
                                : (v) => setState(() => minutes = v!),
                          ),
                          DropdownButtonFormField<String>(
                            initialValue: languages.contains(nativeLanguage)
                                ? nativeLanguage
                                : 'Other',
                            decoration: const InputDecoration(
                              labelText: 'Native language',
                            ),
                            items: [
                              for (final language in languages)
                                DropdownMenuItem(
                                  value: language,
                                  child: Text(language),
                                ),
                            ],
                            onChanged: busy
                                ? null
                                : (value) => setState(
                                    () => nativeLanguage = value ?? 'English',
                                  ),
                          ),
                          DropdownButtonFormField<double>(
                            initialValue: readingSpeed,
                            decoration: const InputDecoration(
                              labelText: 'Default reading guide speed',
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: 0.75,
                                child: Text('0.75x'),
                              ),
                              DropdownMenuItem(value: 1, child: Text('1x')),
                              DropdownMenuItem(
                                value: 1.25,
                                child: Text('1.25x'),
                              ),
                              DropdownMenuItem(value: 1.5, child: Text('1.5x')),
                            ],
                            onChanged: busy
                                ? null
                                : (value) =>
                                      setState(() => readingSpeed = value ?? 1),
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Sound and microphone hints'),
                            value: audioHints,
                            onChanged: busy
                                ? null
                                : (value) => setState(() => audioHints = value),
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Track my practice streak'),
                            value: streakEnabled,
                            onChanged: busy
                                ? null
                                : (value) =>
                                      setState(() => streakEnabled = value),
                          ),
                          if (error != null)
                            Text(
                              error!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          if (busy) const LinearProgressIndicator(),
                          FilledButton(
                            onPressed: busy ? null : () => finish(),
                            child: const Text('Save changes'),
                          ),
                          TextButton(
                            onPressed: busy ? null : clearPractice,
                            child: const Text('Delete practice data'),
                          ),
                          TextButton.icon(
                            icon: const Icon(Icons.logout),
                            onPressed: busy ? null : () => finish(logout: true),
                            label: const Text('Log out'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
