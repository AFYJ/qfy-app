import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'activity.dart';
import 'chat.dart';
import 'data.dart';
import 'media.dart';
import 'profile.dart';
import 'search.dart';
import 'widgets.dart';

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int tab = 0;
  int version = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      Feed(key: ValueKey('feed$version'), onCreateStory: () => create('story')),
      const SearchScreen(),
      const SizedBox(),
      tab == 3 ? Reels(key: ValueKey('reels$version')) : const SizedBox(),
      ProfileScreen(key: ValueKey('me$version'), userId: myId),
    ];
    return Scaffold(
      // تبقى الشاشات محفوظة فيكون التنقل فورياً
      body: IndexedStack(index: tab, children: [for (var i = 0; i < pages.length; i++) TabActive(active: i == tab, child: pages[i])]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
        onDestinationSelected: (i) => i == 2 ? choose() : setState(() => tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'الرئيسية'),
          NavigationDestination(icon: Icon(Icons.search), label: 'البحث'),
          NavigationDestination(icon: Icon(Icons.add_box_outlined), label: 'نشر'),
          NavigationDestination(icon: Icon(Icons.smart_display_outlined), selectedIcon: Icon(Icons.smart_display), label: 'المقاطع'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'ملفي'),
        ],
      ),
    );
  }

  Future<void> choose() async {
    final kind = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final k in const [('post', 'منشور', Icons.photo_outlined), ('story', 'قصة', Icons.auto_awesome), ('reel', 'مقطع قصير', Icons.smart_display_outlined)])
            ListTile(leading: Icon(k.$3), title: Text(k.$2), onTap: () => Navigator.pop(context, k.$1)),
        ]),
      ),
    );
    if (kind != null) await create(kind);
  }

  Future<void> create(String kind) async {
    final source = await showModalBottomSheet<(ImageSource, bool)>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (kind != 'reel') ListTile(leading: const Icon(Icons.photo_camera), title: const Text('التقاط صورة'), onTap: () => Navigator.pop(context, (ImageSource.camera, false))),
          ListTile(leading: const Icon(Icons.videocam), title: const Text('تسجيل فيديو'), onTap: () => Navigator.pop(context, (ImageSource.camera, true))),
          if (kind != 'reel') ListTile(leading: const Icon(Icons.image), title: const Text('صورة من المعرض'), onTap: () => Navigator.pop(context, (ImageSource.gallery, false))),
          ListTile(leading: const Icon(Icons.video_library), title: const Text('فيديو من المعرض'), onTap: () => Navigator.pop(context, (ImageSource.gallery, true))),
        ]),
      ),
    );
    if (source == null) return;
    final picker = ImagePicker();
    final file = source.$2
        ? await picker.pickVideo(source: source.$1, maxDuration: const Duration(seconds: 60))
        : await picker.pickImage(source: source.$1, maxWidth: 1440, maxHeight: 1920, imageQuality: 85);
    if (file == null || !mounted) return;
    if (await File(file.path).length() > 50 * 1024 * 1024) {
      if (mounted) toast(context, 'الملف أكبر من 50 ميغابايت');
      return;
    }
    if (!mounted) return;
    final done = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => Preview(File(file.path), video: source.$2, kind: kind)));
    if (done == true && mounted) {
      setState(() {
        version++;
        tab = 0;
      });
      toast(context, 'تم النشر');
    }
  }
}

class Preview extends StatefulWidget {
  const Preview(this.file, {super.key, required this.video, required this.kind});
  final File file;
  final bool video;
  final String kind;

  @override
  State<Preview> createState() => _PreviewState();
}

class _PreviewState extends State<Preview> {
  final caption = TextEditingController();
  bool busy = false;

  Future<void> send() async {
    setState(() => busy = true);
    final ok = await attempt(context, () => publish(file: widget.file, video: widget.video, kind: widget.kind, caption: caption.text.trim()));
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('معاينة')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          SizedBox(
            height: 380,
            child: widget.video ? const Center(child: Icon(Icons.movie, size: 80)) : Image.file(widget.file, fit: BoxFit.contain),
          ),
          const SizedBox(height: 16),
          TextField(controller: caption, maxLength: 2200, maxLines: 3, minLines: 1, decoration: const InputDecoration(labelText: 'الوصف والهاشتاكات', border: OutlineInputBorder())),
          FilledButton(onPressed: busy ? null : send, child: Text(busy ? 'جارٍ النشر…' : 'نشر')),
        ]),
      );
}

class Feed extends StatefulWidget {
  const Feed({super.key, required this.onCreateStory});
  final VoidCallback onCreateStory;

  @override
  State<Feed> createState() => _FeedState();
}

class _FeedState extends State<Feed> {
  List<Json>? posts, stories;
  Json? me;
  bool failed = false;
  int unreadMessages = 0, unreadNotes = 0;
  late final List<RealtimeChannel> channels;

  @override
  void initState() {
    super.initState();
    channels = [watch('messages', 'recipient', counts), watch('notifications', 'user_id', counts)];
    load();
    counts();
  }

  @override
  void dispose() {
    for (final c in channels) {
      sb.removeChannel(c);
    }
    super.dispose();
  }

  Future<void> counts() async {
    try {
      final m = await sb.from('messages').select('id').eq('recipient', myId).isFilter('read_at', null);
      final n = await sb.from('notifications').select('id').eq('user_id', myId).eq('read', false);
      if (!mounted) return;
      setState(() {
        unreadMessages = m.length;
        unreadNotes = n.length;
      });
    } catch (_) {}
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
      final since = DateTime.now().toUtc().subtract(const Duration(hours: 24)).toIso8601String();
      final results = await Future.wait<dynamic>([
        sb.from('posts').select(postColumns).inFilter('author', ids).inFilter('kind', ['post', 'reel']).eq('archived', false).order('created_at', ascending: false).limit(30),
        sb.from('posts').select(postColumns).inFilter('author', ids).eq('kind', 'story').gt('created_at', since).order('created_at', ascending: true),
        sb.from('profiles').select().eq('id', myId).single(),
      ]);
      if (!mounted) return;
      setState(() {
        posts = results[0] as List<Json>;
        stories = results[1] as List<Json>;
        me = results[2] as Json;
        failed = false;
      });
    } catch (e) {
      if (mounted) setState(() => failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final byAuthor = <String, List<Json>>{};
    for (final s in stories ?? <Json>[]) {
      byAuthor.putIfAbsent(s['author'] as String, () => []).add(s);
    }
    Widget bubble(Json profile, String label, List<Json>? list) => GestureDetector(
          onTap: list == null
              ? widget.onCreateStory
              : () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => StoryViewer(list))),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Avatar(profile, size: 60, ring: list != null),
              const SizedBox(height: 4),
              Text(label, style: const TextStyle(fontSize: 12)),
            ]),
          ),
        );
    return Scaffold(
      appBar: AppBar(
        title: const Text('QFY', textDirection: TextDirection.ltr, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 26, letterSpacing: 1)),
        actions: [
          action(Icons.favorite_border, unreadNotes, const Activity()),
          action(Icons.send_outlined, unreadMessages, const Inbox()),
        ],
      ),
      body: posts == null
          ? Center(child: failed ? FilledButton(onPressed: load, child: const Text('إعادة المحاولة')) : const CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: load,
              child: ListView.builder(
                itemCount: posts!.length + 1,
                itemBuilder: (context, i) {
                  if (i > 0) return PostCard(posts![i - 1], key: ValueKey(posts![i - 1]['id']), onChanged: load);
                  return Column(children: [
                    SizedBox(
                      height: 100,
                      child: ListView(scrollDirection: Axis.horizontal, children: [
                        bubble(me!, byAuthor[myId] == null ? 'أضف قصة' : 'قصتك', byAuthor[myId]),
                        for (final e in byAuthor.entries)
                          if (e.key != myId) bubble(e.value.first['profile'] as Json, (e.value.first['profile'] as Json)['username'] as String, e.value),
                      ]),
                    ),
                    const Divider(height: 1),
                    if (posts!.isEmpty) const Padding(padding: EdgeInsets.all(40), child: Text('تابع أشخاصاً من البحث لتظهر منشوراتهم هنا', textAlign: TextAlign.center)),
                  ]);
                },
              ),
            ),
    );
  }
}

class StoryViewer extends StatefulWidget {
  const StoryViewer(this.stories, {super.key});
  final List<Json> stories;

  @override
  State<StoryViewer> createState() => _StoryViewerState();
}

class _StoryViewerState extends State<StoryViewer> with SingleTickerProviderStateMixin {
  int index = 0;
  late final AnimationController timer = AnimationController(vsync: this, duration: const Duration(seconds: 8));

  @override
  void initState() {
    super.initState();
    timer.addStatusListener((s) {
      if (s == AnimationStatus.completed) go(1);
    });
    show();
  }

  void show() {
    timer.duration = const Duration(seconds: 8);
    timer.forward(from: 0);
    final s = widget.stories[index];
    if (s['author'] != myId) {
      sb.from('views').upsert({'post_id': s['id'], 'user_id': myId}, onConflict: 'post_id,user_id', ignoreDuplicates: true).then((_) {}).catchError((Object _) {});
    }
  }

  void go(int step) {
    final next = index + step;
    if (next >= widget.stories.length) {
      Navigator.pop(context);
      return;
    }
    setState(() => index = next < 0 ? 0 : next);
    show();
  }

  @override
  void dispose() {
    timer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.stories[index];
    final author = s['profile'] as Json;
    final width = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(toolbarHeight: 0, backgroundColor: Colors.black, systemOverlayStyle: SystemUiOverlayStyle.light),
      body: SafeArea(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => go(d.globalPosition.dx > width / 2 ? -1 : 1),
          onLongPressStart: (_) => timer.stop(),
          onLongPressEnd: (_) => timer.forward(),
          child: Stack(children: [
            Positioned.fill(
              child: IgnorePointer(
                child: Media(s, key: ValueKey(s['id']), fit: BoxFit.contain, onDuration: (d) {
                  timer.duration = d;
                  timer.forward(from: 0);
                }),
              ),
            ),
            Column(children: [
              AnimatedBuilder(animation: timer, builder: (_, __) => LinearProgressIndicator(value: (index + timer.value) / widget.stories.length, minHeight: 3)),
              ListTile(
                leading: Avatar(author),
                title: Text(author['username'] as String, style: const TextStyle(color: Colors.white)),
                subtitle: s['author'] == myId ? Text('${s['view_count']} مشاهدة', style: const TextStyle(color: Colors.white70)) : null,
                trailing: IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, color: Colors.white)),
              ),
              const Spacer(),
              if ((s['caption'] as String).isNotEmpty) Padding(padding: const EdgeInsets.all(20), child: Text(s['caption'] as String, style: const TextStyle(color: Colors.white, fontSize: 16))),
            ]),
          ]),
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
  late Future<List<Json>> list = load();

  Future<List<Json>> load() =>
      sb.from('posts').select(postColumns).eq('kind', 'reel').eq('archived', false).order('created_at', ascending: false).limit(30);

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: ColoredBox(
          color: Colors.black,
          child: SafeArea(
            bottom: false,
            child: FutureBuilder<List<Json>>(
              future: list,
              builder: (context, s) {
                if (s.hasError) return Center(child: Text(errorText(s.error!), style: const TextStyle(color: Colors.white)));
                if (!s.hasData) return const Center(child: CircularProgressIndicator());
                if (s.data!.isEmpty) return const Center(child: Text('لا توجد مقاطع بعد', style: TextStyle(color: Colors.white)));
                return PageView(scrollDirection: Axis.vertical, children: [
                  for (final p in s.data!) ReelPage(p, key: ValueKey(p['id']), onChanged: () => setState(() => list = load())),
                ]);
              },
            ),
          ),
        ),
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
      GestureDetector(
        onDoubleTap: () {
          if (!liked) like();
        },
        child: Media(post, fit: wide ? BoxFit.contain : BoxFit.cover, onRatio: (r) {
          if (mounted && wide != (r > .8)) setState(() => wide = r > .8);
        }),
      ),
      Positioned(
        left: 6,
        bottom: 24,
        child: Column(children: [
          side(liked ? Icons.favorite : Icons.favorite_border, hideLikes ? '' : '$likes', like, liked ? const Color(0xFFFF2D55) : Colors.white),
          side(Icons.mode_comment_outlined, '${post['comment_count']}', () => openComments(context, post)),
          side(Icons.send_outlined, '', () => sharePost(context, post)),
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
          if (caption.isNotEmpty) Text(caption, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, shadows: [Shadow(blurRadius: 6)])),
        ]),
      ),
    ]);
  }
}
