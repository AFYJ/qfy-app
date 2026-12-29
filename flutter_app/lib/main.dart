import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'data.dart';
import 'auth.dart';
import 'call.dart';
import 'home.dart';
import 'live.dart';
import 'notify.dart';
import 'push.dart';
import 'session.dart';

const ink = Color(0xFF1A0610);
const pink = Color(0xFFF50263);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(
    url: 'https://dlmvzwiovbuiirhbhalo.supabase.co',
    publishableKey: 'sb_publishable_A_pDOPhVmfvNl5oPijasPw_lfE0LG2v',
  );
  runApp(const QfyApp());
}

ThemeData theme(Brightness b) => ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: pink, brightness: b).copyWith(primary: pink, onPrimary: Colors.white),
      scaffoldBackgroundColor: b == Brightness.light ? Colors.white : ink,
      appBarTheme: AppBarTheme(backgroundColor: b == Brightness.light ? Colors.white : ink, surfaceTintColor: Colors.transparent, scrolledUnderElevation: 0),
      navigationBarTheme: NavigationBarThemeData(height: 58, backgroundColor: b == Brightness.light ? Colors.white : ink, indicatorColor: Colors.transparent),
      bottomSheetTheme: BottomSheetThemeData(backgroundColor: b == Brightness.light ? Colors.white : const Color(0xFF2A0C1B)),
    );

class QfyApp extends StatelessWidget {
  const QfyApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Take time',
        navigatorKey: appNavigator,
        debugShowCheckedModeBanner: false,
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: theme(Brightness.light),
        darkTheme: theme(Brightness.dark),
        home: const Gate(),
      );
}

/// يقرر الشاشة: دخول، رمز التحقق، اختيار الاسم، أو التطبيق
class Gate extends StatefulWidget {
  const Gate({super.key});

  @override
  State<Gate> createState() => _GateState();
}

class _GateState extends State<Gate> {
  Widget? screen;
  String? shownFor;

  @override
  void initState() {
    super.initState();
    sb.auth.onAuthStateChange.listen((s) {
      final id = s.session?.user.id;
      if (s.session != null) remember();
      if (s.event == AuthChangeEvent.passwordRecovery) return;
      if (id != shownFor || screen == null) refresh();
    }, onError: (Object e) {});
  }

  Future<void> refresh() async {
    final user = sb.auth.currentUser;
    if (shownFor != user?.id) {
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
      if (user == null) startPush(signedIn: false);
      clearCaches();
      live.start(user?.id);
      calls.listen(user?.id);
      listenNotifications(user?.id);
    }
    shownFor = user?.id;
    Widget next;
    try {
      if (user == null) {
        next = const LoginScreen();
      } else {
        final level = sb.auth.mfa.getAuthenticatorAssuranceLevel();
        if (level.nextLevel == AuthenticatorAssuranceLevels.aal2 &&
            level.currentLevel != AuthenticatorAssuranceLevels.aal2) {
          next = CodeScreen(onDone: refresh);
        } else {
          final row = await sb.from('profiles').select().eq('id', user.id).maybeSingle();
          if (row != null) await remember(profile: row);
          schema3 = row != null && row.containsKey('story_audience');
          next = row == null ? UsernameScreen(onDone: refresh) : Shell(key: ValueKey(user.id));
        }
      }
    } catch (e) {
      next = Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('تعذر الاتصال بالخادم'),
            const SizedBox(height: 12),
            FilledButton(onPressed: refresh, child: const Text('إعادة المحاولة')),
          ]),
        ),
      );
    }
    if (!mounted) return;
    setState(() => screen = next);
  }

  @override
  Widget build(BuildContext context) => screen ?? const Splash();
}

class Splash extends StatelessWidget {
  const Splash({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: ink,
        body: const Center(child: Text('Take time', textDirection: TextDirection.ltr, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 36, letterSpacing: 1))),
      );
}
