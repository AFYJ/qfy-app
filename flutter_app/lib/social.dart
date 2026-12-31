import 'package:flutter/material.dart';
import 'auth.dart';
import 'data.dart';
import 'ui.dart';
import 'media.dart';
import 'session.dart';
import 'settings.dart';
import 'widgets.dart';

/// ملاحظات أعلى صندوق الرسائل (تختفي بعد 24 ساعة)
class Notes extends StatefulWidget {
  const Notes({super.key});

  @override
  State<Notes> createState() => _NotesState();
}

class _NotesState extends State<Notes> {
  List<Json> notes = [];
  Json? me;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final since = DateTime.now().toUtc().subtract(const Duration(hours: 24)).toIso8601String();
      final rows = await sb.from('notes').select().gt('created_at', since);
      final ids = <String>{myId, for (final n in rows) n['user_id'] as String}.toList();
      final people = await sb.from('profiles').select().inFilter('id', ids);
      final byId = {for (final p in people) p['id']: p};
      if (!mounted) return;
      setState(() {
        me = byId[myId];
        notes = [for (final n in rows) if (byId[n['user_id']] != null) {...n, 'who': byId[n['user_id']]}];
      });
    } catch (_) {}
  }

  Future<void> write(String current) async {
    final input = TextEditingController(text: current);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('ملاحظتك'),
        content: TextField(controller: input, autofocus: true, maxLength: 60, decoration: const InputDecoration(hintText: 'بماذا تفكر؟')),
        actions: [
          if (current.isNotEmpty) TextButton(onPressed: () => Navigator.pop(context, ''), child: const Text('حذف')),
          FilledButton(onPressed: () => Navigator.pop(context, input.text.trim()), child: const Text('نشر')),
        ],
      ),
    );
    if (value == null || !mounted) return;
    await attempt(context, () async {
      if (value.isEmpty) {
        await sb.from('notes').delete().eq('user_id', myId);
      } else {
        await sb.from('notes').upsert({'user_id': myId, 'body': value, 'created_at': DateTime.now().toUtc().toIso8601String()});
      }
    });
    await load();
  }

  Widget bubble(Json person, String body, String label, VoidCallback onTap) => InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 92,
          child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(14)),
              child: Text(body, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11)),
            ),
            const SizedBox(height: 4),
            Avatar(person, size: 48, story: false),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (me == null) return const SizedBox();
    final mine = notes.where((n) => n['user_id'] == myId).firstOrNull?['body'] as String? ?? '';
    return SizedBox(
      height: 122,
      child: ListView(scrollDirection: Axis.horizontal, children: [
        bubble(me!, mine.isEmpty ? 'أضف ملاحظة' : mine, 'ملاحظتك', () => write(mine)),
        for (final n in notes)
          if (n['user_id'] != myId)
            bubble(n['who'] as Json, n['body'] as String, (n['who'] as Json)['username'] as String, () => openProfile(context, n['user_id'] as String)),
      ]),
    );
  }
}

/// من شاهد القصة
Future<void> showViewers(BuildContext context, String postId) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => FutureBuilder<List<Json>>(
        future: () async {
          final rows = await sb.from('views').select('user_id').eq('post_id', postId);
          if (rows.isEmpty) return <Json>[];
          final likes = await sb.from('likes').select('user_id').eq('post_id', postId);
          final liked = {for (final l in likes) l['user_id']};
          final people = await sb.from('profiles').select().inFilter('id', [for (final r in rows) r['user_id'] as String]);
          return [for (final p in people) {...p, 'liked': liked.contains(p['id'])}];
        }(),
        builder: (context, s) {
          if (s.hasError) return Center(child: Text(errorText(s.error!)));
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          if (s.data!.isEmpty) return const Empty(Icons.visibility_outlined, 'لا مشاهدات بعد');
          return ListView(children: [
            Padding(padding: const EdgeInsets.all(12), child: Text('${s.data!.length} مشاهدة', textAlign: TextAlign.center)),
            for (final u in s.data!) ListTile(leading: Avatar(u, story: false), title: Text(u['username'] as String), trailing: u['liked'] == true ? const Icon(Icons.favorite, color: Color(0xFFFF2D55)) : null, onTap: () => openProfile(context, u['id'] as String)),
          ]);
        },
      ),
    );

/// اقتراحات المتابعة
class Suggestions extends StatefulWidget {
  const Suggestions({super.key});

  @override
  State<Suggestions> createState() => _SuggestionsState();
}

class _SuggestionsState extends State<Suggestions> {
  List<Json> people = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final rows = await sb.rpc<List<dynamic>>('suggestions');
      if (rows.isEmpty) return;
      final list = await sb.from('profiles').select().inFilter('id', [for (final r in rows) r['id'] as String]);
      if (mounted) setState(() => people = list);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (people.isEmpty) return const SizedBox();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 8), child: Text('اقتراحات للمتابعة', style: TextStyle(fontWeight: FontWeight.w800))),
      SizedBox(
        height: 168,
        child: ListView(scrollDirection: Axis.horizontal, children: [
          for (final u in people)
            Card(
              child: InkWell(
                onTap: () => openProfile(context, u['id'] as String),
                child: SizedBox(
                  width: 128,
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Avatar(u, size: 62, story: false),
                    const SizedBox(height: 6),
                    Text(u['username'] as String, maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 6),
                    FollowButton(u, key: ValueKey(u['id'])),
                  ]),
                ),
              ),
            ),
        ]),
      ),
    ]);
  }
}

final _asked = <String>{};
Future<Map<String, String>>? _batch;

/// يجمع طلبات الإطار الواحد في استعلام واحد
Future<String?> followState(String id) async {
  _asked.add(id);
  _batch ??= Future(() async {
    final ids = _asked.toList();
    _asked.clear();
    _batch = null;
    final rows = await sb.from('follows').select('following, status').eq('follower', myId).inFilter('following', ids);
    return {for (final r in rows) r['following'] as String: r['status'] as String};
  });
  return (await _batch!)[id];
}

class FollowButton extends StatefulWidget {
  const FollowButton(this.person, {super.key});
  final Json person;

  @override
  State<FollowButton> createState() => _FollowButtonState();
}

class _FollowButtonState extends State<FollowButton> {
  String? state;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    followState(widget.person['id'] as String).then((v) {
      if (mounted) setState(() => state = v);
    }).catchError((Object _) {});
  }

  Future<void> toggle() async {
    if (busy) return;
    busy = true;
    final row = <String, Object>{'follower': myId, 'following': widget.person['id'] as String};
    final next = state != null ? null : (widget.person['is_private'] == true ? 'pending' : 'active');
    final ok = await attempt(context, () => next == null ? sb.from('follows').delete().match(row) : sb.from('follows').insert({...row, 'status': next}));
    busy = false;
    if (ok && mounted) setState(() => state = next);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.person['id'] == myId) return const SizedBox();
    return state == null
        ? FilledButton(onPressed: toggle, child: const Text('متابعة'))
        : OutlinedButton(onPressed: toggle, child: Text(state == 'pending' ? 'طُلبت' : 'تتابعه'));
  }
}

/// التبديل بين الحسابات وإضافة حساب
Future<void> showAccounts(BuildContext context) async {
  await remember();
  final list = await accounts();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: ListView(shrinkWrap: true, children: [
        for (final a in list)
          ListTile(
            leading: Avatar(a, story: false),
            title: Text(a['username'] as String),
            trailing: a['id'] == myId ? const Icon(Icons.check_circle, color: Color(0xFFF50263)) : null,
            onTap: () async {
              Navigator.pop(sheet);
              if (a['id'] == myId) return;
              muted.value = false;
              final ok = await attempt(context, () => sb.auth.setSession(a['token'] as String));
              if (!ok) await forget(a['id'] as String);
            },
          ),
        ListTile(
          leading: const Icon(Icons.add),
          title: const Text('إضافة حساب'),
          onTap: () {
            Navigator.pop(sheet);
            push(context, const LoginScreen());
          },
        ),
      ]),
    ),
  );
}

/// لوحة الإشراف: البلاغات
class Moderation extends StatefulWidget {
  const Moderation({super.key});

  @override
  State<Moderation> createState() => _ModerationState();
}

class _ModerationState extends State<Moderation> {
  List<Json>? reports;

  @override
  void initState() {
    super.initState();
    load();
  }

  bool failed = false;

  Future<void> load() async {
    if (failed) setState(() => failed = false);
    final ok = await attempt(context, () async {
        final rows = await sb.from('reports').select().order('created_at', ascending: false).limit(100);
        if (mounted) setState(() => reports = rows);
      });
    if (!ok && mounted) setState(() => failed = true);
  }

  Future<void> run(Future<void> Function() action) async {
    await attempt(context, action);
    await load();
  }

  Future<void> dismiss(Json r) => run(() => sb.from('reports').delete().eq('id', r['id'] as String));

  Future<void> removePost(Json r) async {
    if (!await confirm(context, 'حذف المنشور نهائياً؟', 'حذف')) return;
    await run(() async {
      final post = await sb.from('posts').select().eq('id', r['post_id'] as String).maybeSingle();
      if (post != null) {
        await sb.storage.from('media').remove(mediaFiles(post));
        await sb.from('posts').delete().eq('id', r['post_id'] as String);
      }
    });
  }

  Future<void> show(Json r) => attempt(context, () async {
        final p = await sb.from('posts').select(postColumns).eq('id', r['post_id'] as String).maybeSingle();
        if (!mounted) return;
        if (p == null) return toast(context, 'المنشور غير متاح');
        push(context, Scaffold(appBar: AppBar(), body: ListView(children: [PostCard(p, onChanged: load)])));
      });

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('لوحة الإشراف'), actions: [
          IconButton(tooltip: 'ملاحظات المستخدمين', icon: const Icon(Icons.feedback_outlined), onPressed: () => push(context, const FeedbackList())),
        ]),
        body: reports == null
            ? Waiting(failed: failed, retry: load)
            : reports!.isEmpty
                ? const Empty(Icons.verified_user_outlined, 'لا توجد بلاغات')
                : ListView(children: [
                    for (final r in reports!)
                      Card(
                        child: Column(children: [
                          ListTile(
                            title: Text(r['post_id'] != null ? 'بلاغ على منشور' : 'بلاغ على حساب'),
                            subtitle: Text('${r['created_at']}'.substring(0, 10) + ('${r['reason']}' == 'spam' ? '' : '\n${r['reason']}')),
                            onTap: () => r['post_id'] != null ? show(r) : openProfile(context, r['user_id'] as String),
                          ),
                          OverflowBar(children: [
                            TextButton(onPressed: () => dismiss(r), child: const Text('تجاهل')),
                            if (r['post_id'] != null)
                              TextButton(onPressed: () => removePost(r), child: const Text('حذف المنشور'))
                            else ...[
                              TextButton(
                                  onPressed: () => run(() => sb.rpc<void>('set_suspended', params: {'who': r['user_id'], 'value': true})),
                                  child: const Text('إيقاف الحساب')),
                              TextButton(
                                  onPressed: () => run(() => sb.rpc<void>('set_suspended', params: {'who': r['user_id'], 'value': false})),
                                  child: const Text('رفع الإيقاف')),
                            ],
                          ]),
                        ]),
                      ),
                  ]),
      );
}

class FeedbackList extends StatelessWidget {
  const FeedbackList({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('ملاحظات المستخدمين')),
        body: FutureBuilder<List<Json>>(
          future: sb.from('feedback').select().order('created_at', ascending: false).limit(100),
          builder: (context, s) {
            if (s.hasError) return Center(child: Text(errorText(s.error!)));
            if (!s.hasData) return const Center(child: CircularProgressIndicator());
            if (s.data!.isEmpty) return const Center(child: Text('لا توجد ملاحظات'));
            return ListView(children: [
              for (final f in s.data!)
                ListTile(
                  leading: Icon(f['kind'] == 'problem' ? Icons.bug_report_outlined : Icons.lightbulb_outline),
                  title: Text(f['body'] as String),
                  subtitle: Text('${f['created_at']}'.substring(0, 10)),
                  onTap: () => openProfile(context, f['user_id'] as String),
                ),
            ]);
          },
        ),
      );
}
