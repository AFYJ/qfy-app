import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'data.dart';
import 'media.dart';
import 'profile.dart';
import 'social.dart';
import 'ui.dart';
import 'widgets.dart';

/// سجل البحث على هذا الهاتف، لكل حساب وحده
String get _key => 'searches_$myId';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, this.initial = ''});
  final String initial;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  static const batch = 30;
  late final input = TextEditingController(text: widget.initial);
  final focus = FocusNode();
  Timer? wait;
  late String query = widget.initial;
  bool loading = false, exploring = false, exploreEnd = false, exploreFailed = false;
  List<String> history = [];
  List<Json> people = [], posts = [], reels = [], tags = [], explore = [];
  String? before;

  @override
  void initState() {
    super.initState();
    focus.addListener(() => setState(() {}));
    SharedPreferences.getInstance().then((p) {
      if (mounted) setState(() => history = p.getStringList(_key) ?? []);
    });
    if (query.isNotEmpty) search(query);
    hiddenChanged.addListener(prune);
    more();
  }

  @override
  void dispose() {
    wait?.cancel();
    hiddenChanged.removeListener(prune);
    input.dispose();
    focus.dispose();
    super.dispose();
  }

  void prune() {
    if (mounted) setState(() => explore = [for (final x in explore) if (!unwanted(x)) x]);
  }

  Future<void> keep(List<String> next) async {
    setState(() => history = next);
    await (await SharedPreferences.getInstance()).setStringList(_key, next);
  }

  void remember() {
    final q = query.trim();
    if (q.isNotEmpty) keep([q, ...history.where((h) => h != q)].take(15).toList());
  }

  Future<void> more({bool reset = false}) async {
    if (exploring || (exploreEnd && !reset)) return;
    exploring = true;
    try {
      await loadHidden();
      var q = sb.from('posts').select(postColumns).inFilter('kind', ['post', 'reel']).eq('archived', false).neq('author', myId);
      if (!reset && before != null) q = q.lt('created_at', before!);
      final rows = await q.order('created_at', ascending: false).limit(batch);
      if (!mounted) return;
      final have = {if (!reset) for (final x in explore) x['id']};
      final fresh = [for (final x in rows) if (!scheduled(x) && !unwanted(x) && !have.contains(x['id'])) x];
      setState(() {
        explore = reset ? fresh : [...explore, ...fresh];
        if (rows.isNotEmpty) before = rows.last['created_at'] as String;
        exploreEnd = rows.length < batch;
        exploreFailed = false;
      });
    } catch (_) {
      if (mounted) setState(() => exploreFailed = explore.isEmpty);
    } finally {
      exploring = false;
    }
    // بعد الإخفاء قد يبقى القليل فلا يمكن السحب لطلب المزيد
    if (mounted && !exploreFailed && !exploreEnd && explore.length < 12) Future.microtask(more);
  }

  Future<void> search(String text) async {
    setState(() {
      query = text;
      loading = text.trim().isNotEmpty;
    });
    if (!loading) return;
    await attempt(context, () async {
      await loadHidden();
      final tagged = text.trim().startsWith('#');
      final r = await Future.wait<dynamic>([
        tagged ? Future.value(<Json>[]) : sb.rpc<List<dynamic>>('search_people', params: {'q': text}),
        sb.rpc<List<dynamic>>('search_posts', params: {'q': text, 'want': 'post'}).select(postColumns),
        sb.rpc<List<dynamic>>('search_posts', params: {'q': text, 'want': 'reel'}).select(postColumns),
        sb.rpc<List<dynamic>>('search_tags', params: {'q': text}),
      ]);
      if (!mounted || query != text) return;
      List<Json> rows(Object v) => [for (final x in v as List) (x as Map).cast<String, dynamic>()];
      List<Json> wanted(Object v) => [for (final x in rows(v)) if (!unwanted(x)) x];
      setState(() {
        people = rows(r[0]);
        posts = wanted(r[1]);
        reels = wanted(r[2]);
        tags = rows(r[3]);
      });
    });
    if (mounted && query == text) setState(() => loading = false);
  }

  void choose(String text) {
    input.text = text;
    focus.unfocus();
    search(text);
  }

  Widget recent() => ListView(children: [
        ListTile(
          title: const Text('عمليات البحث الأخيرة', style: TextStyle(fontWeight: FontWeight.w700)),
          trailing: TextButton(onPressed: () => keep([]), child: const Text('مسح الكل')),
        ),
        for (final h in history)
          ListTile(
            leading: const Icon(Icons.history),
            title: Text(h),
            trailing: IconButton(tooltip: 'حذف', icon: const Icon(Icons.close), onPressed: () => keep([...history]..remove(h))),
            onTap: () => choose(h),
          ),
      ]);

  Widget grid(List<Json> list) => list.isEmpty
      ? (loading ? const SizedBox() : const Empty(Icons.search_off, 'لا توجد نتائج'))
      : CustomScrollView(slivers: [PostGrid(list)]);

  Widget results() {
    final tagged = query.trim().startsWith('#');
    return DefaultTabController(
      key: ValueKey(tagged),
      length: 4,
      initialIndex: tagged ? 1 : 0,
      child: Column(children: [
        const TabBar(tabs: [Tab(text: 'حسابات'), Tab(text: 'منشورات'), Tab(text: 'مقاطع'), Tab(text: 'وسوم')]),
        SizedBox(height: 3, child: loading ? const LinearProgressIndicator() : null),
        Expanded(
          child: Listener(
            onPointerDown: (_) => remember(),
            child: TabBarView(children: [
              people.isEmpty
                  ? (loading ? const SizedBox() : const Empty(Icons.search_off, 'لا توجد حسابات', hint: 'جرّب اسم المستخدم'))
                  : ListView(children: [
                      for (final u in people)
                        ListTile(
                          leading: Avatar(u),
                          title: Text(u['username'] as String),
                          subtitle: Text([u['name'], u['bio']].where((v) => (v as String? ?? '').isNotEmpty).join('\n'), maxLines: 2, overflow: TextOverflow.ellipsis),
                          trailing: FollowButton(u, key: ValueKey(u['id'])),
                          onTap: () => openProfile(context, u['id'] as String),
                        ),
                    ]),
              grid(posts),
              grid(reels),
              tags.isEmpty
                  ? (loading ? const SizedBox() : const Empty(Icons.tag, 'لا توجد وسوم'))
                  : ListView(children: [
                      for (final t in tags)
                        ListTile(leading: const Icon(Icons.tag), title: Text(t['tag'] as String), subtitle: Text('${t['uses']} منشور'), onTap: () => choose('#${t['tag']}')),
                    ]),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget discover() => NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.metrics.axis == Axis.vertical && n.metrics.extentAfter < 600) more();
          return false;
        },
        child: RefreshIndicator(
          onRefresh: () => more(reset: true),
          child: CustomScrollView(physics: const AlwaysScrollableScrollPhysics(), slivers: [
            const SliverToBoxAdapter(child: Suggestions()),
            if (exploreFailed) SliverToBoxAdapter(child: Waiting(failed: true, retry: () => more(reset: true))),
            SliverList.builder(itemCount: (explore.length / 6).ceil(), itemBuilder: (_, i) => Mosaic(explore.skip(i * 6).take(6).toList(), flip: i.isOdd)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: TextField(
            controller: input,
            focusNode: focus,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'ابحث عن حساب أو #وسم',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: query.isEmpty && !focus.hasFocus
                  ? null
                  : IconButton(
                      tooltip: 'مسح',
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        wait?.cancel();
                        input.clear();
                        focus.unfocus();
                        search('');
                      },
                    ),
            ),
            onSubmitted: (v) {
              search(v);
              remember();
            },
            onChanged: (v) {
              wait?.cancel();
              wait = Timer(const Duration(milliseconds: 350), () => search(v));
            },
          ),
        ),
        body: query.trim().isNotEmpty ? results() : (focus.hasFocus && history.isNotEmpty ? recent() : discover()),
      );
}

/// ستة مربعات: واحد كبير وبجانبه اثنان، ثم ثلاثة
class Mosaic extends StatelessWidget {
  const Mosaic(this.items, {super.key, this.flip = false});
  final List<Json> items;
  final bool flip;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final side = (box.maxWidth - 4) / 3;
        Widget tile(int i, double size) => SizedBox(
              width: size,
              height: size,
              child: i < items.length ? GestureDetector(key: ValueKey(items[i]['id']), onTap: () => openPost(context, items[i]), child: PostThumb(items[i])) : null,
            );
        final big = tile(0, side * 2 + 2);
        final small = Column(children: [tile(1, side), const SizedBox(height: 2), tile(2, side)]);
        return Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Column(children: [
            Row(children: flip ? [small, const SizedBox(width: 2), big] : [big, const SizedBox(width: 2), small]),
            if (items.length > 3) ...[
              const SizedBox(height: 2),
              Row(children: [tile(3, side), const SizedBox(width: 2), tile(4, side), const SizedBox(width: 2), tile(5, side)]),
            ],
          ]),
        );
      });
}
