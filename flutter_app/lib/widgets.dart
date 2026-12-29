import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'data.dart';
import 'publishing.dart';
import 'marks.dart';
import 'media.dart';
import 'chat.dart';
import 'stories.dart';
import 'profile.dart';

/// صورة الحساب: حلقة حمراء عند وجود قصة، والضغط عليها يفتح القصة
class Avatar extends StatelessWidget {
  const Avatar(this.profile, {super.key, this.size = 40, this.story = true});
  final Json profile;
  final double size;
  final bool story;

  @override
  Widget build(BuildContext context) {
    final path = (profile['avatar'] ?? '') as String;
    final letter = ((profile['username'] ?? '?') as String).characters.firstOrNull?.toUpperCase() ?? '?';
    final image = ClipRRect(
      borderRadius: BorderRadius.circular(size * .36),
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        color: const Color(0xFFF50263),
        child: path.isEmpty
            ? Text(letter, style: TextStyle(color: Colors.white, fontSize: size * .4, fontWeight: FontWeight.w600))
            : CachedNetworkImage(imageUrl: avatarUrl(path), width: size, height: size, fit: BoxFit.cover),
      ),
    );
    if (!story) return image;
    return ListenableBuilder(
      listenable: Listenable.merge([activeStories, seenStories]),
      builder: (context, _) {
        final list = activeStories.value[profile['id']];
        if (list == null) return image;
        return GestureDetector(
          onTap: () => openStory(context, list),
          child: Container(
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular((size + 5) * .38),
              gradient: LinearGradient(colors: list.every((s) => seenStories.value.contains(s['id']))
                  ? const [Color(0xFF9AA0AE), Color(0xFF9AA0AE)]
                  : const [Color(0xFFFF2D55), Color(0xFFFF5E3A)]),
            ),
            child: image,
          ),
        );
      },
    );
  }
}

void openProfile(BuildContext context, String id) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfileScreen(userId: id)));

/// الإعجاب المشترك بين المنشور والمقطع: يتغير القلب فوراً ويُلغى إن فشل الحفظ
mixin Likes<T extends StatefulWidget> on State<T> {
  Json get post;
  bool liked = false;
  late int likes = post['like_count'] as int;

  bool get hideLikes => ((post['profile'] as Json)['hide_likes'] == true || post['hide_likes'] == true) && post['author'] != myId;

  @override
  void initState() {
    super.initState();
    sb.from('likes').select().eq('post_id', post['id'] as String).eq('user_id', myId).maybeSingle().then((r) {
      if (mounted) setState(() => liked = r != null);
    }).catchError((Object _) {});
  }

  Future<void> like() async {
    final on = !liked;
    void show(bool v) => setState(() {
          liked = v;
          likes += v ? 1 : -1;
        });
    show(on);
    final row = <String, Object>{'post_id': post['id'] as String, 'user_id': myId};
    final ok = await attempt(context, () => on ? sb.from('likes').insert(row) : sb.from('likes').delete().match(row));
    if (!ok && mounted) show(!on);
  }
}

void openComments(BuildContext context, Json post) => showModalBottomSheet<void>(
    context: context, isScrollControlled: true, useSafeArea: true, showDragHandle: true, builder: (_) => Comments(post));

void sharePost(BuildContext context, Json post) => showModalBottomSheet<void>(
    context: context, isScrollControlled: true, useSafeArea: true, showDragHandle: true, builder: (_) => SharePost(post));

Future<void> postAction(BuildContext context, Json p, String action, VoidCallback onChanged) async {
  if (action == 'manage') {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ManagePost(p)));
    if (changed == true) onChanged();
    return;
  }
  final ok = await attempt(context, () async {
    if (action == 'delete') {
      await sb.from('posts').delete().eq('id', p['id'] as String);
      await sb.storage.from('media').remove([p['media_path'] as String]);
    } else {
      await sb.from('reports').insert({'reporter': myId, 'post_id': p['id'], 'reason': 'spam'});
    }
  });
  if (ok && context.mounted) {
    toast(context, action == 'delete' ? 'تم الحذف' : 'وصل بلاغك');
    if (action == 'delete') onChanged();
  }
}

List<PopupMenuEntry<String>> postMenu(Json p) => [
      if (p['author'] == myId) ...const [
        PopupMenuItem(value: 'manage', child: Text('إعدادات المنشور')),
        PopupMenuItem(value: 'delete', child: Text('حذف')),
      ] else
        const PopupMenuItem(value: 'report', child: Text('إبلاغ')),
    ];

double? frameRatio(Json post) {
  final f = post['frame'];
  final r = f is Map ? f['r'] : null;
  return r is num && r > 0 ? r.toDouble().clamp(.8, 1.91) : null;
}

/// أبعاد ما عُرض سابقاً حتى لا تقفز الصفحة عند العودة إليه
final _ratios = <String, double>{};

class PostCard extends StatefulWidget {
  const PostCard(this.post, {super.key, required this.onChanged});
  final Json post;
  final VoidCallback onChanged;

  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> with Likes<PostCard> {
  @override
  Json get post => widget.post;
  late double ratio = frameRatio(widget.post) ?? _ratios[widget.post['media_path']] ?? 4 / 5;

  @override
  Widget build(BuildContext context) {
    final p = widget.post;
    final author = p['profile'] as Json;
    final video = p['media_type'] == 'video';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (p['reposter'] != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Row(children: [
            const Icon(Icons.repeat, size: 15, color: Colors.grey),
            const SizedBox(width: 6),
            Text('أعاد ${p['reposter']} النشر', style: const TextStyle(fontSize: 12, color: Colors.grey)),
          ]),
        ),
      ListTile(
        leading: Avatar(author, size: 36),
        title: Text(author['username'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
        onTap: () => openProfile(context, p['author'] as String),
        trailing: PopupMenuButton<String>(
          onSelected: (v) => postAction(context, p, v, widget.onChanged),
          itemBuilder: (_) => postMenu(p),
        ),
      ),
      GestureDetector(
        onDoubleTap: () {
          if (!liked) like();
        },
        child: AspectRatio(
          aspectRatio: ratio,
          child: Stack(fit: StackFit.expand, children: [
            Media(p, key: ValueKey(p['id']), onRatio: (r) {
              final next = (frameRatio(p) ?? r).clamp(.8, 1.91).toDouble();
              _ratios[p['media_path'] as String] = next;
              if (mounted && (next - ratio).abs() > .01) setState(() => ratio = next);
            }),
            if (video) const Positioned(left: 8, bottom: 14, child: MuteButton()),
          ]),
        ),
      ),
      Row(children: [
        IconButton(onPressed: like, icon: Icon(liked ? Icons.favorite : Icons.favorite_border, color: liked ? const Color(0xFFFF2D55) : null)),
        if (!hideLikes) Text('$likes'),
        if (p['comments_off'] != true) ...[
          IconButton(onPressed: () => openComments(context, p), icon: const Icon(Icons.mode_comment_outlined)),
          Text('${p['comment_count']}'),
        ],
        if (p['allow_share'] != false || p['author'] == myId) IconButton(onPressed: () => sharePost(context, p), icon: const Icon(Icons.send_outlined)),
        if (p['author'] != myId && p['allow_repost'] != false) MarkButton.repost(p),
        const Spacer(),
        MarkButton.save(p),
      ]),
      if ((p['caption'] as String).isNotEmpty)
        Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('${author['username']}  ${p['caption']}')),
      const SizedBox(height: 12),
    ]);
  }
}

class MuteButton extends StatelessWidget {
  const MuteButton({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: muted,
        builder: (_, m, __) => IconButton.filled(
          style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
          iconSize: 18,
          onPressed: () => muted.value = !m,
          icon: Icon(m ? Icons.volume_off : Icons.volume_up),
        ),
      );
}

class Comments extends StatefulWidget {
  const Comments(this.post, {super.key});
  final Json post;

  @override
  State<Comments> createState() => _CommentsState();
}

class _CommentsState extends State<Comments> {
  final body = TextEditingController();
  late Future<List<Json>> list = load();

  Future<List<Json>> load() => sb.from('comments').select('*, profile:profiles!comments_author_fkey(*)').eq('post_id', widget.post['id']).order('created_at', ascending: true);

  Future<void> send() async {
    final text = body.text.trim();
    if (text.isEmpty) return;
    final ok = await attempt(context, () => sb.from('comments').insert({'post_id': widget.post['id'], 'author': myId, 'body': text}));
    if (ok && mounted) {
      body.clear();
      setState(() => list = load());
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SizedBox(
          height: MediaQuery.of(context).size.height * .6,
          child: Column(children: [
            Expanded(
              child: FutureBuilder<List<Json>>(
                future: list,
                builder: (context, s) {
                  if (!s.hasData) return const Center(child: CircularProgressIndicator());
                  if (s.data!.isEmpty) return const Center(child: Text('كن أول من يعلّق'));
                  return ListView(children: [
                    for (final c in s.data!)
                      ListTile(leading: Avatar(c['profile'] as Json, size: 34), title: Text((c['profile'] as Json)['username'] as String), subtitle: Text(c['body'] as String)),
                  ]);
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(children: [
                Expanded(child: TextField(controller: body, maxLength: 500, decoration: const InputDecoration(hintText: 'أضف تعليقاً', counterText: ''))),
                IconButton(onPressed: send, icon: const Icon(Icons.send)),
              ]),
            ),
          ]),
        ),
      );
}
