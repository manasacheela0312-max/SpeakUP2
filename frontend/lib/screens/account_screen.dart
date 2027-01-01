import 'package:material_ui/material_ui.dart';

import '../widgets/brand.dart';

import '../services/auth_service.dart';

class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key, required this.auth, required this.register});
  final AuthService auth;
  final bool register;
  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController(),
      email = TextEditingController(),
      password = TextEditingController();
  late bool register = widget.register;
  bool busy = false, hidden = true;
  String? error;

  @override
  void dispose() {
    name.dispose();
    email.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy || !form.currentState!.validate()) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final profile = register
          ? await widget.auth.register(name.text, email.text, password.text)
          : await widget.auth.login(email.text, password.text);
      if (mounted) Navigator.pop(context, profile);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e is AuthError
              ? e.message
              : e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final action = register ? 'Create account' : 'Log in';
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: SpeakUpBrand(enabled: !busy)),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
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
                        spacing: 16,
                        children: [
                          Text(
                            register ? 'Let’s get started' : 'Welcome back',
                            style: Theme.of(context).textTheme.headlineMedium,
                          ),
                          const Text(
                            'Sign in securely to save your learning progress and practice sessions.',
                          ),
                          if (register)
                            TextFormField(
                              controller: name,
                              enabled: !busy,
                              textCapitalization: TextCapitalization.words,
                              decoration: const InputDecoration(
                                labelText: 'Name',
                              ),
                              validator: validateName,
                            ),
                          TextFormField(
                            controller: email,
                            enabled: !busy,
                            keyboardType: TextInputType.emailAddress,
                            autocorrect: false,
                            decoration: const InputDecoration(
                              labelText: 'Email',
                            ),
                            validator: (v) =>
                                RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
                                    .hasMatch(v!.trim())
                                ? null
                                : 'Enter a valid email.',
                          ),
                          TextFormField(
                            controller: password,
                            enabled: !busy,
                            obscureText: hidden,
                            enableSuggestions: false,
                            autocorrect: false,
                            onFieldSubmitted: (_) => submit(),
                            decoration: InputDecoration(
                              labelText: 'Password',
                              helperText: register
                                  ? 'At least 8 characters'
                                  : null,
                              suffixIcon: IconButton(
                                tooltip: hidden
                                    ? 'Show password'
                                    : 'Hide password',
                                onPressed: () =>
                                    setState(() => hidden = !hidden),
                                icon: Icon(
                                  hidden
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                ),
                              ),
                            ),
                            validator: (v) => v!.isEmpty
                                ? 'Enter your password.'
                                : register && v.trim().length < 8
                                ? 'Use at least 8 characters.'
                                : null,
                          ),
                          if (error != null)
                            Text(
                              error!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          FilledButton(
                            onPressed: busy ? null : submit,
                            child: busy
                                ? const SizedBox.square(
                                    dimension: 20,
                                    child: CircularProgressIndicator(),
                                  )
                                : Text(action),
                          ),
                          OutlinedButton.icon(
                            onPressed: busy
                                ? null
                                : () async {
                                    final navigator = Navigator.of(context);
                                    setState(() {
                                      busy = true;
                                      error = null;
                                    });
                                    try {
                                      final profile = await widget.auth
                                          .signInWithGoogle();
                                      if (!mounted) return;
                                      navigator.pop(profile);
                                    } catch (e) {
                                      if (mounted) {
                                        setState(() {
                                          busy = false;
                                          error = e is AuthError
                                              ? e.message
                                              : e.toString();
                                        });
                                      }
                                    }
                                  },
                            icon: const Icon(Icons.account_circle_outlined),
                            label: const Text('Continue with Google'),
                          ),
                          TextButton(
                            onPressed: busy
                                ? null
                                : () {
                                    form.currentState!.reset();
                                    password.clear();
                                    setState(() {
                                      register = !register;
                                      error = null;
                                      hidden = true;
                                    });
                                  },
                            child: Text(
                              register
                                  ? 'Already registered? Log in'
                                  : 'Create account',
                            ),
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

String? validateName(String? value) =>
    value!.trim().isEmpty ? 'Enter your name.' : null;
