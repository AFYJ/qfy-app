import 'dart:ui' as ui;
import 'package:cached_network_image/cached_network_image.dart';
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
import 'theme.dart';
import 'widgets.dart';

void openPost(BuildContext context, Json p) => Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => Scaffold(
        appBar: AppBar(title: const Text('المنشور')),
        body: ListView(children: [PostCard(p, onChanged: () => Navigator.pop(context))]),
      ),
    ));

class PostGrid extends StatelessWidget {
  const PostGrid(this.posts, {super.key, this.radius = 0});
  final List<Json> posts;
  final double radius;

  @override
  Widget build(BuildContext context) => SliverGrid.builder(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: radius > 0 ? 4 : 2, crossAxisSpacing: radius > 0 ? 4 : 2),
        itemCount: posts.length,
        itemBuilder: (context, i) {
          final p = posts[i];
          return GestureDetector(
            key: ValueKey(p['id']),
            onTap: () => openPost(context, p),
            child: radius > 0 ? ClipRRect(borderRadius: BorderRadius.circular(radius), child: PostThumb(p)) : PostThumb(p),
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
            SliverToBoxAdapter(child: header(p, locked)),
            if (!locked) SliverPersistentHeader(pinned: true, delegate: _Tabs(tabs, section, pick)),
            if (locked) const SliverToBoxAdapter(child: Empty(Icons.lock_outline, 'هذا الحساب خاص', hint: 'تابعه لترى منشوراته')),
            if (!locked && shown.isEmpty)
              SliverToBoxAdapter(child: Empty(const [Icons.grid_on, Icons.smart_display_outlined, Icons.repeat, Icons.bookmark_border, Icons.alternate_email][section], nothing[section])),
            SliverPadding(padding: const EdgeInsets.fromLTRB(8, 6, 8, 24), sliver: PostGrid(shown, radius: 12)),
          ]),
        ),
      ),
    );
  }

  List<(int, IconData, String)> get tabs => [
        (0, Icons.grid_on_rounded, 'المنشورات'),
        (1, Icons.smart_display_outlined, 'المقاطع'),
        (2, Icons.repeat_rounded, 'المعاد نشرها'),
        (4, Icons.alternate_email, 'الإشارات'),
        if (mine) (3, Icons.bookmark_border_rounded, 'المحفوظات'),
      ];

  void pick(int v) {
    setState(() => section = v);
    if (v >= 2) loadMarked();
  }

  /// غلاف من صورة صاحب الحساب نفسها، مموّهة بلون الهوية
  Widget cover(Json p) {
    final path = (p['avatar'] ?? '') as String;
    final letter = ((p['username'] ?? '?') as String).characters.firstOrNull?.toUpperCase() ?? '?';
    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: SizedBox(
        height: 148,
        width: double.infinity,
        child: Stack(fit: StackFit.expand, children: [
          const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd, colors: [pink, Color(0xFF5A0B33), ink]))),
          if (path.isEmpty)
            Align(alignment: AlignmentDirectional.centerEnd, child: Text(letter, style: TextStyle(fontSize: 150, height: 1, fontWeight: FontWeight.w700, color: Colors.white.withAlpha(28))))
          else ...[
            ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22, tileMode: TileMode.mirror),
              child: CachedNetworkImage(imageUrl: avatarUrl(path), fit: BoxFit.cover, memCacheWidth: 300),
            ),
            DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [pink.withAlpha(70), ink.withAlpha(150)]))),
          ],
        ]),
      ),
    );
  }

  Widget stat(int n, String label, [VoidCallback? onTap]) => Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(children: [
              Text('$n', style: const TextStyle(fontSize: 20, height: 1.2, fontWeight: FontWeight.w700)),
              Text(label, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ]),
          ),
        ),
      );

  Widget header(Json p, bool locked) {
    final scheme = Theme.of(context).colorScheme;
    final name = p['name'] as String, bio = p['bio'] as String, link = p['link'] as String;
    const pill = StadiumBorder();
    final filled = FilledButton.styleFrom(shape: pill, minimumSize: const Size.fromHeight(44));
    final soft = FilledButton.styleFrom(shape: pill, minimumSize: const Size.fromHeight(44), backgroundColor: scheme.surfaceContainerHighest, foregroundColor: scheme.onSurface);
    final divider = SizedBox(height: 30, child: VerticalDivider(width: 1, color: scheme.outlineVariant));
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          height: 202,
          child: Stack(alignment: Alignment.bottomCenter, children: [
            Positioned(top: 0, left: 0, right: 0, child: cover(p)),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(color: scheme.surface, borderRadius: BorderRadius.circular(42)),
              child: Avatar(p, size: 100),
            ),
          ]),
        ),
        const SizedBox(height: 10),
        if (name.isNotEmpty) Text(name, textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, height: 1.3, fontWeight: FontWeight.w700)),
        if (bio.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 0), child: Text(bio, textAlign: TextAlign.center, style: const TextStyle(height: 1.5))),
        if (link.isNotEmpty)
          Center(
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: ActionChip(
                shape: pill,
                avatar: const Icon(Icons.link_rounded, size: 18, color: pink),
                label: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 220), child: Text(link, textDirection: TextDirection.ltr, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: pink))),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: link));
                  toast(context, 'نُسخ الرابط');
                },
              ),
            ),
          ),
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(color: scheme.surfaceContainerHighest.withAlpha(150), borderRadius: BorderRadius.circular(20)),
          child: Row(children: [
            stat(total, 'منشور'),
            divider,
            stat(followers, 'متابِع', locked ? null : () => open(People(widget.userId, followers: true))),
            divider,
            stat(following, 'يتابع', locked ? null : () => open(People(widget.userId, followers: false))),
          ]),
        ),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: mine
                ? FilledButton(style: filled, onPressed: () => open(EditProfile(p)), child: const Text('تعديل الملف'))
                : FilledButton(style: state == null ? filled : soft, onPressed: follow, child: Text(state == 'active' ? 'إلغاء المتابعة' : state == 'pending' ? 'إلغاء الطلب' : 'متابعة')),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: mine
                ? FilledButton(style: soft, onPressed: () => open(Settings(p)), child: const Text('الخصوصية والأمان', maxLines: 1, overflow: TextOverflow.ellipsis))
                : FilledButton(style: soft, onPressed: () => openChat(context, p), child: const Text('رسالة')),
          ),
          const SizedBox(width: 8),
          IconButton.filledTonal(
              tooltip: 'مشاركة الملف',
              style: IconButton.styleFrom(backgroundColor: scheme.surfaceContainerHighest, foregroundColor: scheme.onSurface, fixedSize: const Size(44, 44)),
              onPressed: () => shareProfile(context, p),
              icon: const Icon(Icons.ios_share, size: 20)),
        ]),
        if (mine && requests > 0)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            leading: Badge(label: Text('$requests'), child: const Icon(Icons.person_add_alt)),
            title: const Text('طلبات المتابعة'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => open(const FollowRequests()),
          ),
        const SizedBox(height: 8),
        if (!locked && schema3) Highlights(widget.userId, version: revision),
      ]),
    );
  }
}

/// تبويبات تبقى مثبتة أعلى الشبكة، بمؤشر ينزلق
class _Tabs extends SliverPersistentHeaderDelegate {
  _Tabs(this.tabs, this.current, this.pick);
  final List<(int, IconData, String)> tabs;
  final int current;
  final ValueChanged<int> pick;

  @override
  double get minExtent => 50;
  @override
  double get maxExtent => 50;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final scheme = Theme.of(context).colorScheme;
    final at = tabs.indexWhere((t) => t.$1 == current);
    return ColoredBox(
      color: scheme.surface,
      child: Stack(fit: StackFit.expand, children: [
        Row(children: [
          for (final t in tabs)
            Expanded(
              child: Semantics(
                selected: t.$1 == current,
                button: true,
                child: Tooltip(
                  message: t.$3,
                  child: InkWell(onTap: () => pick(t.$1), child: SizedBox(height: 50, child: Icon(t.$2, color: t.$1 == current ? scheme.primary : scheme.onSurfaceVariant))),
                ),
              ),
            ),
        ]),
        AnimatedAlign(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: AlignmentDirectional(tabs.length < 2 ? 0 : -1 + 2 * at / (tabs.length - 1), 1),
          child: FractionallySizedBox(
            widthFactor: 1 / tabs.length,
            child: Center(heightFactor: 1, child: Container(width: 28, height: 3, decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(2)))),
          ),
        ),
      ]),
    );
  }

  @override
  bool shouldRebuild(_Tabs old) => old.current != current || old.tabs.length != tabs.length;
}
