import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';

import 'firebase_options.dart';
import 'models/account.dart';
import 'screens/account_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/home_screen.dart';
import 'services/auth_service.dart';
import 'widgets/brand.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  runApp(SpeakUpApp(auth: FirebaseAuthService()));
}

class SpeakUpApp extends StatefulWidget {
  const SpeakUpApp({super.key, this.auth = const LocalAuth()});
  final AuthService auth;
  @override
  State<SpeakUpApp> createState() => _SpeakUpAppState();
}

class _SpeakUpAppState extends State<SpeakUpApp> {
  late Future<Profile?> session;
  StreamSubscription<Profile?>? authSubscription;

  final navigator = GlobalKey<NavigatorState>();
  final messenger = GlobalKey<ScaffoldMessengerState>();
  final landingScroll = ScrollController(keepScrollOffset: false);
  bool landing = false;
  AppDestination destination = AppDestination.dashboard;

  @override
  void initState() {
    super.initState();
    session = widget.auth.restore();
    authSubscription = widget.auth.profileChanges.listen(
      (profile) => updateSession(Future.value(profile)),
      onError: (Object error) => updateSession(Future.error(error)),
    );
  }

  @override
  void dispose() {
    authSubscription?.cancel();
    landingScroll.dispose();
    super.dispose();
  }

  void goHome() {
    messenger.currentState?.removeCurrentSnackBar();
    navigator.currentState?.popUntil((route) => route.isFirst);
    setState(() => landing = true);
    if (landingScroll.hasClients) {
      landingScroll.animateTo(
        0,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void updateSession(Future<Profile?> next) {
    setState(() {
      session = next;
    });
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: navigator,
    scaffoldMessengerKey: messenger,
    builder: (_, child) => HomeNavigation(open: goHome, child: child!),
    debugShowCheckedModeBanner: false,
    title: 'SpeakUp',
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: teal,
        primary: navy,
        secondary: teal,
        primaryContainer: sky,
        secondaryContainer: sky,
        surface: Colors.white,
        onSurface: navy,
        outlineVariant: sky,
      ),
      scaffoldBackgroundColor: const Color(0xFFF6F8FA),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.white,
        foregroundColor: navy,
        centerTitle: false,
      ),
      navigationBarTheme: const NavigationBarThemeData(
        backgroundColor: Colors.white,
        indicatorColor: sky,
      ),
      navigationRailTheme: const NavigationRailThemeData(
        backgroundColor: Colors.white,
        indicatorColor: sky,
      ),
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
        Future<void> open(
          AppDestination target, {
          bool register = false,
        }) async {
          Profile? user = profile;
          if (user == null) {
            user = await Navigator.of(context).push<Profile>(
              MaterialPageRoute(
                builder: (_) =>
                    AccountScreen(auth: widget.auth, register: register),
              ),
            );
            if (user == null || !mounted) return;
          }
          setState(() {
            destination = target;
            landing = false;
            if (profile == null) session = Future.value(user);
          });
        }

        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 240),
          child: profile == null || landing
              ? HomeScreen(
                  controller: landingScroll,
                  signedIn: profile != null,
                  onOpen: open,
                )
              : DashboardScreen(
                  key: ValueKey(profile.id),
                  profile: profile,
                  initialDestination: destination,
                  auth: widget.auth,
                  onLogout: () => updateSession(Future.value(null)),
                ),
        );
      },
    ),
  );
}
