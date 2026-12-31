import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'data.dart';
import 'ui.dart';
import 'media.dart';
import 'settings.dart';
import 'social.dart';
import 'widgets.dart';

/// ترتيب دوائر الرئيسية، لينتقل العارض من شخص إلى التالي
List<String> homeStories = [];

/// يفتح قصص شخص، وينتقل بعدها إلى التالي من الدائرة العلوية
void openStory(BuildContext context, List<Json> stories) {
  final groups = [for (final id in homeStories) if (activeStories.value[id] != null) activeStories.value[id]!];
  final i = groups.indexWhere((g) => g.first['id'] == stories.first['id']);
  push(context, StoryViewer(i < 0 ? [stories] : groups.sublist(i)));
}

class StoryViewer extends StatefulWidget {
  const StoryViewer(this.groups, {super.key});
  final List<List<Json>> groups;

  @override
  State<StoryViewer> createState() => _StoryViewerState();
}

class _StoryViewerState extends State<StoryViewer> with SingleTickerProviderStateMixin {
  int group = 0, index = 0;
  bool hold = false, liked = false;
  String? readyId;
  final reply = TextEditingController();
  final focus = FocusNode();
  late final AnimationController timer = AnimationController(vsync: this, duration: const Duration(seconds: 7));

  List<Json> get stories => widget.groups[group];
  Json get story => stories[index];

  @override
  void initState() {
    super.initState();
    timer.addStatusListener((s) {
      if (s == AnimationStatus.completed) go(1);
    });
    focus.addListener(() => pause(focus.hasFocus));
    // يبدأ من أول قصة لم تُشاهد
    final first = stories.indexWhere((s) => !seenStories.value.contains(s['id']));
    index = first < 0 ? 0 : first;
    show();
  }

  void pause(bool on) {
    if (!mounted) return;
    setState(() => hold = on);
    if (on) {
      timer.stop();
    } else if (readyId == story['id']) {
      timer.forward();
    }
  }

  void show() {
    final s = story;
    timer.duration = const Duration(seconds: 7);
    timer.stop();
    timer.value = 0;
    if (readyId == s['id']) timer.forward();
    liked = false;
    reply.clear();
    if (s['author'] != myId) {
      final id = s['id'] as String;
      sb.from('views').upsert({'post_id': id, 'user_id': myId}, onConflict: 'post_id,user_id', ignoreDuplicates: true).then((_) {}).catchError((Object _) {});
      seenStories.value = {...seenStories.value, id};
      sb.from('likes').select().eq('post_id', id).eq('user_id', myId).maybeSingle().then((r) {
        if (mounted && story['id'] == id) setState(() => liked = r != null);
      }).catchError((Object _) {});
    }
  }

  void go(int step) {
    var g = group, i = index + step;
    if (i >= stories.length) {
      g++;
      i = 0;
    } else if (i < 0) {
      g--;
      i = 0;
    }
    if (g >= widget.groups.length) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      group = g < 0 ? 0 : g;
      index = i;
    });
    show();
  }

  void jump(int step) {
    final g = group + step;
    if (g >= widget.groups.length) {
      Navigator.pop(context);
      return;
    }
    if (g < 0) return;
    setState(() {
      group = g;
      index = 0;
    });
    show();
  }

  @override
  void dispose() {
    timer.dispose();
    reply.dispose();
    focus.dispose();
    super.dispose();
  }

  Future<void> answer(String text) async {
    final body = text.trim();
    if (body.isEmpty) return;
    final s = story;
    reply.clear();
    focus.unfocus();
    final ok = await attempt(context, () => sendMessage(s['author'] as String, body: body, postId: s['id'] as String));
    if (ok && mounted) toast(context, 'أُرسل الرد');
  }

  Future<void> like() async {
    final row = <String, Object>{'post_id': story['id'] as String, 'user_id': myId};
    final on = !liked;
    setState(() => liked = on);
    HapticFeedback.lightImpact();
    final ok = await attempt(context, () => on ? sb.from('likes').insert(row) : sb.from('likes').delete().match(row));
    if (!ok && mounted) setState(() => liked = !on);
  }

  Future<void> during(Future<void> Function() action) async {
    pause(true);
    await action();
    if (mounted) pause(false);
  }

  Future<void> remove() async {
    if (!await confirm(context, 'حذف هذه القصة نهائياً؟', 'حذف') || !mounted) return;
    final s = story;
    final ok = await attempt(context, () async {
      await sb.from('posts').delete().eq('id', s['id'] as String);
      await sb.storage.from('media').remove([s['media_path'] as String]);
      await refreshStories([myId]);
    });
    if (ok && mounted) Navigator.pop(context);
  }

  Widget action(IconData icon, String label, VoidCallback onTap, [Color color = Colors.white]) => TextButton.icon(
        onPressed: onTap,
        icon: Icon(icon, color: color),
        label: Text(label, style: const TextStyle(color: Colors.white)),
      );

  @override
  Widget build(BuildContext context) {
    final s = story;
    final author = s['profile'] as Json;
    final mine = s['author'] == myId;
    final width = MediaQuery.of(context).size.width;
    final age = DateTime.now().difference(DateTime.parse(s['created_at'] as String));
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(toolbarHeight: 0, backgroundColor: Colors.black, systemOverlayStyle: SystemUiOverlayStyle.light),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) {
                if (focus.hasFocus) {
                  focus.unfocus();
                  return;
                }
                go(d.globalPosition.dx > width / 2 ? -1 : 1);
              },
              onLongPressStart: (_) => pause(true),
              onLongPressEnd: (_) => pause(false),
              // السحب جانباً ينتقل إلى شخص آخر
              onHorizontalDragEnd: (d) {
                final v = d.primaryVelocity ?? 0;
                if (v.abs() > 300) jump(v > 0 ? 1 : -1);
              },
              onVerticalDragEnd: (d) {
                if ((d.primaryVelocity ?? 0) > 300) Navigator.pop(context);
              },
              child: Stack(children: [
                Positioned.fill(
                  child: IgnorePointer(
                    child: Media(s, key: ValueKey(s['id']), fit: BoxFit.contain, hold: hold, onDuration: (d) {
                      readyId = s['id'] as String;
                      timer.duration = d;
                      hold ? timer.value = 0 : timer.forward(from: 0);
                    }, onReady: () {
                      if (s['media_type'] == 'video' || readyId == s['id']) return;
                      readyId = s['id'] as String;
                      if (!hold) timer.forward(from: 0);
                    }),
                  ),
                ),
                Column(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                    child: AnimatedBuilder(
                      animation: timer,
                      builder: (_, __) => Row(children: [
                        for (var i = 0; i < stories.length; i++)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 2),
                              child: LinearProgressIndicator(
                                  value: i < index ? 1 : (i == index ? timer.value : 0), minHeight: 3, color: Colors.white, backgroundColor: Colors.white30),
                            ),
                          ),
                      ]),
                    ),
                  ),
                  ListTile(
                    leading: Avatar(author, size: 36, story: false),
                    title: Text(author['username'] as String, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                    subtitle: Text(
                        age.inHours < 1 ? 'منذ ${age.inMinutes} د' : (age.inHours < 48 ? 'منذ ${age.inHours} س' : '${s['created_at']}'.substring(0, 10)),
                        style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    trailing: IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, color: Colors.white)),
                  ),
                  const Spacer(),
                  if ((s['caption'] as String).isNotEmpty)
                    Padding(
                        padding: const EdgeInsets.all(16),
                        child: RichCaption(s['caption'] as String, lines: 4, style: const TextStyle(color: Colors.white, fontSize: 16, shadows: [Shadow(blurRadius: 6)]))),
                ]),
              ]),
            ),
          ),
          if (mine)
            Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              action(Icons.visibility_outlined, '${s['view_count']} مشاهدة', () => during(() => showViewers(context, s['id'] as String))),
              if (schema3) action(Icons.bookmark_add_outlined, 'إبراز', () => during(() => addToHighlight(context, s))),
              action(Icons.delete_outline, 'حذف', () => during(remove)),
            ])
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 4, 8),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: reply,
                    focusNode: focus,
                    style: const TextStyle(color: Colors.white),
                    textInputAction: TextInputAction.send,
                    onSubmitted: answer,
                    decoration: InputDecoration(
                      filled: false,
                      hintText: 'رد على القصة…',
                      hintStyle: const TextStyle(color: Colors.white70),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: const BorderSide(color: Colors.white54)),
                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: const BorderSide(color: Colors.white)),
                    ),
                  ),
                ),
                IconButton(
                    tooltip: 'إبلاغ',
                    onPressed: () => during(() async {
                          if (!await confirm(context, 'الإبلاغ عن هذه القصة؟', 'إبلاغ') || !context.mounted) return;
                          final ok = await attempt(context, () => sb.from('reports').insert({'reporter': myId, 'post_id': s['id'], 'reason': 'قصة'}));
                          if (ok && context.mounted) toast(context, 'وصل بلاغك');
                        }),
                    icon: const Icon(Icons.flag_outlined, color: Colors.white70)),
                IconButton(onPressed: like, icon: Icon(liked ? Icons.favorite : Icons.favorite_border, color: liked ? const Color(0xFFFF2D55) : Colors.white, size: 28)),
                IconButton(
                    onPressed: () => focus.hasFocus ? answer(reply.text) : during(() async => sharePost(context, s)),
                    icon: const Icon(Icons.send_outlined, color: Colors.white)),
              ]),
            ),
        ]),
      ),
    );
  }
}

Future<String?> _askTitle(BuildContext context, [String current = '']) {
  final input = TextEditingController(text: current);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('اسم المجموعة'),
      content: TextField(controller: input, autofocus: true, maxLength: 30),
      actions: [FilledButton(onPressed: () => Navigator.pop(context, input.text.trim()), child: const Text('حفظ'))],
    ),
  );
}

Future<void> addToHighlight(BuildContext context, Json story) => attempt(context, () async {
      final list = await sb.from('highlights').select().eq('user_id', myId).order('created_at', ascending: true);
      if (!context.mounted) return;
      final chosen = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: ListView(shrinkWrap: true, children: [
            ListTile(leading: const Icon(Icons.add), title: const Text('مجموعة جديدة'), onTap: () => Navigator.pop(context, '')),
            for (final h in list) ListTile(leading: const Icon(Icons.bookmark_outline), title: Text(h['title'] as String), onTap: () => Navigator.pop(context, h['id'] as String)),
          ]),
        ),
      );
      if (chosen == null || !context.mounted) return;
      var id = chosen;
      if (id.isEmpty) {
        final title = await _askTitle(context);
        if (title == null || title.isEmpty) return;
        final row = await sb.from('highlights').insert({'user_id': myId, 'title': title}).select().single();
        id = row['id'] as String;
      }
      await sb.from('highlight_items').upsert({'highlight_id': id, 'post_id': story['id']}, onConflict: 'highlight_id,post_id', ignoreDuplicates: true);
      if (context.mounted) toast(context, 'أُضيفت إلى الأبرز');
    });

/// دوائر القصص المميزة في الملف الشخصي
class Highlights extends StatefulWidget {
  const Highlights(this.userId, {super.key, this.version = 0});
  final String userId;
  final int version;

  @override
  State<Highlights> createState() => _HighlightsState();
}

class _HighlightsState extends State<Highlights> {
  List<({Json info, List<Json> stories})> items = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(Highlights old) {
    super.didUpdateWidget(old);
    if (old.version != widget.version || old.userId != widget.userId) load();
  }

  Future<void> load() async {
    try {
      final rows = await sb
          .from('highlights')
          .select('*, highlight_items(post:posts($postColumns))')
          .eq('user_id', widget.userId)
          .order('position', ascending: true)
          .order('created_at', ascending: true);
      if (!mounted) return;
      setState(() {
        items = [
          for (final h in rows)
            (
              info: h,
              stories: [
                for (final i in h['highlight_items'] as List)
                  if ((i as Map)['post'] != null) (i['post'] as Map).cast<String, dynamic>()
              ]..sort((a, b) => (a['created_at'] as String).compareTo(b['created_at'] as String)),
            ),
        ].where((h) => h.stories.isNotEmpty || widget.userId == myId).toList();
      });
    } catch (_) {}
  }

  Future<void> edit([({Json info, List<Json> stories})? h]) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => HighlightEditor(h?.info, h?.stories ?? const [])));
    await load();
  }

  Future<void> options(({Json info, List<Json> stories}) h) async {
    final at = items.indexOf(h);
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.edit_outlined), title: const Text('تعديل الاسم والقصص والغلاف'), onTap: () => Navigator.pop(context, 'edit')),
          if (at > 0) ListTile(leading: const Icon(Icons.arrow_upward), title: const Text('تقديم في الترتيب'), onTap: () => Navigator.pop(context, 'up')),
          if (at < items.length - 1) ListTile(leading: const Icon(Icons.arrow_downward), title: const Text('تأخير في الترتيب'), onTap: () => Navigator.pop(context, 'down')),
          ListTile(leading: const Icon(Icons.delete_outline), title: const Text('حذف المجموعة'), onTap: () => Navigator.pop(context, 'delete')),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'edit') return edit(h);
    if (choice == 'delete') {
      if (!await confirm(context, 'حذف المجموعة؟ تبقى قصصها في الأرشيف.', 'حذف') || !mounted) return;
      await attempt(context, () => sb.from('highlights').delete().eq('id', h.info['id'] as String));
    } else {
      final order = [...items];
      final to = at + (choice == 'up' ? -1 : 1);
      order.insert(to, order.removeAt(at));
      await attempt(context, () async {
        for (var i = 0; i < order.length; i++) {
          await sb.from('highlights').update({'position': i}).eq('id', order[i].info['id'] as String);
        }
      });
    }
    await load();
  }

  Json coverOf(({Json info, List<Json> stories}) h) => h.stories.firstWhere((s) => s['id'] == h.info['cover'], orElse: () => h.stories.first);

  Widget circle(Widget child, String label, VoidCallback onTap, [VoidCallback? onLongPress]) => InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: SizedBox(
          width: 76,
          child: Column(children: [
            Container(
              width: 62,
              height: 62,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(22), border: Border.all(color: Colors.grey.withAlpha(120))),
              child: ClipRRect(borderRadius: BorderRadius.circular(19), child: child),
            ),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final mine = widget.userId == myId;
    if (items.isEmpty && !mine) return const SizedBox();
    return SizedBox(
      height: 92,
      child: ListView(scrollDirection: Axis.horizontal, children: [
        if (mine) circle(const Icon(Icons.add), 'جديد', edit),
        for (final h in items)
          circle(
            h.stories.isEmpty ? const ColoredBox(color: Color(0x22000000)) : PostThumb(coverOf(h)),
            h.info['title'] as String,
            () {
              if (h.stories.isNotEmpty) push(context, StoryViewer([h.stories]));
            },
            mine ? () => options(h) : null,
          ),
      ]),
    );
  }
}

/// إنشاء مجموعة أو تعديلها
class HighlightEditor extends StatefulWidget {
  const HighlightEditor(this.info, this.current, {super.key});
  final Json? info;
  final List<Json> current;

  @override
  State<HighlightEditor> createState() => _HighlightEditorState();
}

class _HighlightEditorState extends State<HighlightEditor> {
  late final title = TextEditingController(text: (widget.info?['title'] as String?) ?? '');
  late final chosen = <String>{for (final s in widget.current) s['id'] as String};
  late String? cover = widget.info?['cover'] as String?;
  late String? id = widget.info?['id'] as String?;
  late final Future<List<Json>> all = sb.from('posts').select(postColumns).eq('author', myId).eq('kind', 'story').order('created_at', ascending: false).limit(200);
  bool busy = false;

  @override
  void dispose() {
    title.dispose();
    super.dispose();
  }

  Future<void> save() async {
    final name = title.text.trim();
    if (name.isEmpty) return toast(context, 'اكتب اسماً للمجموعة');
    if (chosen.isEmpty) return toast(context, 'اختر قصة واحدة على الأقل');
    setState(() => busy = true);
    final ok = await attempt(context, () async {
      id ??= (await sb.from('highlights').insert({'user_id': myId, 'title': name}).select().single())['id'] as String;
      await sb.from('highlights').update({'title': name, 'cover': chosen.contains(cover) ? cover : null}).eq('id', id!);
      await sb.from('highlight_items').upsert([for (final p in chosen) {'highlight_id': id, 'post_id': p}], onConflict: 'highlight_id,post_id', ignoreDuplicates: true);
      final removed = [for (final s in widget.current) if (!chosen.contains(s['id'])) s['id'] as String];
      if (removed.isNotEmpty) await sb.from('highlight_items').delete().eq('highlight_id', id!).inFilter('post_id', removed);
    });
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('مجموعة مميزة'), actions: [TextButton(onPressed: busy ? null : save, child: const Text('حفظ'))]),
        body: Column(children: [
          Padding(padding: const EdgeInsets.all(12), child: TextField(controller: title, maxLength: 30, decoration: const InputDecoration(labelText: 'الاسم'))),
          const Text('اضغط لاختيار القصص، واضغط مطولاً لتحديد الغلاف', style: TextStyle(fontSize: 12, color: Colors.grey)),
          const SizedBox(height: 8),
          Expanded(
            child: FutureBuilder<List<Json>>(
              future: all,
              builder: (context, s) {
                if (s.hasError) return Center(child: Text(errorText(s.error!)));
                if (!s.hasData) return const Center(child: CircularProgressIndicator());
                if (s.data!.isEmpty) return const Empty(Icons.history, 'انشر قصة أولاً');
                return GridView.count(crossAxisCount: 3, mainAxisSpacing: 2, crossAxisSpacing: 2, childAspectRatio: 9 / 16, children: [
                  for (final p in s.data!)
                    GestureDetector(
                      onTap: () => setState(() {
                        if (!chosen.remove(p['id'])) chosen.add(p['id'] as String);
                      }),
                      onLongPress: () => setState(() {
                        cover = p['id'] as String;
                        chosen.add(cover!);
                      }),
                      child: Stack(fit: StackFit.expand, children: [
                        PostThumb(p),
                        if (chosen.contains(p['id'])) const Positioned(top: 6, right: 6, child: CircleAvatar(radius: 12, child: Icon(Icons.check, size: 16))),
                        if (cover == p['id']) const Positioned(bottom: 6, right: 6, child: Chip(label: Text('الغلاف'))),
                      ]),
                    ),
                ]);
              },
            ),
          ),
        ]),
      );
}

/// كل قصصي، حتى المنتهية
class StoryArchive extends StatefulWidget {
  const StoryArchive({super.key});

  @override
  State<StoryArchive> createState() => _StoryArchiveState();
}

class _StoryArchiveState extends State<StoryArchive> {
  late Future<List<Json>> list = load();

  Future<List<Json>> load() => sb.from('posts').select(postColumns).eq('author', myId).eq('kind', 'story').order('created_at', ascending: false).limit(200);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('أرشيف القصص')),
        body: FutureBuilder<List<Json>>(
          future: list,
          builder: (context, s) {
            if (s.hasError) return Center(child: Text(errorText(s.error!)));
            if (!s.hasData) return const Center(child: CircularProgressIndicator());
            if (s.data!.isEmpty) return const Empty(Icons.history, 'لم تنشر قصصاً بعد');
            return GridView.count(crossAxisCount: 3, mainAxisSpacing: 2, crossAxisSpacing: 2, childAspectRatio: 9 / 16, children: [
              for (final p in s.data!)
                GestureDetector(
                  onTap: () async {
                    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => StoryViewer([
                              [p]
                            ])));
                    if (mounted) setState(() => list = load());
                  },
                  child: Stack(fit: StackFit.expand, children: [
                    PostThumb(p),
                    Positioned(
                        bottom: 4,
                        right: 6,
                        child: Text('${p['created_at']}'.substring(5, 10), style: const TextStyle(color: Colors.white, fontSize: 11, shadows: [Shadow(blurRadius: 4)]))),
                  ]),
                ),
            ]);
          },
        ),
      );
}

class StorySettings extends StatefulWidget {
  const StorySettings({super.key});

  @override
  State<StorySettings> createState() => _StorySettingsState();
}

class _StorySettingsState extends State<StorySettings> {
  Json? me;

  bool failed = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (failed) setState(() => failed = false);
    final ok = await attempt(context, () async {
      final r = await sb.from('profiles').select().eq('id', myId).single();
      if (mounted) setState(() => me = r);
    });
    if (!ok && mounted) setState(() => failed = true);
  }

  Future<void> update(String column, String value) async {
    final ok = await attempt(context, () => sb.from('profiles').update({column: value}).eq('id', myId));
    if (ok && mounted) setState(() => me![column] = value);
  }

  Widget choices(String column, List<(String, String)> options) => Column(children: [
        for (final o in options)
          ListTile(
            title: Text(o.$2),
            trailing: Icon(me![column] == o.$1 ? Icons.radio_button_checked : Icons.radio_button_off),
            onTap: () => update(column, o.$1),
          ),
      ]);

  Widget title(String text) => Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 4), child: Text(text, style: const TextStyle(fontWeight: FontWeight.w800)));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('خصوصية القصص')),
        body: me == null
            ? Waiting(failed: failed, retry: load)
            : ListView(children: [
                title('من يرى قصصي'),
                choices('story_audience', const [('everyone', 'الجميع (حسب خصوصية الحساب)'), ('followers', 'متابعوني فقط'), ('close', 'الأصدقاء المقرّبون فقط')]),
                title('من يرد على قصصي'),
                choices('story_replies', const [('everyone', 'الجميع'), ('followers', 'متابعوني'), ('none', 'لا أحد')]),
                const Divider(),
                ListTile(
                    leading: const Icon(Icons.star_outline),
                    title: const Text('الأصدقاء المقرّبون'),
                    onTap: () => push(context, const PickPeople(table: 'close_friends', column: 'friend_id', title: 'الأصدقاء المقرّبون'))),
                ListTile(
                    leading: const Icon(Icons.visibility_off_outlined),
                    title: const Text('إخفاء قصصي عن'),
                    onTap: () => push(context, const PickPeople(table: 'story_hidden', column: 'hidden_id', title: 'إخفاء قصصي عن'))),
              ]),
      );
}

/// اختيار من المتابعين
class PickPeople extends StatefulWidget {
  const PickPeople({super.key, required this.table, required this.column, required this.title});
  final String table, column, title;

  @override
  State<PickPeople> createState() => _PickPeopleState();
}

class _PickPeopleState extends State<PickPeople> {
  List<Json>? people;
  final chosen = <String>{};

  bool failed = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (failed) setState(() => failed = false);
    final ok = await attempt(context, () async {
      final rows = await sb.from('follows').select('follower').eq('following', myId).eq('status', 'active');
      final picked = await sb.from(widget.table).select().eq('user_id', myId);
      final ids = <String>{for (final r in rows) r['follower'] as String, for (final r in picked) r[widget.column] as String}.toList();
      final list = ids.isEmpty ? <Json>[] : await sb.from('profiles').select().inFilter('id', ids);
      if (mounted) {
        setState(() {
          people = list;
          chosen.addAll([for (final r in picked) r[widget.column] as String]);
        });
      }
    });
    if (!ok && mounted) setState(() => failed = true);
  }

  Future<void> toggle(String id, bool on) async {
    final row = <String, Object>{'user_id': myId, widget.column: id};
    final ok = await attempt(context, () => on ? sb.from(widget.table).insert(row) : sb.from(widget.table).delete().match(row));
    if (ok && mounted) setState(() => on ? chosen.add(id) : chosen.remove(id));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: people == null
            ? Waiting(failed: failed, retry: load)
            : people!.isEmpty
                ? const Empty(Icons.people_outline, 'لا متابعين بعد')
                : ListView(children: [
                    for (final u in people!)
                      CheckboxListTile(
                        secondary: Avatar(u, story: false),
                        title: Text(u['username'] as String),
                        value: chosen.contains(u['id']),
                        onChanged: (v) => toggle(u['id'] as String, v == true),
                      ),
                  ]),
      );
}
