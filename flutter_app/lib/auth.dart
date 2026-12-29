import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'data.dart';
import 'main.dart';

class AuthFrame extends StatelessWidget {
  const AuthFrame({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Theme(
        data: theme(Brightness.dark),
        child: Scaffold(
          backgroundColor: navy,
          body: SafeArea(
            child: Center(
              child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(28), children: [
                const Center(child: Text('Take time', textDirection: TextDirection.ltr, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 36, letterSpacing: 1))),
                const SizedBox(height: 24),
                ...children,
              ]),
            ),
          ),
        ),
      );
}

InputDecoration box(String label) => InputDecoration(labelText: label, border: const OutlineInputBorder());

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final email = TextEditingController();
  final password = TextEditingController();
  bool signUp = false, busy = false;

  Future<void> run(Future<void> Function() action) async {
    setState(() => busy = true);
    await attempt(context, action);
    if (mounted) setState(() => busy = false);
  }

  Future<void> submit() async {
    if (!email.text.contains('@') || password.text.length < 8) {
      return toast(context, 'اكتب بريداً صحيحاً وكلمة مرور من 8 أحرف على الأقل');
    }
    await run(() async {
      if (signUp) {
        final r = await sb.auth.signUp(email: email.text.trim(), password: password.text, emailRedirectTo: redirect);
        if (r.session == null && mounted) toast(context, 'أرسلنا رابط تأكيد إلى بريدك');
      } else {
        await sb.auth.signInWithPassword(email: email.text.trim(), password: password.text);
      }
    });
  }

  @override
  Widget build(BuildContext context) => AuthFrame(children: [
        TextField(controller: email, keyboardType: TextInputType.emailAddress, textDirection: TextDirection.ltr, decoration: box('البريد الإلكتروني')),
        const SizedBox(height: 12),
        TextField(controller: password, obscureText: true, textDirection: TextDirection.ltr, decoration: box('كلمة المرور')),
        const SizedBox(height: 16),
        FilledButton(onPressed: busy ? null : submit, child: Text(signUp ? 'إنشاء حساب' : 'تسجيل الدخول')),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: busy
              ? null
              : () => run(() => sb.auth.signInWithOAuth(OAuthProvider.google,
                  redirectTo: redirect, authScreenLaunchMode: LaunchMode.externalApplication)),
          child: const Text('المتابعة باستخدام Google'),
        ),
        TextButton(onPressed: () => setState(() => signUp = !signUp), child: Text(signUp ? 'لديك حساب؟ سجّل الدخول' : 'ليس لديك حساب؟ أنشئ واحداً')),
        if (!signUp)
          TextButton(
            onPressed: () {
              if (!email.text.contains('@')) return toast(context, 'اكتب بريدك أولاً');
              run(() async {
                await sb.auth.resetPasswordForEmail(email.text.trim(), redirectTo: 'https://afyj.github.io/qfy-app/');
                if (context.mounted) toast(context, 'إن كان البريد مسجلاً فستصلك رسالة');
              });
            },
            child: const Text('نسيت كلمة المرور؟'),
          ),
      ]);
}

class UsernameScreen extends StatefulWidget {
  const UsernameScreen({super.key, required this.onDone});
  final VoidCallback onDone;

  @override
  State<UsernameScreen> createState() => _UsernameScreenState();
}

class _UsernameScreenState extends State<UsernameScreen> {
  final username = TextEditingController();
  final name = TextEditingController();

  Future<void> save() async {
    final u = username.text.trim().toLowerCase();
    if (!RegExp(r'^[a-z0-9_.]{3,20}$').hasMatch(u)) {
      return toast(context, 'من 3 إلى 20: حروف إنجليزية وأرقام ونقطة وشرطة سفلية');
    }
    final ok = await attempt(context, () => sb.from('profiles').insert({'id': myId, 'username': u, 'name': name.text.trim()}));
    if (ok) widget.onDone();
  }

  @override
  Widget build(BuildContext context) => AuthFrame(children: [
        const Text('اختر اسم المستخدم. لا يمكن لشخصين استخدام الاسم نفسه.', textAlign: TextAlign.center),
        const SizedBox(height: 16),
        TextField(controller: username, maxLength: 20, textDirection: TextDirection.ltr, decoration: box('اسم المستخدم')),
        TextField(controller: name, maxLength: 50, decoration: box('الاسم الظاهر')),
        FilledButton(onPressed: save, child: const Text('متابعة')),
        TextButton(onPressed: () => sb.auth.signOut(), child: const Text('تسجيل الخروج')),
      ]);
}

class CodeScreen extends StatelessWidget {
  CodeScreen({super.key, required this.onDone});
  final VoidCallback onDone;
  final code = TextEditingController();

  @override
  Widget build(BuildContext context) => AuthFrame(children: [
        const Text('أدخل الرمز من تطبيق المصادقة', textAlign: TextAlign.center),
        const SizedBox(height: 16),
        TextField(controller: code, maxLength: 6, keyboardType: TextInputType.number, decoration: box('الرمز')),
        FilledButton(
          onPressed: () async {
            final ok = await attempt(context, () async {
              final factors = await sb.auth.mfa.listFactors();
              await sb.auth.mfa.challengeAndVerify(factorId: factors.totp.first.id, code: code.text.trim());
            });
            if (ok) onDone();
          },
          child: const Text('تأكيد'),
        ),
        TextButton(onPressed: () => sb.auth.signOut(), child: const Text('تسجيل الخروج')),
      ]);
}
