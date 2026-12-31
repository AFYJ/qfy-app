import 'package:flutter/material.dart';
import 'data.dart';
import 'ui.dart';
import 'media.dart';
import 'widgets.dart';

class Activity extends StatefulWidget {
  const Activity({super.key});

  @override
  State<Activity> createState() => _ActivityState();
}

class _ActivityState extends State<Activity> {
  List<Json>? items;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (failed) setState(() => failed = false);
    final ok = await attempt(context, () async {
        final rows = await sb
            .from('notifications')
            .select('*, who:profiles!notifications_actor_fkey(*), post:posts(*, profile:profiles!posts_author_fkey(*))')
            .eq('user_id', myId)
            .order('created_at', ascending: false)
            .limit(60);
        if (!mounted) return;
        setState(() => items = rows);
        await sb.from('notifications').update({'read': true}).eq('user_id', myId).eq('read', false);
      });
    if (!ok && mounted) setState(() => failed = true);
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

  String label(Json n) => switch (n['type'] as String) {
        'like' => 'أعجبه منشورك',
        'comment' => 'علّق: ${n['body']}',
        'reply' => 'رد على تعليقك: ${n['body']}',
        'follow' => 'بدأ بمتابعتك',
        'request' => 'يطلب متابعتك',
        'accepted' => 'قبل طلب متابعتك',
        'mention' => 'أشار إليك',
        _ => 'تفاعل معك',
      };

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('الإشعارات')),
        body: items == null
            ? Waiting(failed: failed, retry: load)
            : RefreshIndicator(
                onRefresh: load,
                child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
                  if (items!.isEmpty) const Empty(Icons.favorite_border, 'لا توجد إشعارات بعد', hint: 'الإعجابات والتعليقات والمتابعات تظهر هنا'),
                  for (final n in items!)
                    ListTile(
                      leading: Avatar(n['who'] as Json),
                      title: Text((n['who'] as Json)['username'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text('${label(n)} · ${timeAgo(n['created_at'] as String)}', maxLines: 2, overflow: TextOverflow.ellipsis),
                      onTap: () => openProfile(context, n['actor'] as String),
                      trailing: n['type'] == 'request'
                          ? Row(mainAxisSize: MainAxisSize.min, children: [
                              IconButton.filled(onPressed: () => answer(n, true), icon: const Icon(Icons.check)),
                              IconButton(onPressed: () => answer(n, false), icon: const Icon(Icons.close)),
                            ])
                          : n['post'] == null
                              ? null
                              : GestureDetector(
                                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                                    builder: (context) => Scaffold(
                                      appBar: AppBar(title: const Text('المنشور')),
                                      body: ListView(children: [PostCard(n['post'] as Json, onChanged: () => Navigator.pop(context))]),
                                    ),
                                  )),
                                  child: SizedBox(width: 46, height: 46, child: PostThumb(n['post'] as Json)),
                                ),
                    ),
                ]),
              ),
      );
}
