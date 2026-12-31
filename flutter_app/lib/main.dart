import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'data.dart';
import 'theme.dart';
import 'auth.dart';
import 'call.dart';
import 'home.dart';
import 'live.dart';
import 'account.dart';
import 'prefs.dart';
import 'notify.dart';
import 'push.dart';
import 'session.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(
    url: 'https://dlmvzwiovbuiirhbhalo.supabase.co',
    publishableKey: 'sb_publishable_A_pDOPhVmfvNl5oPijasPw_lfE0LG2v',
  );
  await loadTheme();
  await loadDevicePrefs();
  runApp(const QfyApp());
}

class QfyApp extends StatelessWidget {
  const QfyApp({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
        valueListenable: themeMode,
        builder: (context, mode, _) => MaterialApp(
          title: 'Take time',
          navigatorKey: appNavigator,
          debugShowCheckedModeBanner: false,
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: theme(Brightness.light),
          darkTheme: theme(Brightness.dark),
          themeMode: mode,
          // حجم الخط وتقليل الحركة من إعدادات التطبيق
          builder: (context, child) => ListenableBuilder(
            listenable: Listenable.merge([textScale, reduceMotion]),
            builder: (context, _) {
              final media = MediaQuery.of(context);
              return MediaQuery(
                data: media.copyWith(
                    textScaler: TextScaler.linear(media.textScaler.scale(1) * textScale.value),
                    disableAnimations: media.disableAnimations || reduceMotion.value),
                child: child!,
              );
            },
          ),
          home: const Gate(),
        ),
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
          if (row != null) noteSession();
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
