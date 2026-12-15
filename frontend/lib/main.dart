import 'package:material_ui/material_ui.dart';

import 'models/account.dart';
import 'screens/account_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/home_screen.dart';
import 'services/auth_service.dart';

void main() => runApp(const SpeakUpApp());

class SpeakUpApp extends StatefulWidget {
  const SpeakUpApp({super.key, this.auth = const LocalAuth()});
  final AuthService auth;
  @override
  State<SpeakUpApp> createState() => _SpeakUpAppState();
}

class _SpeakUpAppState extends State<SpeakUpApp> {
  late Future<Profile?> session = widget.auth.restore();

  void updateSession(Future<Profile?> next) {
    setState(() {
      session = next;
    });
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'SpeakUp',
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: HomeScreen.primaryPurple,
        primary: const Color(0xFF6244C3),
      ),
      scaffoldBackgroundColor: HomeScreen.background,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 52),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
    ),
    home: FutureBuilder<Profile?>(
      future: session,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError) {
          return Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Could not restore your local profile.'),
                  TextButton(
                    onPressed: () => updateSession(widget.auth.restore()),
                    child: const Text('Retry'),
                  ),
                  TextButton(
                    onPressed: () => updateSession(
                      widget.auth.logout().then<Profile?>((_) => null),
                    ),
                    child: const Text('Log out'),
                  ),
                ],
              ),
            ),
          );
        }
        final profile = snapshot.data;
        if (profile != null) {
          return DashboardScreen(
            key: ValueKey(profile.id),
            profile: profile,
            auth: widget.auth,
            onLogout: () => updateSession(Future.value(null)),
          );
        }
        return HomeScreen(
          onStart: (register) async {
            final user = await Navigator.of(context).push<Profile>(
              MaterialPageRoute(
                builder: (_) =>
                    AccountScreen(auth: widget.auth, register: register),
              ),
            );
            if (user != null && mounted) {
              updateSession(Future.value(user));
            }
          },
        );
      },
    ),
  );
}
