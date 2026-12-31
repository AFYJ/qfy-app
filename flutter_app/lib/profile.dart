import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'people.dart';
import 'chat.dart';
import 'data.dart';
import 'ui.dart';
import 'media.dart';
import 'settings.dart';
import 'social.dart';
import 'stories.dart';
import 'widgets.dart';

void openPost(BuildContext context, Json p) => Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => Scaffold(
        appBar: AppBar(title: const Text('المنشور')),
        body: ListView(children: [PostCard(p, onChanged: () => Navigator.pop(context))]),
      ),
    ));

class PostGrid extends StatelessWidget {
  const PostGrid(this.posts, {super.key});
  final List<Json> posts;

  @override
  Widget build(BuildContext context) => SliverGrid.builder(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 2, crossAxisSpacing: 2),
        itemCount: posts.length,
        itemBuilder: (context, i) {
          final p = posts[i];
          return GestureDetector(
            key: ValueKey(p['id']),
            onTap: () => openPost(context, p),
            child: PostThumb(p),
          );
        },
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
  List<Json> posts = [], reels = [];
  bool morePosts = false, moreReels = false, loadingMore = false;
  int total = 0, requests = 0;
  int followers = 0, following = 0;
  String? state;
  bool failed = false;
  int section = 0;
  List<Json> reposts = [], bookmarks = [], tagged = [];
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

  static const batch = 30;

  String get _visible => 'publish_at.is.null,publish_at.lte.${DateTime.now().toUtc().toIso8601String()}';

  /// المثبتة أولاً ثم الأحدث
  Future<List<Json>> grid(String kind, int from, int count) => sb
      .from('posts')
      .select(postColumns)
      .eq('author', widget.userId)
      .eq('kind', kind)
      .eq('archived', false)
      .or(_visible)
      .order('pinned', ascending: false)
      .order('created_at', ascending: false)
      .range(from, from + count - 1);

  Future<void> load() async {
    try {
      final id = widget.userId;
      refreshStories([id]).catchError((Object _) {});
      // لا نقلّص ما سبق تحميله
      final p = posts.length > batch ? posts.length : batch, v = reels.length > batch ? reels.length : batch;
      final r = await Future.wait<dynamic>([
        sb.from('profiles').select().eq('id', id).single(),
        grid('post', 0, p),
        grid('reel', 0, v),
        sb.from('posts').count(CountOption.exact).eq('author', id).inFilter('kind', ['post', 'reel']).eq('archived', false).or(_visible),
        sb.from('follows').count(CountOption.exact).eq('following', id).eq('status', 'active'),
        sb.from('follows').count(CountOption.exact).eq('follower', id).eq('status', 'active'),
        sb.from('follows').select().eq('follower', myId).eq('following', id),
        if (mine) sb.from('follows').count(CountOption.exact).eq('following', myId).eq('status', 'pending'),
      ]);
      if (!mounted) return;
      setState(() {
        revision++;
        profile = r[0] as Json;
        posts = r[1] as List<Json>;
        reels = r[2] as List<Json>;
        morePosts = posts.length == p;
        moreReels = reels.length == v;
        total = r[3] as int;
        followers = r[4] as int;
        following = r[5] as int;
        final f = r[6] as List<Json>;
        state = f.isEmpty ? null : f.first['status'] as String;
        requests = mine ? r[7] as int : 0;
        failed = false;
      });
    } catch (e) {
      if (mounted) setState(() => failed = true);
    }
    await loadMarked();
  }

  Future<void> more() async {
    final video = section == 1;
    if (loadingMore || section > 1 || !(video ? moreReels : morePosts)) return;
    loadingMore = true;
    try {
      final list = video ? reels : posts;
      final next = await grid(video ? 'reel' : 'post', list.length, batch);
      if (mounted) {
        final have = {for (final x in list) x['id']};
        final all = [...list, for (final x in next) if (!have.contains(x['id'])) x];
        setState(() {
          if (video) {
            reels = all;
            moreReels = next.length == batch;
          } else {
            posts = all;
            morePosts = next.length == batch;
          }
        });
      }
    } catch (_) {}
    loadingMore = false;
  }

  Future<List<Json>> marked(String table) async {
    final rows = await sb.from(table).select('post:posts($postColumns)').eq('user_id', widget.userId).order('created_at', ascending: false).limit(60);
    return [
      for (final r in rows)
        if (r['post'] != null && (r['post'] as Map)['archived'] != true && (r['post'] as Map)['kind'] != 'story') (r['post'] as Map).cast<String, dynamic>()
    ];
  }

  /// المحفوظات لا يراها إلا صاحبها
  Future<void> loadMarked() async {
    try {
      final a = await marked('reposts');
      final b = mine ? await marked('saves') : <Json>[];
      final rows = await sb.from('mentions').select('post:posts($postColumns)').eq('user_id', widget.userId).eq('status', 'active').order('created_at', ascending: false).limit(60);
      final t = [for (final r in rows) if (r['post'] != null && (r['post'] as Map)['archived'] != true) (r['post'] as Map).cast<String, dynamic>()];
      if (mounted) {
        setState(() {
          reposts = a;
          bookmarks = b;
          tagged = [for (final x in t) if (!scheduled(x)) x];
        });
      }
    } catch (_) {}
  }

  bool following_ = false;

  Future<void> follow() async {
    if (following_) return;
    following_ = true;
    final row = {'follower': myId, 'following': widget.userId};
    await attempt(context, () async {
      if (state != null) {
        await sb.from('follows').delete().match(row);
      } else {
        await sb.from('follows').insert({...row, 'status': profile!['is_private'] == true ? 'pending' : 'active'});
      }
    });
    await load();
    following_ = false;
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
    if (action == 'mute') {
      await muteSheet(context, widget.userId);
    } else if (action == 'block') {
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
        body: failed ? Waiting(failed: true, retry: load) : const Skeleton.profile(),
      );
    }
    final locked = !mine && p['is_private'] == true && state != 'active';
    final shown = locked
        ? <Json>[]
        : [posts, reels, reposts, bookmarks, tagged][section];
    const nothing = ['لا توجد منشورات بعد', 'لا توجد مقاطع بعد', 'لم يُعد نشر شيء بعد', 'لا توجد محفوظات بعد', 'لم يُشر إليه أحد بعد'];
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
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'mute', child: Text('كتم')),
                PopupMenuItem(value: 'block', child: Text('حظر')),
                PopupMenuItem(value: 'report', child: Text('إبلاغ')),
              ],
            ),
        ],
      ),
      body: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.metrics.axis == Axis.vertical && n.metrics.extentAfter < 600) more();
          return false;
        },
        child: RefreshIndicator(
        onRefresh: load,
        child: CustomScrollView(physics: const AlwaysScrollableScrollPhysics(), slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [Avatar(p, size: 84), count(total, 'منشور'), count(followers, 'متابِع', locked ? null : () => open(People(widget.userId, followers: true))), count(following, 'يتابع', locked ? null : () => open(People(widget.userId, followers: false)))]),
                const SizedBox(height: 10),
                Text(p['name'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                if ((p['bio'] as String).isNotEmpty) Text(p['bio'] as String),
                if ((p['link'] as String).isNotEmpty)
                  InkWell(
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: p['link'] as String));
                      toast(context, 'نُسخ الرابط');
                    },
                    child: Text(p['link'] as String, textDirection: TextDirection.ltr, textAlign: TextAlign.right, style: const TextStyle(color: Color(0xFFF50263))),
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
                OutlinedButton.icon(onPressed: () => shareProfile(context, p), icon: const Icon(Icons.ios_share, size: 18), label: const Text('مشاركة الملف')),
                if (mine && requests > 0)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Badge(label: Text('$requests'), child: const Icon(Icons.person_add_alt)),
                    title: const Text('طلبات المتابعة'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => open(const FollowRequests()),
                  ),
                const SizedBox(height: 8),
                if (!locked && schema3) Highlights(widget.userId, version: revision),
                SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: [
                    const ButtonSegment(value: 0, icon: Icon(Icons.grid_on), tooltip: 'المنشورات'),
                    const ButtonSegment(value: 1, icon: Icon(Icons.smart_display_outlined), tooltip: 'المقاطع'),
                    const ButtonSegment(value: 2, icon: Icon(Icons.repeat), tooltip: 'المعاد نشرها'),
                    const ButtonSegment(value: 4, icon: Icon(Icons.alternate_email), tooltip: 'الإشارات'),
                    if (mine) const ButtonSegment(value: 3, icon: Icon(Icons.bookmark_border), tooltip: 'المحفوظات'),
                  ],
                  selected: {section},
                  onSelectionChanged: (v) {
                    setState(() => section = v.first);
                    if (section >= 2) loadMarked();
                  },
                ),
                if (locked) const Empty(Icons.lock_outline, 'هذا الحساب خاص', hint: 'تابعه لترى منشوراته'),
              ]),
            ),
          ),
          if (!locked && shown.isEmpty)
            SliverToBoxAdapter(child: Empty(const [Icons.grid_on, Icons.smart_display_outlined, Icons.repeat, Icons.bookmark_border, Icons.alternate_email][section], nothing[section])),
          PostGrid(shown),
        ]),
      ),
      ),
    );
  }
}

