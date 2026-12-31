import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'activity.dart';
import 'chat.dart';
import 'data.dart';
import 'ui.dart';
import 'live.dart';
import 'marks.dart';
import 'notify.dart';
import 'push.dart';
import 'camera.dart';
import 'editor.dart';
import 'media.dart';
import 'profile.dart';
import 'search.dart';
import 'social.dart';
import 'stories.dart';
import 'widgets.dart';

/// الضغط على تبويب مفتوح يعيده إلى أعلاه
final homeTop = ValueNotifier<int>(0);

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int tab = 0;
  int version = 0, reelsRound = 0;
  bool reelsOpened = false;
  Timer? beat;

  /// آخر ظهور ما دام التطبيق أمامي
  void touch() {
    if (live.foreground) sb.from('presence').upsert({'user_id': myId, 'seen_at': DateTime.now().toUtc().toIso8601String()}).then((_) {}).catchError((Object _) {});
  }

  @override
  void dispose() {
    beat?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    askNotifications();
    loadMarks();
    startPush(signedIn: true);
    touch();
    beat = Timer.periodic(const Duration(seconds: 60), (_) => touch());
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      Feed(key: ValueKey('feed$version'), onCreateStory: () => create('story')),
      const SearchScreen(),
      const SizedBox(),
      reelsOpened ? Reels(key: ValueKey('reels$version-$reelsRound')) : const SizedBox(),
      ProfileScreen(key: ValueKey('me$version'), userId: myId),
    ];
    return Scaffold(
      // تبقى الشاشات محفوظة فيكون التنقل فورياً
      body: IndexedStack(index: tab, children: [for (var i = 0; i < pages.length; i++) TabActive(active: i == tab, child: pages[i])]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
        onDestinationSelected: (i) {
          if (i == 2) {
            create('post');
            return;
          }
          if (i == 3) muted.value = false;
          if (i == tab && i == 0) homeTop.value++;
          setState(() {
            if (i == 3) {
              if (tab == 3) reelsRound++;
              reelsOpened = true;
            }
            tab = i;
          });
        },
        destinations: [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'الرئيسية'),
          NavigationDestination(icon: Icon(Icons.search), label: 'البحث'),
          NavigationDestination(icon: Icon(Icons.add_box_outlined), label: 'نشر'),
          NavigationDestination(icon: Icon(Icons.smart_display_outlined), selectedIcon: Icon(Icons.smart_display), label: 'المقاطع'),
          NavigationDestination(
            tooltip: '',
            label: 'ملفي',
            // ضغطة مطوّلة على صورتك: تبديل الحساب
            icon: GestureDetector(onLongPress: () => showAccounts(context), child: MyAvatar(selected: tab == 4)),
          ),
        ],
      ),
    );
  }

  Future<void> create(String kind) async {
    final shot = await openCamera(context, kind: kind);
    if (shot == null || !mounted) return;
    final done = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => Editor(shot.file, video: shot.video, kind: shot.kind)));
    if (done == true && mounted) {
      setState(() {
        version++;
        tab = 0;
      });
    }
  }
}

class Feed extends StatefulWidget {
  const Feed({super.key, required this.onCreateStory});
  final VoidCallback onCreateStory;

  @override
  State<Feed> createState() => _FeedState();
}

class _FeedState extends State<Feed> {
  List<Json>? posts;
  bool more = false, loadingMore = false;
  String? oldest;
  List<String> feedIds = [];
  Json? me;
  bool failed = false;
  int unreadMessages = 0, unreadNotes = 0;
  late final RealtimeChannel notes;
  late final List<StreamSubscription<Object?>> feeds;
  Timer? countWait;
  bool counted = false;
  final scroll = ScrollController();

  void toTop() {
    if (!scroll.hasClients) return;
    if (scroll.offset > 10) {
      scroll.animateTo(0, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
    } else {
      load();
    }
  }

  @override
  void initState() {
    super.initState();
    notes = watch('notifications', 'user_id', counts);
    feeds = [live.messages.listen((_) => countSoon()), live.gone.listen((_) => countSoon()), live.resync.listen((_) => countSoon())];
    load();
    counts();
    homeTop.addListener(toTop);
    hiddenChanged.addListener(load);
  }

  @override
  void dispose() {
    sb.removeChannel(notes);
    for (final s in feeds) {
      s.cancel();
    }
    countWait?.cancel();
    homeTop.removeListener(toTop);
    hiddenChanged.removeListener(load);
    scroll.dispose();
    super.dispose();
  }

  void countSoon() {
    countWait?.cancel();
    countWait = Timer(const Duration(milliseconds: 300), counts);
  }

  Future<void> counts() async {
    try {
      final chats = await sb.rpc<List<dynamic>>('my_chats');
      final asked = {...await sb.rpc<List<dynamic>>('chat_requests')};
      final silent = schema3 ? await sb.from('chat_prefs').select('other_id').eq('user_id', myId).eq('muted', true) : <Json>[];
      final quiet = {for (final q in silent) q['other_id']};
      var m = 0;
      for (final r in chats) {
        final peer = (r as Map)['peer'];
        if (!quiet.contains(peer) && !asked.contains(peer)) m += (r['unread'] as num).toInt();
      }
      final n = await sb.from('notifications').select('id, type').eq('user_id', myId).eq('read', false).order('created_at', ascending: false);
      if (!mounted) return;
      if (counted && n.length > unreadNotes && (live.foreground || !pushReady) && await wanted(n.first['type'] as String)) {
        notify('activity', 'Take time', 'لديك إشعار جديد');
      }
      if (!mounted) return;
      counted = true;
      setState(() {
        unreadMessages = m;
        unreadNotes = n.length;
      });
    } catch (_) {}
  }

  /// هل فعّلت تنبيهات هذا النوع؟
  Future<bool> wanted(String type) async {
    final column = switch (type) {
      'like' || 'comment_like' => 'likes',
      'comment' || 'reply' => 'comments',
      'mention' => 'mentions',
      'follow' || 'request' || 'accepted' => 'follows',
      _ => null,
    };
    if (column == null) return true;
    final p = await sb.from('notify_prefs').select().eq('user_id', myId).maybeSingle();
    return p?[column] != false;
  }

  Widget action(IconData icon, int count, Widget screen) => IconButton(
        onPressed: () async {
          await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
          await counts();
        },
        icon: Badge(isLabelVisible: count > 0, label: Text('$count'), child: Icon(icon)),
      );

  Future<void> load() async {
    try {
      final ids = [...await followingIds(), myId];
      await loadHidden();
      final results = await Future.wait<dynamic>([
        page(ids),
        refreshStories(ids),
        sb.from('profiles').select().eq('id', myId).single(),
      ]);
      if (!mounted) return;
      setState(() {
        feedIds = ids;
        final first = results[0] as ({List<Json> items, bool more, String? oldest});
        posts = first.items;
        more = first.more;
        oldest = first.oldest;
        me = results[2] as Json;
        failed = false;
      });
    } catch (e) {
      if (mounted) setState(() => failed = true);
    }
  }

  /// عشرة منشورات في كل مرة، ومعها ما أعاد المتابَعون نشره في نفس الفترة
  Future<({List<Json> items, bool more, String? oldest})> page(List<String> ids, [String? before]) async {
    var q = sb.from('posts').select(postColumns).inFilter('author', ids).inFilter('kind', ['post', 'reel']).eq('archived', false);
    if (before != null) q = q.lt('created_at', before);
    final own = await q.order('created_at', ascending: false).limit(10);
    final full = own.length == 10;
    final last = own.isEmpty ? null : own.last['created_at'] as String;
    final items = [for (final p in own) if (!scheduled(p) && !unwanted(p)) {...p, 'feed_at': p['created_at']}];
    try {
      var r = sb.from('reposts').select('created_at, profile:profiles(username), post:posts($postColumns)').inFilter('user_id', ids);
      if (before != null) r = r.lt('created_at', before);
      if (full) r = r.gte('created_at', last!);
      for (final row in await r.order('created_at', ascending: false).limit(20)) {
        final p = row['post'];
        if (p is! Map || p['archived'] == true || unwanted(p.cast<String, dynamic>())) continue;
        if (items.any((x) => x['id'] == p['id'])) continue;
        items.add({...p.cast<String, dynamic>(), 'reposter': (row['profile'] as Map)['username'], 'feed_at': row['created_at']});
      }
    } catch (_) {}
    items.sort((a, b) => DateTime.parse(b['feed_at'] as String).compareTo(DateTime.parse(a['feed_at'] as String)));
    return (items: items, more: full, oldest: last);
  }

  Future<void> next() async {
    if (loadingMore || !more || posts == null || oldest == null) return;
    loadingMore = true;
    try {
      final result = await page(feedIds, oldest);
      if (mounted) {
        final have = {for (final p in posts!) p['id']};
        setState(() {
          posts = [...posts!, for (final p in result.items) if (!have.contains(p['id'])) p];
          more = result.more;
          oldest = result.oldest;
        });
      }
    } catch (_) {}
    loadingMore = false;
  }

  @override
  Widget build(BuildContext context) {
    Widget bubble(Json profile, String label, List<Json>? list) => GestureDetector(
          onTap: list == null ? widget.onCreateStory : () => openStory(context, list),
          onLongPress: profile['id'] == myId ? widget.onCreateStory : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Stack(clipBehavior: Clip.none, children: [
                IgnorePointer(child: Avatar(profile, size: 60)),
                if (profile['id'] == myId)
                  Positioned(
                    bottom: -2,
                    left: -2,
                    child: GestureDetector(
                      onTap: widget.onCreateStory,
                      child: const CircleAvatar(radius: 11, backgroundColor: Color(0xFFF50263), child: Icon(Icons.add, size: 16, color: Colors.white)),
                    ),
                  ),
              ]),
              const SizedBox(height: 4),
              Text(label, style: const TextStyle(fontSize: 12)),
            ]),
          ),
        );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Take time', textDirection: TextDirection.ltr, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 26, letterSpacing: 1)),
        actions: [
          action(Icons.favorite_border, unreadNotes, const Activity()),
          action(Icons.send_outlined, unreadMessages, const Inbox()),
        ],
      ),
      body: posts == null
          ? (failed ? Waiting(failed: true, retry: load) : const Skeleton.feed())
          : RefreshIndicator(
              onRefresh: load,
              child: ListView.builder(
                controller: scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: posts!.length + 1,
                itemBuilder: (context, i) {
                  if (i >= posts!.length - 2) Future.microtask(next);
                  if (i > 0) return PostCard(posts![i - 1], key: ValueKey(posts![i - 1]['id']), onChanged: load);
                  return Column(children: [
                    SizedBox(
                      height: 100,
                      child: ListenableBuilder(
                        listenable: Listenable.merge([activeStories, seenStories]),
                        builder: (context, _) {
                          final byAuthor = activeStories.value;
                          bool seen(String id) => byAuthor[id]!.every((s) => seenStories.value.contains(s['id']));
                          // من أتابعهم فقط، وغير المشاهَد أولاً
                          final others = [for (final id in feedIds) if (id != myId && byAuthor[id] != null && !mutedStories.contains(id)) id];
                          final order = [...others.where((id) => !seen(id)), ...others.where(seen)];
                          homeStories = [if (byAuthor[myId] != null) myId, ...order];
                          return ListView(scrollDirection: Axis.horizontal, children: [
                            bubble(me!, byAuthor[myId] == null ? 'أضف قصة' : 'قصتك', byAuthor[myId]),
                            for (final id in order) bubble(byAuthor[id]!.first['profile'] as Json, (byAuthor[id]!.first['profile'] as Json)['username'] as String, byAuthor[id]),
                          ]);
                        },
                      ),
                    ),
                    const Divider(height: 1),
                    if (posts!.isEmpty) const Empty(Icons.photo_library_outlined, 'لا توجد منشورات بعد', hint: 'تابع أشخاصاً من البحث، أو انشر أول صورة لك بزر + في الأسفل'),
                  ]);
                },
              ),
            ),
    );
  }
}

class Reels extends StatefulWidget {
  const Reels({super.key});

  @override
  State<Reels> createState() => _ReelsState();
}

class _ReelsState extends State<Reels> {
  static const batch = 15;
  List<Json> list = [];
  bool loading = false, loaded = false, end = false;
  Object? error;
  String? before;

  @override
  void initState() {
    super.initState();
    hiddenChanged.addListener(prune);
    load();
  }

  Future<void> load({bool reset = false}) async {
    if (loading || (end && !reset)) return;
    loading = true;
    try {
      await loadHidden();
      var cursor = reset ? null : before;
      var done = false;
      final fresh = <Json>[];
      for (var round = 0; round < 6 && fresh.length < 4 && !done; round++) {
        var q = sb.from('posts').select(postColumns).eq('kind', 'reel').eq('archived', false);
        if (cursor != null) q = q.lt('created_at', cursor);
        final rows = await q.order('created_at', ascending: false).limit(batch);
        fresh.addAll([for (final p in rows) if (!scheduled(p) && !unwanted(p)) p]);
        if (rows.isNotEmpty) cursor = rows.last['created_at'] as String;
        done = rows.length < batch;
      }
      if (!mounted) return;
      final first = reset || !loaded;
      setState(() {
        list = reset ? fresh : [...list, ...fresh];
        before = cursor;
        end = done;
        loaded = true;
        error = null;
      });
      if (first && list.length > 1) preloadVideo(list[1]);
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      loading = false;
    }
  }

  void prune() {
    if (mounted) setState(() => list = [for (final p in list) if (!unwanted(p)) p]);
  }

  @override
  void dispose() {
    hiddenChanged.removeListener(prune);
    super.dispose();
  }

  void onPage(int i) {
    if (i + 1 < list.length) preloadVideo(list[i + 1]);
    if (i >= list.length - 4) load();
  }

  Widget body() {
    if (!loaded && error != null) return Waiting(failed: true, retry: load);
    if (!loaded) return const Center(child: CircularProgressIndicator());
    if (list.isEmpty) return const Empty(Icons.smart_display_outlined, 'لا توجد مقاطع بعد', hint: 'أول فيديو تنشره يظهر هنا', color: Colors.white);
    return PageView.builder(
      scrollDirection: Axis.vertical,
      onPageChanged: onPage,
      itemCount: list.length,
      itemBuilder: (_, i) => ReelPage(list[i], key: ValueKey(list[i]['id']), onChanged: () => load(reset: true)),
    );
  }

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: ColoredBox(color: Colors.black, child: SafeArea(bottom: false, child: body())),
      );
}

class ReelPage extends StatefulWidget {
  const ReelPage(this.post, {super.key, required this.onChanged});
  final Json post;
  final VoidCallback onChanged;

  @override
  State<ReelPage> createState() => _ReelPageState();
}

class _ReelPageState extends State<ReelPage> with Likes<ReelPage> {
  @override
  Json get post => widget.post;
  bool wide = false;
  bool? following;

  @override
  void initState() {
    super.initState();
    if (post['author'] != myId) {
      sb.from('follows').select().eq('follower', myId).eq('following', post['author'] as String).maybeSingle().then((r) {
        if (mounted) setState(() => following = r != null);
      }).catchError((Object _) {});
    }
  }

  Future<void> follow() async {
    final author = post['profile'] as Json;
    final ok = await attempt(context, () => sb.from('follows').insert({
          'follower': myId,
          'following': post['author'],
          'status': author['is_private'] == true ? 'pending' : 'active',
        }));
    if (ok && mounted) setState(() => following = true);
  }

  Widget side(IconData icon, String label, VoidCallback onTap, [Color color = Colors.white]) => Column(children: [
        IconButton(onPressed: onTap, icon: Icon(icon, color: color, size: 30, shadows: const [Shadow(blurRadius: 8)])),
        if (label.isNotEmpty) Text(label, style: const TextStyle(color: Colors.white, shadows: [Shadow(blurRadius: 6)])),
        const SizedBox(height: 6),
      ]);

  @override
  Widget build(BuildContext context) {
    final author = post['profile'] as Json;
    final caption = post['caption'] as String;
    return Stack(fit: StackFit.expand, children: [
      HeartTap(
        onDoubleTap: () {
          if (!liked) like();
        },
        child: ViewCounter(post, child: Media(post, tapToPause: true, fit: wide ? BoxFit.contain : BoxFit.cover, onRatio: (r) {
          if (mounted && wide != (r > .8)) setState(() => wide = r > .8);
        })),
      ),
      Positioned(
        left: 6,
        bottom: 24,
        child: Column(children: [
          side(liked ? Icons.favorite : Icons.favorite_border, hideLikes ? '' : '$likes', like, liked ? const Color(0xFFFF2D55) : Colors.white),
          if (post['comments_off'] != true) side(Icons.mode_comment_outlined, '${post['comment_count']}', () async {
            await openComments(context, post);
            if (mounted) setState(() {});
          }),
          if (post['allow_share'] != false || post['author'] == myId) side(Icons.send_outlined, '', () => sharePost(context, post)),
          if (post['author'] != myId && post['allow_repost'] != false) MarkButton.repost(post, color: Colors.white, size: 30),
          MarkButton.save(post, color: Colors.white, size: 30),
          const MuteButton(),
          PopupMenuButton<String>(
            iconColor: Colors.white,
            onSelected: (v) => postAction(context, post, v, widget.onChanged),
            itemBuilder: (_) => postMenu(post),
          ),
        ]),
      ),
      Positioned(
        bottom: 24,
        right: 12,
        left: 76,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            GestureDetector(onTap: () => openProfile(context, post['author'] as String), child: Avatar(author, size: 36)),
            const SizedBox(width: 8),
            Flexible(child: Text(author['username'] as String, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, shadows: [Shadow(blurRadius: 6)]))),
            if (following == false) ...[
              const SizedBox(width: 10),
              OutlinedButton(onPressed: follow, style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white70)), child: const Text('متابعة')),
            ],
          ]),
          if (((post['location'] as String?) ?? '').isNotEmpty) Text('📍 ${post['location']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12)),
          if (post['ai_label'] == true) const Text('أُنشئ بالذكاء الاصطناعي', style: TextStyle(color: Colors.white70, fontSize: 12)),
          if (caption.isNotEmpty) RichCaption(caption, style: const TextStyle(color: Colors.white, shadows: [Shadow(blurRadius: 6)])),
        ]),
      ),
    ]);
  }
}

class MyAvatar extends StatefulWidget {
  const MyAvatar({super.key, required this.selected});
  final bool selected;

  @override
  State<MyAvatar> createState() => _MyAvatarState();
}

class _MyAvatarState extends State<MyAvatar> {
  Json me = {};

  @override
  void initState() {
    super.initState();
    sb.from('profiles').select().eq('id', myId).single().then((r) {
      if (mounted) setState(() => me = r);
    }).catchError((Object _) {});
  }

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(width: 2, color: widget.selected ? Theme.of(context).colorScheme.onSurface : Colors.transparent),
        ),
        child: Avatar(me, size: 26, story: false),
      );
}
