import 'package:flutter/material.dart';
import 'data.dart';
import 'ui.dart';
import 'media.dart';
import 'widgets.dart';

/// متابِعوني، مع من سبق اختياره
Future<List<Json>> myFollowers([Set<String> also = const {}]) async {
  final rows = await sb.from('follows').select('follower').eq('following', myId).eq('status', 'active');
  final ids = <String>{for (final r in rows) r['follower'] as String, ...also}.toList();
  return ids.isEmpty ? <Json>[] : await sb.from('profiles').select().inFilter('id', ids);
}

Future<String?> askText(BuildContext context, String title, [String initial = '']) {
  final input = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(controller: input, autofocus: true, maxLength: 40),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
        TextButton(onPressed: () => Navigator.pop(context, input.text.trim()), child: const Text('حفظ')),
      ],
    ),
  );
}

/// تاريخ ووقت في المستقبل بتوقيت الهاتف
Future<DateTime?> pickTime(BuildContext context, [DateTime? current]) async {
  final now = DateTime.now();
  final start = current != null && current.isAfter(now) ? current : now.add(const Duration(hours: 1));
  final day = await showDatePicker(context: context, initialDate: start, firstDate: now, lastDate: now.add(const Duration(days: 89)));
  if (day == null || !context.mounted) return null;
  final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(start));
  if (time == null || !context.mounted) return null;
  final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
  if (!at.isAfter(DateTime.now())) {
    toast(context, 'اختر وقتاً في المستقبل');
    return null;
  }
  return at;
}

String timeLabel(DateTime at) => '${at.day}/${at.month}/${at.year}  ${at.hour}:${'${at.minute}'.padLeft(2, '0')}';

class AudienceLists extends StatefulWidget {
  const AudienceLists({super.key});

  @override
  State<AudienceLists> createState() => _AudienceListsState();
}

class _AudienceListsState extends State<AudienceLists> {
  List<Json>? lists;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final rows = await sb.from('audience_lists').select('*, audience_members(user_id)').order('created_at', ascending: true);
      if (mounted) setState(() => lists = rows);
    } catch (e) {
      if (mounted) {
        setState(() => lists = []);
        toast(context, errorText(e));
      }
    }
  }

  Future<void> change(Future<void> Function() action) async {
    if (await attempt(context, action)) await load();
  }

  Future<void> create() async {
    final name = await askText(context, 'اسم القائمة');
    if (name != null && name.isNotEmpty && mounted) await change(() => sb.from('audience_lists').insert({'name': name}));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('قوائم الجمهور')),
        floatingActionButton: FloatingActionButton.extended(onPressed: create, icon: const Icon(Icons.add), label: const Text('قائمة جديدة')),
        body: lists == null
            ? const Center(child: CircularProgressIndicator())
            : lists!.isEmpty
                ? const Empty(Icons.group_outlined, 'لا توجد قوائم', hint: 'أنشئ قائمة لتنشر لأشخاص تختارهم')
                : ListView(children: [
                    for (final l in lists!)
                      ListTile(
                        title: Text(l['name'] as String),
                        subtitle: Text('${(l['audience_members'] as List).length} شخص'),
                        onTap: () async {
                          await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ListMembers(l)));
                          await load();
                        },
                        trailing: PopupMenuButton<String>(
                          onSelected: (v) async {
                            if (v == 'rename') {
                              final name = await askText(context, 'اسم القائمة', l['name'] as String);
                              if (name != null && name.isNotEmpty && mounted) await change(() => sb.from('audience_lists').update({'name': name}).eq('id', l['id'] as String));
                            } else {
                              await change(() => sb.from('audience_lists').delete().eq('id', l['id'] as String));
                            }
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'rename', child: Text('تغيير الاسم')),
                            PopupMenuItem(value: 'delete', child: Text('حذف (منشوراتها تصبح لك وحدك)')),
                          ],
                        ),
                      ),
                  ]),
      );
}

class ListMembers extends StatefulWidget {
  const ListMembers(this.list, {super.key});
  final Json list;

  @override
  State<ListMembers> createState() => _ListMembersState();
}

class _ListMembersState extends State<ListMembers> {
  late final chosen = <String>{for (final m in widget.list['audience_members'] as List) (m as Map)['user_id'] as String};
  late final Future<List<Json>> people = myFollowers(chosen);

  Future<void> toggle(String id, bool on) async {
    final row = <String, Object>{'list_id': widget.list['id'] as String, 'user_id': id};
    final ok = await attempt(context, () => on ? sb.from('audience_members').insert(row) : sb.from('audience_members').delete().match(row));
    if (ok && mounted) setState(() => on ? chosen.add(id) : chosen.remove(id));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.list['name'] as String)),
        body: FutureBuilder<List<Json>>(
          future: people,
          builder: (context, s) {
            if (s.hasError) return Center(child: Text(errorText(s.error!)));
            if (!s.hasData) return const Center(child: CircularProgressIndicator());
            if (s.data!.isEmpty) return const Center(child: Text('لا متابعين بعد'));
            return ListView(children: [
              for (final u in s.data!)
                CheckboxListTile(
                  secondary: Avatar(u, story: false),
                  title: Text(u['username'] as String),
                  value: chosen.contains(u['id']),
                  onChanged: (v) => toggle(u['id'] as String, v == true),
                ),
            ]);
          },
        ),
      );
}

/// التعليقات المحجوبة والإشارات
class InteractionSettings extends StatefulWidget {
  const InteractionSettings({super.key});

  @override
  State<InteractionSettings> createState() => _InteractionSettingsState();
}

class _InteractionSettingsState extends State<InteractionSettings> {
  Json? prefs;
  bool failed = false;
  List<Json> restricted = [], tags = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (failed) setState(() => failed = false);
    try {
      final row = await sb.from('interaction_prefs').select().eq('user_id', myId).maybeSingle();
      final r = await sb.from('comment_restricted').select('user_id, profile:profiles!comment_restricted_user_id_fkey(username)').eq('owner', myId);
      final t = await sb.from('mentions').select('post_id, status, post:posts($postColumns)').eq('user_id', myId).order('created_at', ascending: false).limit(50);
      if (!mounted) return;
      setState(() {
        prefs = {'words': <dynamic>[], 'links': false, 'mentions_from': 'everyone', 'approve_tags': false, ...?row};
        restricted = r;
        tags = [for (final x in t) if (x['post'] != null) x];
      });
    } catch (e) {
      if (mounted) {
        setState(() => failed = prefs == null);
        toast(context, errorText(e));
      }
    }
  }

  Future<void> save(Json patch) async {
    final next = {...prefs!, ...patch, 'user_id': myId};
    final ok = await attempt(context, () => sb.from('interaction_prefs').upsert(next));
    if (ok && mounted) setState(() => prefs = next);
  }

  Future<void> change(Future<void> Function() action) async {
    if (await attempt(context, action)) await load();
  }

  @override
  Widget build(BuildContext context) {
    final p = prefs;
    Widget header(String t) => Padding(padding: const EdgeInsets.fromLTRB(16, 20, 16, 4), child: Text(t, style: const TextStyle(fontWeight: FontWeight.w800)));
    final words = p == null ? <String>[] : [for (final w in p['words'] as List) '$w'];
    return Scaffold(
      appBar: AppBar(title: const Text('التعليقات والإشارات')),
      body: p == null
          ? Waiting(failed: failed, retry: load)
          : ListView(children: [
              header('فلترة التعليقات'),
              ListTile(
                title: const Text('كلمات محجوبة'),
                subtitle: const Text('التعليق الذي يحويها لا يراه غيرك وغير كاتبه'),
                trailing: const Icon(Icons.add),
                onTap: () async {
                  final w = await askText(context, 'كلمة أو عبارة');
                  if (w != null && w.isNotEmpty && mounted && words.length < 100) await save({'words': [...words, w]});
                },
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(spacing: 6, children: [for (final w in words) InputChip(label: Text(w), onDeleted: () => save({'words': [...words]..remove(w)}))]),
              ),
              SwitchListTile(title: const Text('إخفاء التعليقات التي فيها روابط'), value: p['links'] == true, onChanged: (v) => save({'links': v})),
              for (final r in restricted)
                ListTile(
                  leading: const Icon(Icons.block),
                  title: Text((r['profile'] as Map)['username'] as String),
                  subtitle: const Text('مقيّد من التعليق'),
                  trailing: TextButton(onPressed: () => change(() => sb.from('comment_restricted').delete().match({'owner': myId, 'user_id': r['user_id'] as String})), child: const Text('إلغاء')),
                ),
              header('الإشارات'),
              ListTile(
                title: const Text('من يستطيع الإشارة إليّ بـ @'),
                trailing: DropdownButton<String>(
                  value: p['mentions_from'] as String,
                  underline: const SizedBox(),
                  items: const [
                    DropdownMenuItem(value: 'everyone', child: Text('الجميع')),
                    DropdownMenuItem(value: 'followers', child: Text('متابعوني')),
                    DropdownMenuItem(value: 'following', child: Text('من أتابعهم')),
                    DropdownMenuItem(value: 'none', child: Text('لا أحد')),
                  ],
                  onChanged: (v) => save({'mentions_from': v}),
                ),
              ),
              SwitchListTile(title: const Text('أوافق على الإشارات أولاً'), subtitle: const Text('قبل ظهورها في ملفك'), value: p['approve_tags'] == true, onChanged: (v) => save({'approve_tags': v})),
              for (final t in tags)
                ListTile(
                  leading: SizedBox(width: 48, height: 48, child: PostThumb(t['post'] as Json)),
                  title: Text('من ${((t['post'] as Json)['profile'] as Json)['username']}'),
                  subtitle: Text(t['status'] == 'pending' ? 'بانتظار موافقتك' : 'ظاهرة في ملفك'),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (t['status'] == 'pending')
                      IconButton(tooltip: 'قبول', icon: const Icon(Icons.check), onPressed: () => change(() => sb.from('mentions').update({'status': 'active'}).match({'post_id': t['post_id'] as String, 'user_id': myId}))),
                    IconButton(tooltip: 'إزالة', icon: const Icon(Icons.close), onPressed: () => change(() => sb.from('mentions').delete().match({'post_id': t['post_id'] as String, 'user_id': myId}))),
                  ]),
                ),
            ]),
    );
  }
}

class ScheduledPosts extends StatefulWidget {
  const ScheduledPosts({super.key});

  @override
  State<ScheduledPosts> createState() => _ScheduledPostsState();
}

class _ScheduledPostsState extends State<ScheduledPosts> {
  List<Json>? posts;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final rows = await sb.from('posts').select(postColumns).eq('author', myId).gt('publish_at', DateTime.now().toUtc().toIso8601String()).order('publish_at', ascending: true);
      if (mounted) setState(() => posts = rows);
    } catch (e) {
      if (mounted) {
        setState(() => posts = []);
        toast(context, errorText(e));
      }
    }
  }

  Future<void> change(Json p, String action) async {
    final id = p['id'] as String;
    Future<void> Function()? run;
    if (action == 'now') {
      run = () => sb.from('posts').update({'publish_at': null}).eq('id', id);
    } else if (action == 'time') {
      final at = await pickTime(context, DateTime.parse(p['publish_at'] as String).toLocal());
      if (at == null) return;
      run = () => sb.from('posts').update({'publish_at': at.toUtc().toIso8601String()}).eq('id', id);
    } else {
      run = () async {
        await sb.from('posts').delete().eq('id', id);
        await sb.storage.from('media').remove(mediaFiles(p));
      };
    }
    if (mounted && await attempt(context, run)) await load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('المنشورات المجدولة')),
        body: posts == null
            ? const Center(child: CircularProgressIndicator())
            : posts!.isEmpty
                ? const Empty(Icons.schedule, 'لا شيء مجدول')
                : ListView(children: [
                    for (final p in posts!)
                      ListTile(
                        leading: SizedBox(width: 56, height: 56, child: PostThumb(p)),
                        title: Text(timeLabel(DateTime.parse(p['publish_at'] as String).toLocal()), textDirection: TextDirection.ltr),
                        subtitle: Text(p['caption'] as String, maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: PopupMenuButton<String>(
                          onSelected: (v) => change(p, v),
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'time', child: Text('تغيير الموعد')),
                            PopupMenuItem(value: 'now', child: Text('انشر الآن')),
                            PopupMenuItem(value: 'delete', child: Text('إلغاء وحذف')),
                          ],
                        ),
                      ),
                  ]),
      );
}

Future<void> showStats(BuildContext context, Json post) async {
  Json? s;
  final ok = await attempt(context, () async => s = await sb.rpc<Json>('post_stats', params: {'pid': post['id']}));
  if (!ok || s == null || !context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('الإحصائيات'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final r in [
          if (post['media_type'] == 'video') ('views', 'المشاهدات'),
          ('likes', 'الإعجابات'),
          ('comments', 'التعليقات'),
          ('shares', 'الإرسال في الرسائل'),
          ('saves', 'الحفظ'),
          ('reposts', 'إعادة النشر'),
        ])
          Row(children: [Text(r.$2), const Spacer(), Text('${s![r.$1]}', style: const TextStyle(fontWeight: FontWeight.w800))]),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('إغلاق'))],
    ),
  );
}
