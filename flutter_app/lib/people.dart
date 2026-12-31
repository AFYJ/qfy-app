import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'chat.dart';
import 'data.dart';
import 'settings.dart';
import 'social.dart';
import 'ui.dart';
import 'widgets.dart';

Future<List<Json>> _profiles(List<String> ids) async => ids.isEmpty ? <Json>[] : await sb.from('profiles').select().inFilter('id', ids);

/// قائمة أشخاص بتحميل وخطأ وفراغ موحدة
class _PeopleList extends StatefulWidget {
  const _PeopleList({required this.title, required this.empty, required this.load, required this.trailing, this.footer});
  final String title, empty;
  final Future<List<Json>> Function() load;
  final Widget? Function(Json person, Future<void> Function(Future<void> Function()) run) trailing;
  final Widget Function(Future<void> Function(Future<void> Function()) run)? footer;

  @override
  State<_PeopleList> createState() => _PeopleListState();
}

class _PeopleListState extends State<_PeopleList> {
  List<Json>? people;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (failed) setState(() => failed = false);
    try {
      final list = await widget.load();
      if (mounted) setState(() => people = list);
    } catch (_) {
      if (mounted) setState(() => failed = people == null);
    }
  }

  Future<void> run(Future<void> Function() action) async {
    if (await attempt(context, action)) await load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: people == null
            ? Waiting(failed: failed, retry: load)
            : RefreshIndicator(
                onRefresh: load,
                child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
                  if (people!.isEmpty) Empty(Icons.people_outline, widget.empty),
                  for (final u in people!)
                    ListTile(
                      leading: Avatar(u),
                      title: Text(u['username'] as String),
                      subtitle: Text(u['name'] as String),
                      trailing: widget.trailing(u, run),
                      onTap: () => openProfile(context, u['id'] as String),
                    ),
                  if (widget.footer != null) widget.footer!(run),
                ]),
              ),
      );
}

/// قائمة المتابعين أو المتابَعين
class People extends StatelessWidget {
  const People(this.userId, {super.key, required this.followers});
  final String userId;
  final bool followers;

  @override
  Widget build(BuildContext context) => _PeopleList(
        title: followers ? 'المتابِعون' : 'يتابع',
        empty: 'لا أحد بعد',
        load: () async {
          final mine = followers ? 'follower' : 'following';
          final rows = await sb.from('follows').select(mine).eq(followers ? 'following' : 'follower', userId).eq('status', 'active');
          return _profiles([for (final r in rows) r[mine] as String]);
        },
        trailing: (u, run) => followers && userId == myId
            ? OutlinedButton(
                onPressed: () async {
                  if (!await confirm(context, 'إزالة ${u['username']} من متابعيك؟', 'إزالة')) return;
                  await run(() => sb.from('follows').delete().match({'follower': u['id'] as String, 'following': myId}));
                },
                child: const Text('إزالة'),
              )
            : FollowButton(u, key: ValueKey(u['id'])),
      );
}

/// من أعجبه منشوري (لا يراها غير صاحب المنشور)
class LikedBy extends StatelessWidget {
  const LikedBy(this.postId, {super.key});
  final String postId;

  @override
  Widget build(BuildContext context) => _PeopleList(
        title: 'الإعجابات',
        empty: 'لا إعجابات بعد',
        load: () async {
          final rows = await sb.from('likes').select('user_id').eq('post_id', postId).limit(300);
          return _profiles([for (final r in rows) r['user_id'] as String]);
        },
        trailing: (u, run) => FollowButton(u, key: ValueKey(u['id'])),
      );
}

class FollowRequests extends StatelessWidget {
  const FollowRequests({super.key});

  @override
  Widget build(BuildContext context) => _PeopleList(
        title: 'طلبات المتابعة',
        empty: 'لا توجد طلبات',
        load: () async {
          final rows = await sb.from('follows').select('follower').eq('following', myId).eq('status', 'pending');
          return _profiles([for (final r in rows) r['follower'] as String]);
        },
        trailing: (u, run) {
          final row = <String, Object>{'follower': u['id'] as String, 'following': myId};
          return Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton.filled(tooltip: 'قبول', onPressed: () => run(() => sb.from('follows').update({'status': 'active'}).match(row)), icon: const Icon(Icons.check)),
            IconButton(tooltip: 'رفض', onPressed: () => run(() => sb.from('follows').delete().match(row)), icon: const Icon(Icons.close)),
          ]);
        },
      );
}

class Muted extends StatelessWidget {
  const Muted({super.key});

  @override
  Widget build(BuildContext context) => _PeopleList(
        title: 'المكتومة والمخفية',
        empty: 'لم تكتم أحداً',
        load: () async {
          final rows = await sb.from('mutes').select('muted_id').eq('user_id', myId);
          return _profiles([for (final r in rows) r['muted_id'] as String]);
        },
        trailing: (u, run) => OutlinedButton(
          onPressed: () => run(() async {
            await sb.from('mutes').delete().match({'user_id': myId, 'muted_id': u['id'] as String});
            await loadHidden();
          }),
          child: const Text('إلغاء الكتم'),
        ),
        footer: (run) => Padding(
          padding: const EdgeInsets.all(16),
          child: TextButton.icon(
            icon: const Icon(Icons.visibility_outlined),
            label: const Text('إظهار كل المنشورات التي أخفيتها'),
            onPressed: () => run(() async {
              await sb.from('hidden_posts').delete().eq('user_id', myId);
              await loadHidden();
              if (context.mounted) toast(context, 'ستظهر من جديد');
            }),
          ),
        ),
      );
}

/// كتم منشورات حساب أو قصصه دون أن يعلم
Future<void> muteSheet(BuildContext context, String id) async {
  Json row = {'posts': false, 'stories': false};
  final ok = await attempt(context, () async => row = await sb.from('mutes').select().eq('user_id', myId).eq('muted_id', id).maybeSingle() ?? row);
  if (!ok || !context.mounted) return;
  var posts = row['posts'] == true, stories = row['stories'] == true;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (_) => StatefulBuilder(builder: (context, set) {
      Future<void> save(bool p, bool s) async {
        final done = await attempt(context, () async {
          if (!p && !s) {
            await sb.from('mutes').delete().match({'user_id': myId, 'muted_id': id});
          } else {
            await sb.from('mutes').upsert({'user_id': myId, 'muted_id': id, 'posts': p, 'stories': s}, onConflict: 'user_id,muted_id');
          }
          await loadHidden();
        });
        if (done && context.mounted) {
          set(() {
            posts = p;
            stories = s;
          });
        }
      }

      return SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SwitchListTile(title: const Text('كتم المنشورات والمقاطع'), value: posts, onChanged: (v) => save(v, stories)),
          SwitchListTile(title: const Text('كتم القصص'), value: stories, onChanged: (v) => save(posts, v)),
          const Padding(padding: EdgeInsets.all(12), child: Text('لن يعرف صاحب الحساب', style: TextStyle(color: Colors.grey, fontSize: 12))),
        ]),
      );
    }),
  );
}

/// إرسال حساب إلى من تتابعهم، أو نسخ اسمه
Future<void> shareProfile(BuildContext context, Json profile) async {
  final name = '@${profile['username']}';
  final sent = <String>{};
  final people = followedProfiles();
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => SizedBox(
      height: MediaQuery.of(context).size.height * .6,
      child: StatefulBuilder(
        builder: (context, set) => Column(children: [
          ListTile(
            leading: const Icon(Icons.copy),
            title: const Text('نسخ اسم المستخدم'),
            onTap: () {
              Clipboard.setData(ClipboardData(text: name));
              Navigator.pop(context);
            },
          ),
          const Divider(),
          Expanded(
            child: FutureBuilder<List<Json>>(
              future: people,
              builder: (context, s) {
                if (s.hasError) return Center(child: Text(errorText(s.error!)));
                if (!s.hasData) return const Skeleton.list();
                if (s.data!.isEmpty) return const Empty(Icons.person_add_alt, 'تابع أشخاصاً لتشارك معهم');
                return ListView(children: [
                  for (final u in s.data!)
                    ListTile(
                      leading: Avatar(u, story: false),
                      title: Text(u['username'] as String),
                      trailing: FilledButton(
                        onPressed: sent.contains(u['id'])
                            ? null
                            : () async {
                                set(() => sent.add(u['id'] as String));
                                final ok = await attempt(context, () => sendMessage(u['id'] as String, body: name));
                                if (!ok && context.mounted) set(() => sent.remove(u['id']));
                              },
                        child: Text(sent.contains(u['id']) ? 'أُرسل' : 'إرسال'),
                      ),
                    ),
                ]);
              },
            ),
          ),
        ]),
      ),
    ),
  );
}

Future<void> openByUsername(BuildContext context, String username) => attempt(context, () async {
      final r = await sb.from('profiles').select('id').eq('username', username).maybeSingle();
      if (!context.mounted) return;
      r == null ? toast(context, 'الحساب غير متاح') : openProfile(context, r['id'] as String);
    });
