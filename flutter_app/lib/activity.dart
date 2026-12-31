import 'package:flutter/material.dart';
import 'account.dart';
import 'data.dart';
import 'media.dart';
import 'profile.dart';
import 'social.dart';
import 'stories.dart';
import 'ui.dart';
import 'widgets.dart';

class Activity extends StatefulWidget {
  const Activity({super.key});

  @override
  State<Activity> createState() => _ActivityState();
}

class _ActivityState extends State<Activity> {
  List<Json>? items;
  /// غير المقروءة عند الفتح، تبقى مظللة حتى أغادر الصفحة
  final fresh = <String>{};
  int want = 60;
  bool failed = false, more = false, loading = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (loading) return;
    loading = true;
    if (failed) setState(() => failed = false);
    final ok = await attempt(context, () async {
      final rows = await sb
          .from('notifications')
          .select('*, who:profiles!notifications_actor_fkey(*), post:posts(*, profile:profiles!posts_author_fkey(*))')
          .eq('user_id', myId)
          .order('created_at', ascending: false)
          .limit(want);
      if (!mounted) return;
      setState(() {
        items = [for (final n in rows) if (n['who'] != null) n];
        more = rows.length == want;
        fresh.addAll([for (final n in rows) if (n['read'] != true) n['id'] as String]);
      });
      await sb.from('notifications').update({'read': true}).eq('user_id', myId).eq('read', false);
    });
    loading = false;
    if (!ok && mounted && items == null) setState(() => failed = true);
  }

  Future<void> answer(Json n, bool accept) async {
    final row = <String, Object>{'follower': n['actor'] as String, 'following': myId};
    await attempt(context, () async {
      if (accept) {
        await sb.from('follows').update({'status': 'active'}).match(row);
      } else {
        await sb.from('follows').delete().match(row);
      }
    });
    await load();
  }

  /// الإعجابات على الشيء نفسه في سطر واحد
  List<List<Json>> grouped() {
    final out = <String, List<Json>>{};
    for (final n in items!) {
      final likes = n['type'] == 'like' || n['type'] == 'comment_like';
      out.putIfAbsent(likes ? '${n['type']}-${n['post_id']}-${n['body']}' : n['id'] as String, () => []).add(n);
    }
    return out.values.toList();
  }

  String label(Json n, bool many) {
    final story = (n['post'] as Map?)?['kind'] == 'story';
    return switch (n['type'] as String) {
      'like' => '${many ? 'أعجبهم' : (story ? 'أعجبته' : 'أعجبه')} ${story ? 'قصتك' : ((n['post'] as Map?)?['kind'] == 'reel' ? 'مقطعك' : 'منشورك')}',
      'comment_like' => '${many ? 'أعجبهم' : 'أعجبه'} تعليقك: ${n['body']}',
      'comment' => 'علّق: ${n['body']}',
      'reply' => 'رد على تعليقك: ${n['body']}',
      'follow' => 'بدأ بمتابعتك',
      'request' => 'يطلب متابعتك',
      'accepted' => 'قبل طلب متابعتك',
      'mention' => 'أشار إليك',
      'login' => 'تسجيل دخول جديد إلى حسابك: ${n['body']}',
      _ => 'تفاعل معك',
    };
  }

  void show(Json post) {
    if (post['kind'] == 'story') {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => StoryViewer([
            [post]
          ])));
    } else {
      openPost(context, post);
    }
  }

  void tap(Json n) {
    final post = n['post'] as Json?;
    if (n['type'] == 'login') {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const Sessions()));
    } else if (post == null) {
      openProfile(context, n['actor'] as String);
    } else if (const ['comment', 'reply', 'comment_like'].contains(n['type'])) {
      openComments(context, post);
    } else {
      show(post);
    }
  }

  Widget tile(List<Json> group) {
    final n = group.first;
    final who = n['who'] as Json;
    final others = group.length - 1;
    final post = n['post'] as Json?;
    return ListTile(
      tileColor: group.any((x) => fresh.contains(x['id'])) ? Theme.of(context).colorScheme.primary.withAlpha(22) : null,
      leading: GestureDetector(onTap: () => openProfile(context, n['actor'] as String), child: Avatar(who)),
      title: Text('${who['username']}${others == 0 ? '' : (others == 1 ? ' و${(group[1]['who'] as Json)['username']}' : ' و$others آخرون')}', style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text('${label(n, others > 0)} · ${timeAgo(n['created_at'] as String)}', maxLines: 2, overflow: TextOverflow.ellipsis),
      onTap: () => tap(n),
      trailing: switch (n['type']) {
        'request' => Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton.filled(tooltip: 'قبول', onPressed: () => answer(n, true), icon: const Icon(Icons.check)),
            IconButton(tooltip: 'رفض', onPressed: () => answer(n, false), icon: const Icon(Icons.close)),
          ]),
        'follow' => FollowButton(who, key: ValueKey(who['id'])),
        _ => post == null ? null : GestureDetector(onTap: () => show(post), child: SizedBox(width: 46, height: 46, child: PostThumb(post))),
      },
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('الإشعارات')),
        body: items == null
            ? Waiting(failed: failed, retry: load)
            : RefreshIndicator(
                onRefresh: load,
                child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
                  if (items!.isEmpty) const Empty(Icons.favorite_border, 'لا توجد إشعارات بعد', hint: 'الإعجابات والتعليقات والمتابعات تظهر هنا'),
                  for (final g in grouped()) tile(g),
                  if (more)
                    TextButton(
                        onPressed: () {
                          want += 60;
                          load();
                        },
                        child: const Text('عرض الأقدم')),
                ]),
              ),
      );
}
