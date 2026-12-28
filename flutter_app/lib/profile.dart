import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'chat.dart';
import 'data.dart';
import 'media.dart';
import 'settings.dart';
import 'social.dart';
import 'stories.dart';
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
  int revision = 0;

  bool get mine => widget.userId == myId;
  bool wasActive = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = TabActive.of(context);
    if (active && !wasActive) load();
    wasActive = active;
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final id = widget.userId;
      refreshStories([id]).catchError((Object _) {});
      final r = await Future.wait<dynamic>([
        sb.from('profiles').select().eq('id', id).single(),
        sb.from('posts').select(postColumns).eq('author', id).inFilter('kind', ['post', 'reel']).eq('archived', false).order('created_at', ascending: false),
        sb.from('follows').select('follower').eq('following', id).eq('status', 'active'),
        sb.from('follows').select('following').eq('follower', id).eq('status', 'active'),
        sb.from('follows').select().eq('follower', myId).eq('following', id),
      ]);
      if (!mounted) return;
      setState(() {
        revision++;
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

  Widget count(int n, String label, [VoidCallback? onTap]) => Expanded(
        child: InkWell(
          onTap: onTap,
          child: Column(children: [Text('$n', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)), Text(label)]),
        ),
      );

  Future<void> open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    if (mounted) await load();
  }

  Future<void> userAction(String action) async {
    if (action == 'block') {
      if (!await confirm(context, 'لن يرى أي منكما الآخر، وتُلغى المتابعة بينكما.', 'حظر') || !mounted) return;
      final ok = await attempt(context, () => sb.from('blocks').insert({'blocker': myId, 'blocked': widget.userId}));
      if (ok && mounted) {
        toast(context, 'تم الحظر');
        Navigator.pop(context);
      }
    } else {
      final ok = await attempt(context, () => sb.from('reports').insert({'reporter': myId, 'user_id': widget.userId, 'reason': 'spam'}));
      if (ok && mounted) toast(context, 'وصل بلاغك');
    }
  }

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
        title: mine
            ? InkWell(
                onTap: () => showAccounts(context),
                child: Row(mainAxisSize: MainAxisSize.min, children: [Text(p['username'] as String), const Icon(Icons.keyboard_arrow_down)]),
              )
            : Text(p['username'] as String),
        actions: [
          if (mine)
            IconButton(tooltip: 'الإعدادات', icon: const Icon(Icons.menu), onPressed: () => open(Settings(p)))
          else
            PopupMenuButton<String>(
              onSelected: userAction,
              itemBuilder: (_) => const [PopupMenuItem(value: 'block', child: Text('حظر')), PopupMenuItem(value: 'report', child: Text('إبلاغ'))],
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
                Row(children: [Avatar(p, size: 84), count(posts.length, 'منشور'), count(followers, 'متابِع', locked ? null : () => open(People(widget.userId, followers: true))), count(following, 'يتابع', locked ? null : () => open(People(widget.userId, followers: false)))]),
                const SizedBox(height: 10),
                Text(p['name'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                if ((p['bio'] as String).isNotEmpty) Text(p['bio'] as String),
                if ((p['link'] as String).isNotEmpty)
                  InkWell(
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: p['link'] as String));
                      toast(context, 'نُسخ الرابط');
                    },
                    child: Text(p['link'] as String, textDirection: TextDirection.ltr, textAlign: TextAlign.right, style: const TextStyle(color: Color(0xFF0A5BFF))),
                  ),
                const SizedBox(height: 10),
                if (mine)
                  Row(children: [
                    Expanded(child: FilledButton.tonal(onPressed: () => open(EditProfile(p)), child: const Text('تعديل الملف'))),
                    const SizedBox(width: 8),
                    Expanded(child: FilledButton.tonal(onPressed: () => open(Settings(p)), child: const Text('الخصوصية والأمان'))),
                  ]),
                if (!mine)
                  Row(children: [
                    Expanded(child: FilledButton(onPressed: follow, child: Text(state == 'active' ? 'إلغاء المتابعة' : state == 'pending' ? 'إلغاء الطلب' : 'متابعة'))),
                    const SizedBox(width: 8),
                    Expanded(child: OutlinedButton(onPressed: () => openChat(context, p), child: const Text('رسالة'))),
                  ]),
                const SizedBox(height: 8),
                if (!locked && schema3) Highlights(widget.userId, key: ValueKey('h${widget.userId}-${posts.length}-$revision')),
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
          if (!locked && !posts.any((x) => (x['kind'] == 'reel') == reels))
            SliverToBoxAdapter(
              child: Padding(padding: const EdgeInsets.all(48), child: Text(reels ? 'لا توجد مقاطع بعد' : 'لا توجد منشورات بعد', textAlign: TextAlign.center)),
            ),
          PostGrid(locked ? const [] : [for (final x in posts) if ((x['kind'] == 'reel') == reels) x]),
        ]),
      ),
    );
  }
}

