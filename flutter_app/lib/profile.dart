import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'chat.dart';
import 'data.dart';
import 'media.dart';
import 'widgets.dart';

class PostGrid extends StatelessWidget {
  const PostGrid(this.posts, {super.key});
  final List<Json> posts;

  @override
  Widget build(BuildContext context) => SliverGrid.count(
        crossAxisCount: 3,
        mainAxisSpacing: 2,
        crossAxisSpacing: 2,
        children: [
          for (final p in posts)
            GestureDetector(
              key: ValueKey(p['id']),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (context) => Scaffold(
                  appBar: AppBar(title: const Text('المنشور')),
                  body: ListView(children: [PostCard(p, onChanged: () => Navigator.pop(context))]),
                ),
              )),
              child: PostThumb(p),
            ),
        ],
      );
}

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, required this.userId});
  final String userId;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  Json? profile;
  List<Json> posts = [];
  int followers = 0, following = 0;
  String? state;
  bool failed = false;
  bool reels = false;

  bool get mine => widget.userId == myId;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final id = widget.userId;
      final r = await Future.wait<dynamic>([
        sb.from('profiles').select().eq('id', id).single(),
        sb.from('posts').select(postColumns).eq('author', id).inFilter('kind', ['post', 'reel']).eq('archived', false).order('created_at', ascending: false),
        sb.from('follows').select('follower').eq('following', id).eq('status', 'active'),
        sb.from('follows').select('following').eq('follower', id).eq('status', 'active'),
        sb.from('follows').select().eq('follower', myId).eq('following', id),
      ]);
      if (!mounted) return;
      setState(() {
        profile = r[0] as Json;
        posts = r[1] as List<Json>;
        followers = (r[2] as List).length;
        following = (r[3] as List).length;
        final f = r[4] as List<Json>;
        state = f.isEmpty ? null : f.first['status'] as String;
        failed = false;
      });
    } catch (e) {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> follow() async {
    final row = {'follower': myId, 'following': widget.userId};
    await attempt(context, () async {
      if (state != null) {
        await sb.from('follows').delete().match(row);
      } else {
        await sb.from('follows').insert({...row, 'status': profile!['is_private'] == true ? 'pending' : 'active'});
      }
    });
    await load();
  }

  Widget count(int n, String label) => Expanded(
        child: Column(children: [Text('$n', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)), Text(label)]),
      );

  @override
  Widget build(BuildContext context) {
    final p = profile;
    if (p == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: failed ? FilledButton(onPressed: load, child: const Text('إعادة المحاولة')) : const CircularProgressIndicator()),
      );
    }
    final locked = !mine && p['is_private'] == true && state != 'active';
    return Scaffold(
      appBar: AppBar(
        title: Text(p['username'] as String),
        actions: [
          if (mine)
            IconButton(
              icon: const Icon(Icons.menu),
              onPressed: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => Settings(p)));
                if (mounted) await load();
              },
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: load,
        child: CustomScrollView(physics: const AlwaysScrollableScrollPhysics(), slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [Avatar(p, size: 84), count(posts.length, 'منشور'), count(followers, 'متابِع'), count(following, 'يتابع')]),
                const SizedBox(height: 10),
                Text(p['name'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                if ((p['bio'] as String).isNotEmpty) Text(p['bio'] as String),
                const SizedBox(height: 10),
                if (!mine)
                  Row(children: [
                    Expanded(child: FilledButton(onPressed: follow, child: Text(state == 'active' ? 'إلغاء المتابعة' : state == 'pending' ? 'إلغاء الطلب' : 'متابعة'))),
                    const SizedBox(width: 8),
                    Expanded(child: OutlinedButton(onPressed: () => openChat(context, p), child: const Text('رسالة'))),
                  ]),
                const SizedBox(height: 8),
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: false, icon: Icon(Icons.grid_on), label: Text('المنشورات')),
                    ButtonSegment(value: true, icon: Icon(Icons.smart_display_outlined), label: Text('المقاطع')),
                  ],
                  selected: {reels},
                  onSelectionChanged: (v) => setState(() => reels = v.first),
                ),
                if (locked) const Padding(padding: EdgeInsets.all(30), child: Text('هذا الحساب خاص. تابعه لترى منشوراته', textAlign: TextAlign.center)),
              ]),
            ),
          ),
          PostGrid(locked ? const [] : [for (final x in posts) if ((x['kind'] == 'reel') == reels) x]),
        ]),
      ),
    );
  }
}

class Settings extends StatefulWidget {
  const Settings(this.profile, {super.key});
  final Json profile;

  @override
  State<Settings> createState() => _SettingsState();
}

class _SettingsState extends State<Settings> {
  late final Json p = {...widget.profile};
  late final name = TextEditingController(text: p['name'] as String);
  late final username = TextEditingController(text: p['username'] as String);
  late final bio = TextEditingController(text: p['bio'] as String);

  Future<bool> update(Json patch) async {
    final ok = await attempt(context, () => sb.from('profiles').update(patch).eq('id', myId));
    if (ok && mounted) setState(() => p.addAll(patch));
    return ok;
  }

  Future<void> avatar() async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 400, maxHeight: 400, imageQuality: 85);
    if (file == null || !mounted) return;
    final path = '$myId/${newId()}.jpg';
    final ok = await attempt(context, () => sb.storage.from('avatars').upload(path, File(file.path), fileOptions: const FileOptions(contentType: 'image/jpeg')));
    if (ok) await update({'avatar': path});
  }

  Future<void> remove() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: const Text('سيُحذف حسابك ومنشوراتك ورسائلك نهائياً ولا يمكن التراجع.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('حذف الحساب')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await attempt(context, () async {
      final media = await sb.from('posts').select('media_path').eq('author', myId);
      if (media.isNotEmpty) await sb.storage.from('media').remove([for (final m in media) m['media_path'] as String]);
      await sb.rpc('delete_account');
      await sb.auth.signOut(scope: SignOutScope.local);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('الإعدادات والخصوصية')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Center(child: GestureDetector(onTap: avatar, child: Avatar(p, size: 90))),
          TextButton(onPressed: avatar, child: const Text('تغيير الصورة')),
          TextField(controller: name, maxLength: 50, decoration: const InputDecoration(labelText: 'الاسم')),
          TextField(controller: username, maxLength: 20, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'اسم المستخدم')),
          TextField(controller: bio, maxLength: 150, decoration: const InputDecoration(labelText: 'النبذة')),
          FilledButton(
            onPressed: () async {
              final u = username.text.trim().toLowerCase();
              if (!RegExp(r'^[a-z0-9_.]{3,20}$').hasMatch(u)) return toast(context, 'اسم المستخدم: 3 أحرف إنجليزية على الأقل دون مسافات');
              if (await update({'name': name.text.trim(), 'username': u, 'bio': bio.text.trim()}) && context.mounted) toast(context, 'حُفظت التعديلات');
            },
            child: const Text('حفظ التعديلات'),
          ),
          const Divider(height: 32),
          SwitchListTile(title: const Text('حساب خاص'), subtitle: const Text('منشوراتك للمتابعين المقبولين فقط'), value: p['is_private'] == true, onChanged: (v) => update({'is_private': v})),
          SwitchListTile(title: const Text('إخفاء عدد الإعجابات'), value: p['hide_likes'] == true, onChanged: (v) => update({'hide_likes': v})),
          ListTile(leading: const Icon(Icons.logout), title: const Text('تسجيل الخروج'), onTap: () => sb.auth.signOut()),
          ListTile(leading: const Icon(Icons.delete_forever, color: Colors.red), title: const Text('حذف الحساب نهائياً'), onTap: remove),
        ]),
      );
}
