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
  Future<String> _stats() async {
    final account = AccountStore(widget.profile.id);
    final words = await account.words();
    final p = Progress(await account.history(), DateTime.now(), words);
    return '${p.xp} XP · ${p.streak} day streak · ${words.map((e) => e.word).toSet().length} words\n${p.badges.join(" · ")}';
  }

  final form = GlobalKey<FormState>();
  late String name = widget.profile.name, scenario = widget.profile.scenario;
  late int minutes = widget.profile.dailyMinutes;
  bool busy = false;
  String? error;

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
      await api.deletePractice();
      await AccountStore(widget.profile.id).clearPractice();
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
        await AccountStore(p.id).save(
          Profile(
            p.id,
            name.trim(),
            p.email,
            scenario: scenario,
            dailyMinutes: minutes,
          ),
        );
      }
      if (mounted) Navigator.pop(context, logout);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'Could not update local storage. Try again.';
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
                          FutureBuilder(
                            future: stats,
                            builder: (_, s) => Text(
                              s.data ??
                                  (s.hasError
                                      ? 'Progress unavailable'
                                      : 'Loading progress…'),
                            ),
                          ),
                          TextFormField(
                            initialValue: name,
                            enabled: !busy,
                            validator: validateName,
                            onChanged: (v) => name = v,
                            decoration: const InputDecoration(
                              labelText: 'Name',
                            ),
                          ),
                          Text('Learning preferences', style: style),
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
                            onChanged: busy ? null : (v) => scenario = v!,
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
                            onChanged: busy ? null : (v) => minutes = v!,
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
