import 'package:material_ui/material_ui.dart';

import '../models/account.dart';
import '../services/account_store.dart';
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
  final form = GlobalKey<FormState>();
  late String name = widget.profile.name, scenario = widget.profile.scenario;
  late int minutes = widget.profile.dailyMinutes;
  bool busy = false;
  String? error;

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
        appBar: AppBar(title: const Text('Profile')),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Form(
                  key: form,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 18,
                    children: [
                      Text('Edit profile', style: style),
                      Text(widget.profile.email),
                      TextFormField(
                        initialValue: name,
                        enabled: !busy,
                        validator: validateName,
                        onChanged: (v) => name = v,
                        decoration: const InputDecoration(labelText: 'Name'),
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
    );
  }
}
