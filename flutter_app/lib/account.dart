import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'data.dart';
import 'ui.dart';
import 'widgets.dart';

const appVersion = '3.8.0';

/// معلومات الحساب وتغيير البريد
class AccountInfo extends StatefulWidget {
  const AccountInfo({super.key});

  @override
  State<AccountInfo> createState() => _AccountInfoState();
}

class _AccountInfoState extends State<AccountInfo> {
  final email = TextEditingController();

  @override
  void dispose() {
    email.dispose();
    super.dispose();
  }

  Future<void> change() async {
    final v = email.text.trim();
    if (!v.contains('@')) return toast(context, 'اكتب بريداً صحيحاً');
    final ok = await attempt(context, () => sb.auth.updateUser(UserAttributes(email: v), emailRedirectTo: 'https://afyj.github.io/qfy-app/'));
    if (ok && mounted) {
      email.clear();
      toast(context, 'أرسلنا رابط تأكيد. لا يتغير البريد قبل الضغط عليه');
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = sb.auth.currentUser;
    return Scaffold(
      appBar: AppBar(title: const Text('معلومات الحساب')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        ListTile(title: const Text('البريد الإلكتروني'), subtitle: Text(user?.email ?? '—')),
        ListTile(title: const Text('تاريخ إنشاء الحساب'), subtitle: Text((user?.createdAt ?? '').split('T').first)),
        const SizedBox(height: 12),
        TextField(controller: email, keyboardType: TextInputType.emailAddress, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'بريد جديد')),
        const SizedBox(height: 12),
        FilledButton(onPressed: change, child: const Text('تغيير البريد')),
      ]),
    );
  }
}

class Sessions extends StatefulWidget {
  const Sessions({super.key});

  @override
  State<Sessions> createState() => _SessionsState();
}

class _SessionsState extends State<Sessions> {
  List<Json>? list;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (failed) setState(() => failed = false);
    final ok = await attempt(context, () async {
      final rows = await sb.rpc<List<dynamic>>('my_sessions');
      if (mounted) setState(() => list = [for (final r in rows) (r as Map).cast<String, dynamic>()]);
    });
    if (!ok && mounted) setState(() => failed = true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('الأجهزة والجلسات')),
        body: list == null
            ? Waiting(failed: failed, retry: load)
            : RefreshIndicator(
                onRefresh: load,
                child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
                  for (final s in list!)
                    ListTile(
                      leading: const Icon(Icons.phone_android),
                      title: Text((s['device'] as String).isEmpty ? 'جهاز غير معروف' : s['device'] as String),
                      subtitle: Text('${s['current'] == true ? 'هذا الجهاز' : 'آخر نشاط ${timeAgo(s['seen'] as String)}'}\n${s['ip']}'),
                      isThreeLine: true,
                      trailing: s['current'] == true
                          ? null
                          : OutlinedButton(
                              onPressed: () async {
                                await attempt(context, () => sb.rpc<void>('end_session', params: {'sid': s['id']}));
                                await load();
                              },
                              child: const Text('إنهاء'),
                            ),
                    ),
                  const Padding(padding: EdgeInsets.all(16), child: Text('الجهاز الذي تُنهي جلسته قد يبقى يعمل حتى ساعة. إن لم تعرف جهازاً فغيّر كلمة المرور أيضاً.', style: TextStyle(color: Colors.grey, fontSize: 12))),
                ]),
              ),
      );
}

/// الملفات المؤقتة فقط. المسودات محفوظة في مكان آخر ولا تُمس
class StorageScreen extends StatefulWidget {
  const StorageScreen({super.key});

  @override
  State<StorageScreen> createState() => _StorageState();
}

class _StorageState extends State<StorageScreen> {
  int? bytes;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    measure();
  }

  Future<void> measure() async {
    var total = 0;
    try {
      await for (final f in (await getTemporaryDirectory()).list(recursive: true, followLinks: false)) {
        if (f is File) total += await f.length();
      }
    } catch (_) {}
    if (mounted) setState(() => bytes = total);
  }

  Future<void> clear() async {
    setState(() => busy = true);
    await attempt(context, () async {
      await DefaultCacheManager().emptyCache();
      PaintingBinding.instance.imageCache.clear();
      await for (final f in (await getTemporaryDirectory()).list()) {
        // مجلد الصور المؤقتة أفرغه مديره أعلاه
        if (f is File) {
          try {
            await f.delete();
          } catch (_) {}
        }
      }
    });
    await measure();
    if (mounted) {
      setState(() => busy = false);
      toast(context, 'مُسحت الملفات المؤقتة');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('التخزين')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          ListTile(title: const Text('الملفات المؤقتة'), trailing: Text(bytes == null ? '…' : '${(bytes! / 1048576).toStringAsFixed(1)} ميغابايت')),
          const Text('صور وفيديوهات حُفظت لتفتح أسرع. مسحها لا يحذف منشوراتك ولا مسوداتك.'),
          const SizedBox(height: 16),
          FilledButton(onPressed: busy ? null : clear, child: const Text('مسح الملفات المؤقتة')),
        ]),
      );
}

class Help extends StatelessWidget {
  const Help({super.key});

  static const faq = [
    ('كيف أجعل حسابي خاصاً؟', 'من الإعدادات، الخصوصية، فعّل «حساب خاص».'),
    ('كيف أمنع شخصاً من رؤيتي؟', 'افتح ملفه، ثم القائمة، ثم «حظر».'),
    ('لماذا لا تصلني الإشعارات؟', 'اسمح للتطبيق بالإشعارات من إعدادات الهاتف، وراجع «الإشعارات وآخر ظهور».'),
    ('أين المسودات؟', 'داخل الكاميرا، أيقونة المسودات في الأعلى. تُحفظ على هذا الهاتف فقط.'),
    ('كيف أسترجع منشوراً أرشفته؟', 'من الإعدادات، «إعدادات النشر»، ثم «المنشورات المؤرشفة».'),
  ];

  static const privacy = 'ما نحفظه: بريدك، اسم المستخدم، ملفك، ما تنشره، رسائلك، تفاعلاتك، وقت آخر ظهور، وأجهزة الدخول وعنوان الشبكة.\n\n'
      'أين: قاعدة بيانات وتخزين لدى Supabase. تنبيهات الهاتف تمر عبر Firebase من Google. المكالمات قد تمر عبر خادم وسيط.\n\n'
      'الرسائل محمية أثناء النقل، لكنها ليست مشفرة من الطرف إلى الطرف، فيمكن لمدير الخادم الوصول إليها.\n\n'
      'لا نبيع بياناتك ولا نعرض إعلانات. يمكنك حذف حسابك من الإعدادات فيُحذف محتواك.';

  static const terms = 'استخدامك للتطبيق يعني موافقتك على ما يلي:\n\n'
      '• لا تنشر ما يسيء للآخرين أو يخالف القانون أو ينتهك حقوقهم.\n'
      '• لا تنتحل شخصية غيرك، ولا ترسل رسائل مزعجة.\n'
      '• أنت مسؤول عما تنشره وعن حماية كلمة مرورك.\n'
      '• قد يُحذف المحتوى المخالف أو يُوقف الحساب.';

  Widget page(BuildContext context, String title, String body) => ListTile(
        title: Text(title),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => Scaffold(appBar: AppBar(title: Text(title)), body: SingleChildScrollView(padding: const EdgeInsets.all(20), child: Text(body, style: const TextStyle(height: 1.7)))))),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('المساعدة والدعم')),
        body: ListView(children: [
          for (final q in faq) ExpansionTile(title: Text(q.$1), childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [Text(q.$2)]),
          const Divider(),
          ListTile(leading: const Icon(Icons.bug_report_outlined), title: const Text('الإبلاغ عن مشكلة'), onTap: () => _send(context, 'problem')),
          ListTile(leading: const Icon(Icons.lightbulb_outline), title: const Text('إرسال اقتراح'), onTap: () => _send(context, 'idea')),
          page(context, 'سياسة الخصوصية', privacy),
          page(context, 'شروط الاستخدام', terms),
          const ListTile(title: Text('إصدار التطبيق'), trailing: Text(appVersion)),
        ]),
      );

  Future<void> _send(BuildContext context, String kind) async {
    final input = TextEditingController();
    final body = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(kind == 'problem' ? 'ما المشكلة؟' : 'ما اقتراحك؟'),
        content: TextField(controller: input, autofocus: true, maxLines: 5, maxLength: 1000),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, input.text.trim()), child: const Text('إرسال')),
        ],
      ),
    );
    if (body == null || !context.mounted) return;
    if (body.length < 5) return toast(context, 'اكتب تفاصيل أكثر');
    final ok = await attempt(context, () => sb.from('feedback').insert({'kind': kind, 'body': '$body\n— $appVersion'.characters.take(1000).toString()}));
    if (ok && context.mounted) toast(context, 'وصلت رسالتك، شكراً');
  }
}

const _device = MethodChannel('qfy/notify');

/// يسجل هذا الجهاز لقائمة الجلسات وتنبيه الدخول الجديد
Future<void> noteSession() async {
  try {
    final name = await _device.invokeMethod<String>('device') ?? Platform.operatingSystem;
    await sb.rpc<void>('note_session', params: {'device': name});
  } catch (_) {}
}
