import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'account.dart';
import 'data.dart';
import 'prefs.dart';
import 'people.dart';
import 'ui.dart';
import 'theme.dart';
import 'publishing.dart';
import 'session.dart';
import 'social.dart';
import 'stories.dart';
import 'widgets.dart';

Future<bool> confirm(BuildContext context, String message, String action) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
        ],
      ),
    ) ??
    false;

void push(BuildContext context, Widget screen) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

class EditProfile extends StatefulWidget {
  const EditProfile(this.profile, {super.key});
  final Json profile;

  @override
  State<EditProfile> createState() => _EditProfileState();
}

class _EditProfileState extends State<EditProfile> {
  late final Json p = {...widget.profile};
  late final name = TextEditingController(text: p['name'] as String);
  late final username = TextEditingController(text: p['username'] as String);
  late final bio = TextEditingController(text: p['bio'] as String);
  late final link = TextEditingController(text: p['link'] as String);
  bool busy = false;

  Future<void> avatar() async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 400, maxHeight: 400, imageQuality: 85);
    if (file == null || !mounted) return;
    setState(() => busy = true);
    final path = '$myId/${newId()}.jpg';
    await attempt(context, () async {
      await sb.storage.from('avatars').upload(path, File(file.path), fileOptions: const FileOptions(contentType: 'image/jpeg'));
      await sb.from('profiles').update({'avatar': path}).eq('id', myId);
      p['avatar'] = path;
    });
    if (mounted) setState(() => busy = false);
  }

  Future<void> save() async {
    final u = username.text.trim().toLowerCase();
    if (!RegExp(r'^[a-z0-9_.]{3,20}$').hasMatch(u)) return toast(context, 'اسم المستخدم: 3 أحرف إنجليزية على الأقل دون مسافات');
    var l = link.text.trim();
    if (l.isNotEmpty && !l.toLowerCase().startsWith('http')) l = 'https://$l';
    setState(() => busy = true);
    final ok = await attempt(context, () => sb.from('profiles').update({'name': name.text.trim(), 'username': u, 'bio': bio.text.trim(), 'link': l}).eq('id', myId));
    if (!mounted) return;
    setState(() => busy = false);
    if (ok) {
      toast(context, 'حُفظت التعديلات');
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('تعديل الملف الشخصي'), actions: [TextButton(onPressed: busy ? null : save, child: const Text('حفظ'))]),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          if (busy) const LinearProgressIndicator(),
          Center(child: GestureDetector(onTap: avatar, child: Avatar(p, size: 96, story: false))),
          TextButton(onPressed: busy ? null : avatar, child: const Text('تغيير الصورة')),
          TextField(controller: name, maxLength: 50, decoration: const InputDecoration(labelText: 'الاسم')),
          TextField(controller: username, maxLength: 20, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'اسم المستخدم')),
          TextField(controller: bio, maxLength: 150, maxLines: 3, minLines: 1, decoration: const InputDecoration(labelText: 'النبذة')),
          TextField(controller: link, textDirection: TextDirection.ltr, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'رابط')),
        ]),
      );
}

class Settings extends StatefulWidget {
  const Settings(this.profile, {super.key});
  final Json profile;

  @override
  State<Settings> createState() => _SettingsState();
}

class _SettingsState extends State<Settings> {
  late final Json p = {...widget.profile};
  bool admin = false;

  @override
  void initState() {
    super.initState();
    sb.from('admins').select().eq('user_id', myId).maybeSingle().then((r) {
      if (mounted) setState(() => admin = r != null);
    }).catchError((Object _) {});
  }

  Future<void> update(Json patch) async {
    final ok = await attempt(context, () => sb.from('profiles').update(patch).eq('id', myId));
    if (ok && mounted) setState(() => p.addAll(patch));
  }

  Widget header(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Text(text, style: TextStyle(fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.primary)),
      );

  Widget who(String column, String title, IconData icon) => ListTile(
        leading: Icon(icon),
        title: Text(title),
        trailing: DropdownButton<String>(
          value: p[column] as String,
          underline: const SizedBox(),
          items: [
            const DropdownMenuItem(value: 'everyone', child: Text('الجميع')),
            const DropdownMenuItem(value: 'followers', child: Text('متابعوني')),
            if (column == 'comments_from') const DropdownMenuItem(value: 'following', child: Text('من أتابعهم')),
            const DropdownMenuItem(value: 'none', child: Text('لا أحد')),
          ],
          onChanged: (v) => update({column: v}),
        ),
      );

  /// الحذف يتطلب كتابة اسم المستخدم
  Future<void> remove() async {
    final input = TextEditingController();
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('حذف الحساب نهائياً'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('سيُحذف حسابك ومنشوراتك ورسائلك ولا يمكن التراجع. للتأكيد اكتب اسم المستخدم: ${p['username']}'),
          TextField(controller: input, textDirection: TextDirection.ltr),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          TextButton(onPressed: () => Navigator.pop(context, input.text.trim().toLowerCase() == p['username']), child: const Text('حذف', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (sure != true || !mounted) {
      if (sure == false && input.text.isNotEmpty && mounted) toast(context, 'الاسم غير مطابق');
      return;
    }
    await attempt(context, () async {
      final media = await sb.from('posts').select().eq('author', myId);
      if (media.isNotEmpty) await sb.storage.from('media').remove([for (final m in media) ...mediaFiles(m)]);
      final id = myId;
      await sb.rpc<void>('delete_account');
      await forget(id);
      await sb.auth.signOut(scope: SignOutScope.local);
    });
  }

  Widget link(IconData icon, String title, Widget Function() screen) =>
      ListTile(leading: Icon(icon), title: Text(title), trailing: const Icon(Icons.chevron_right), onTap: () => push(context, screen()));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('الإعدادات والخصوصية')),
        body: ListView(children: [
          header('الحساب'),
          link(Icons.person_outline, 'تعديل الملف الشخصي', () => EditProfile(p)),
          link(Icons.badge_outlined, 'معلومات الحساب والبريد', () => const AccountInfo()),
          ListTile(leading: const Icon(Icons.switch_account_outlined), title: const Text('تبديل الحساب'), onTap: () => showAccounts(context)),
          header('الخصوصية'),
          SwitchListTile(
              secondary: const Icon(Icons.lock_outline),
              title: const Text('حساب خاص'),
              subtitle: const Text('منشوراتك للمتابعين المقبولين فقط'),
              value: p['is_private'] == true,
              onChanged: (v) => update({'is_private': v})),
          SwitchListTile(
              secondary: const Icon(Icons.favorite_border),
              title: const Text('إخفاء عدد الإعجابات'),
              value: p['hide_likes'] == true,
              onChanged: (v) => update({'hide_likes': v})),
          who('comments_from', 'من يعلّق على منشوراتي', Icons.mode_comment_outlined),
          who('messages_from', 'من يراسلني', Icons.send_outlined),
          link(Icons.people_outline, 'إدارة المتابعين', () => People(myId, followers: true)),
          link(Icons.block, 'الحسابات المحظورة', () => const Blocked()),
          link(Icons.notifications_paused_outlined, 'المكتومة والمخفية', () => const Muted()),
          link(Icons.tune, 'النشر والإشارات والأرشيف', () => const PublishSettings()),
          ListTile(
              leading: const Icon(Icons.auto_awesome_outlined),
              title: const Text('خصوصية القصص والمقرّبون'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => schema3 ? push(context, const StorySettings()) : toast(context, 'تحتاج تشغيل ملف update-3 في Supabase أولاً')),
          link(Icons.history, 'أرشيف القصص', () => const StoryArchive()),
          header('الأمان'),
          link(Icons.password, 'تغيير كلمة المرور', () => const Password()),
          link(Icons.verified_user_outlined, 'التحقق بخطوتين', () => const TwoStep()),
          link(Icons.devices, 'الأجهزة والجلسات', () => const Sessions()),
          ListTile(
              leading: const Icon(Icons.phonelink_erase),
              title: const Text('تسجيل الخروج من كل الأجهزة'),
              onTap: () async {
                if (await confirm(context, 'سيُطلب تسجيل الدخول من جديد على كل الأجهزة.', 'خروج') && context.mounted) {
                  await forget(myId);
                  if (context.mounted) await attempt(context, () => sb.auth.signOut(scope: SignOutScope.global));
                }
              }),
          if (admin) link(Icons.shield_outlined, 'لوحة الإشراف', () => const Moderation()),
          header('الإشعارات'),
          link(Icons.notifications_outlined, 'الإشعارات وآخر ظهور', () => const NotifySettings()),
          header('المظهر'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: ValueListenableBuilder<ThemeMode>(
              valueListenable: themeMode,
              builder: (context, mode, _) => SegmentedButton<ThemeMode>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: ThemeMode.light, icon: Icon(Icons.light_mode_outlined), label: Text('فاتح')),
                  ButtonSegment(value: ThemeMode.dark, icon: Icon(Icons.dark_mode_outlined), label: Text('داكن')),
                  ButtonSegment(value: ThemeMode.system, icon: Icon(Icons.phone_android), label: Text('الهاتف')),
                ],
                selected: {mode},
                onSelectionChanged: (v) => setTheme(v.first),
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.format_size),
            title: const Text('حجم النص'),
            trailing: DropdownButton<double>(
              value: textScale.value,
              underline: const SizedBox(),
              items: const [
                DropdownMenuItem(value: .9, child: Text('صغير')),
                DropdownMenuItem(value: 1, child: Text('عادي')),
                DropdownMenuItem(value: 1.15, child: Text('كبير')),
                DropdownMenuItem(value: 1.3, child: Text('أكبر')),
              ],
              onChanged: (v) async {
                await setTextScale(v!);
                if (mounted) setState(() {});
              },
            ),
          ),
          SwitchListTile(
              secondary: const Icon(Icons.animation),
              title: const Text('تقليل الحركة'),
              value: reduceMotion.value,
              onChanged: (v) async {
                await setReduceMotion(v);
                if (mounted) setState(() {});
              }),
          header('البيانات والتخزين'),
          SwitchListTile(
              secondary: const Icon(Icons.play_circle_outline),
              title: const Text('تشغيل الفيديو تلقائياً'),
              subtitle: const Text('أوقفه لتوفير بيانات الهاتف'),
              value: autoplayVideos,
              onChanged: (v) async {
                await setAutoplay(v);
                if (mounted) setState(() {});
              }),
          link(Icons.storage_outlined, 'التخزين المؤقت', () => const StorageScreen()),
          header('المساعدة'),
          link(Icons.help_outline, 'المساعدة والدعم والسياسات', () => const Help()),
          header('الخروج'),
          ListTile(leading: const Icon(Icons.logout), title: const Text('تسجيل الخروج'), onTap: () async {
                await forget(myId);
                await sb.auth.signOut(scope: SignOutScope.local);
              }),
          ListTile(leading: const Icon(Icons.delete_forever, color: Colors.red), title: const Text('حذف الحساب نهائياً'), onTap: remove),
        ]),
      );
}

class Blocked extends StatefulWidget {
  const Blocked({super.key});

  @override
  State<Blocked> createState() => _BlockedState();
}

class _BlockedState extends State<Blocked> {
  List<Json>? people;

  @override
  void initState() {
    super.initState();
    load();
  }

  bool failed = false;

  Future<void> load() async {
    if (failed) setState(() => failed = false);
    final ok = await attempt(context, () async {
        final rows = await sb.from('blocks').select('blocked').eq('blocker', myId);
        final list = rows.isEmpty ? <Json>[] : await sb.from('profiles').select().inFilter('id', [for (final r in rows) r['blocked'] as String]);
        if (mounted) setState(() => people = list);
      });
    if (!ok && mounted) setState(() => failed = true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('الحسابات المحظورة')),
        body: people == null
            ? Waiting(failed: failed, retry: load)
            : people!.isEmpty
                ? const Empty(Icons.block, 'لم تحظر أحداً')
                : ListView(children: [
                    for (final u in people!)
                      ListTile(
                        leading: Avatar(u),
                        title: Text(u['username'] as String),
                        trailing: OutlinedButton(
                          onPressed: () async {
                            await attempt(context, () => sb.from('blocks').delete().match({'blocker': myId, 'blocked': u['id'] as String}));
                            await load();
                          },
                          child: const Text('إلغاء الحظر'),
                        ),
                      ),
                  ]),
      );
}

class Password extends StatefulWidget {
  const Password({super.key});

  @override
  State<Password> createState() => _PasswordState();
}

class _PasswordState extends State<Password> {
  final first = TextEditingController();
  final second = TextEditingController();

  Future<void> save() async {
    if (first.text.length < 8) return toast(context, '8 أحرف على الأقل');
    if (first.text != second.text) return toast(context, 'كلمتا المرور غير متطابقتين');
    final ok = await attempt(context, () => sb.auth.updateUser(UserAttributes(password: first.text)));
    if (ok && mounted) {
      toast(context, 'تغيّرت كلمة المرور');
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('تغيير كلمة المرور')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          TextField(controller: first, obscureText: true, decoration: const InputDecoration(labelText: 'كلمة المرور الجديدة')),
          TextField(controller: second, obscureText: true, decoration: const InputDecoration(labelText: 'أعد كتابتها')),
          const SizedBox(height: 16),
          FilledButton(onPressed: save, child: const Text('حفظ')),
        ]),
      );
}

class TwoStep extends StatefulWidget {
  const TwoStep({super.key});

  @override
  State<TwoStep> createState() => _TwoStepState();
}

class _TwoStepState extends State<TwoStep> {
  final code = TextEditingController();
  String? activeId, newId_, secret;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    await attempt(context, () async {
      final f = await sb.auth.mfa.listFactors();
      activeId = f.totp.isEmpty ? null : f.totp.first.id;
    });
    if (mounted) setState(() => loading = false);
  }

  Future<void> start() => attempt(context, () async {
        final f = await sb.auth.mfa.listFactors();
        for (final old in f.all) {
          if (old.status != FactorStatus.verified) await sb.auth.mfa.unenroll(old.id);
        }
        final r = await sb.auth.mfa.enroll(factorType: FactorType.totp, issuer: 'Take time');
        if (mounted) {
          setState(() {
            newId_ = r.id;
            secret = r.totp!.secret;
          });
        }
      });

  Future<void> verify() async {
    final ok = await attempt(context, () => sb.auth.mfa.challengeAndVerify(factorId: newId_!, code: code.text.trim()));
    if (ok && mounted) {
      toast(context, 'فُعّل التحقق بخطوتين');
      Navigator.pop(context);
    }
  }

  Future<void> disable() async {
    if (!await confirm(context, 'سيصبح الدخول بكلمة المرور وحدها.', 'إيقاف') || !mounted) return;
    final ok = await attempt(context, () => sb.auth.mfa.unenroll(activeId!));
    if (ok && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('التحقق بخطوتين')),
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(padding: const EdgeInsets.all(16), children: [
                if (activeId != null) ...[
                  const Text('التحقق بخطوتين مفعّل.'),
                  const SizedBox(height: 16),
                  FilledButton(onPressed: disable, child: const Text('إيقافه')),
                ] else if (secret == null) ...[
                  const Text('تحتاج تطبيق مصادقة مثل Google Authenticator. عند كل دخول ستكتب رمزاً من 6 أرقام.'),
                  const SizedBox(height: 16),
                  FilledButton(onPressed: start, child: const Text('بدء التفعيل')),
                ] else ...[
                  const Text('1. انسخ هذا المفتاح وأضفه في تطبيق المصادقة'),
                  const SizedBox(height: 8),
                  SelectableText(secret!, textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 18, letterSpacing: 2)),
                  TextButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: secret!));
                        toast(context, 'نُسخ المفتاح');
                      },
                      icon: const Icon(Icons.copy),
                      label: const Text('نسخ المفتاح')),
                  const Text('2. اكتب الرمز الظاهر في تطبيق المصادقة'),
                  TextField(controller: code, maxLength: 6, keyboardType: TextInputType.number),
                  FilledButton(onPressed: verify, child: const Text('تأكيد')),
                ],
              ]),
      );
}

class NotifySettings extends StatefulWidget {
  const NotifySettings({super.key});

  @override
  State<NotifySettings> createState() => _NotifySettingsState();
}

class _NotifySettingsState extends State<NotifySettings> {
  Json? prefs;
  bool visible = true, failed = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (failed) setState(() => failed = false);
    final ok = await attempt(context, () async {
      final p = await sb.from('notify_prefs').select().eq('user_id', myId).maybeSingle();
      final s = await sb.from('presence').select('visible').eq('user_id', myId).maybeSingle();
      if (mounted) {
        setState(() {
          prefs = p ?? {};
          visible = s?['visible'] != false;
        });
      }
    });
    if (!ok && mounted) setState(() => failed = true);
  }

  Future<void> save(String key, bool v) async {
    setState(() => prefs![key] = v);
    final ok = await attempt(context, () => sb.from('notify_prefs').upsert({'user_id': myId, key: v}));
    if (!ok && mounted) setState(() => prefs![key] = !v);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('الإشعارات وآخر ظهور')),
        body: prefs == null
            ? (failed ? Center(child: TextButton(onPressed: load, child: const Text('إعادة المحاولة'))) : const Center(child: CircularProgressIndicator()))
            : ListView(children: [
                const Padding(padding: EdgeInsets.all(16), child: Text('أي تنبيهات تصلك على الهاتف', style: TextStyle(fontWeight: FontWeight.w800))),
                for (final k in const [('likes', 'الإعجابات'), ('comments', 'التعليقات والردود'), ('mentions', 'الإشارات'), ('follows', 'المتابعة وطلباتها'), ('messages', 'الرسائل')])
                  SwitchListTile(title: Text(k.$2), value: prefs![k.$1] != false, onChanged: (v) => save(k.$1, v)),
                const Divider(),
                SwitchListTile(
                  title: const Text('إظهار آخر ظهوري'),
                  subtitle: const Text('يراه من تتبادل معهم الرسائل. إن أخفيته فلن ترى ظهورهم'),
                  value: visible,
                  onChanged: (v) async {
                    setState(() => visible = v);
                    final ok = await attempt(context, () => sb.from('presence').upsert({'user_id': myId, 'visible': v}));
                    if (!ok && mounted) setState(() => visible = !v);
                  },
                ),
              ]),
      );
}
