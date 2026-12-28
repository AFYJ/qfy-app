import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'data.dart';
import 'profile.dart';

class Avatar extends StatelessWidget {
  const Avatar(this.profile, {super.key, this.size = 40, this.ring = false});
  final Json profile;
  final double size;
  final bool ring;

  @override
  Widget build(BuildContext context) {
    final path = (profile['avatar'] ?? '') as String;
    final letter = ((profile['username'] ?? '?') as String).characters.first.toUpperCase();
    final radius = BorderRadius.circular(size * .36);
    final image = ClipRRect(
      borderRadius: radius,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        color: const Color(0xFF0A5BFF),
        child: path.isEmpty
            ? Text(letter, style: TextStyle(color: Colors.white, fontSize: size * .4, fontWeight: FontWeight.w600))
            : CachedNetworkImage(imageUrl: avatarUrl(path), width: size, height: size, fit: BoxFit.cover),
      ),
    );
    if (!ring) return image;
    return Container(
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular((size + 5) * .38),
        gradient: const LinearGradient(colors: [Color(0xFFFF2D55), Color(0xFFFF5E3A)]),
      ),
      child: image,
    );
  }
}

void openProfile(BuildContext context, String id) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfileScreen(userId: id)));

/// صورة أو فيديو من التخزين الخاص. المسار هو مفتاح الذاكرة فلا يُعاد التنزيل
class Media extends StatefulWidget {
  const Media(this.post, {super.key, this.fit = BoxFit.cover, this.autoplay = false});
  final Json post;
  final BoxFit fit;
  final bool autoplay;

  @override
  State<Media> createState() => _MediaState();
}

class _MediaState extends State<Media> {
  VideoPlayerController? video;
  String? url;
  bool failed = false;

  bool get isVideo => widget.post['media_type'] == 'video';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final u = await mediaUrl(widget.post['media_path'] as String);
      if (!mounted) return;
      setState(() => url = u);
      if (isVideo && widget.autoplay) await start();
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> start() async {
    if (video != null || url == null) return;
    final c = VideoPlayerController.networkUrl(Uri.parse(url!));
    video = c;
    await c.initialize();
    if (!mounted) return;
    await c.setLooping(true);
    await c.play();
    setState(() {});
  }

  Future<void> toggle() async {
    final c = video;
    if (c == null) return start();
    c.value.isPlaying ? await c.pause() : await c.play();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (failed) return const Center(child: Icon(Icons.broken_image_outlined));
    if (url == null) return const ColoredBox(color: Color(0x22000000));
    if (!isVideo) {
      return CachedNetworkImage(imageUrl: url!, cacheKey: widget.post['media_path'] as String, fit: widget.fit, width: double.infinity, height: double.infinity);
    }
    final c = video;
    final ready = c != null && c.value.isInitialized;
    return GestureDetector(
      onTap: toggle,
      child: ColoredBox(
        color: Colors.black,
        child: Stack(alignment: Alignment.center, children: [
          if (ready) FittedBox(fit: widget.fit, clipBehavior: Clip.hardEdge, child: SizedBox(width: c.value.size.width, height: c.value.size.height, child: VideoPlayer(c))),
          if (!ready || !c.value.isPlaying) const Icon(Icons.play_circle_fill, color: Colors.white70, size: 56),
        ]),
      ),
    );
  }
}

class PostCard extends StatefulWidget {
  const PostCard(this.post, {super.key, required this.onChanged});
  final Json post;
  final VoidCallback onChanged;

  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> {
  bool liked = false;
  late int likes = widget.post['like_count'] as int;

  @override
  void initState() {
    super.initState();
    sb.from('likes').select().eq('post_id', widget.post['id']).eq('user_id', myId).maybeSingle().then((r) {
      if (mounted) setState(() => liked = r != null);
    }).catchError((Object _) {});
  }

  /// يتغير القلب فوراً ويُلغى إن فشل الحفظ
  Future<void> like() async {
    final on = !liked;
    void show(bool v) => setState(() {
          liked = v;
          likes += v ? 1 : -1;
        });
    show(on);
    final row = <String, Object>{'post_id': widget.post['id'] as String, 'user_id': myId};
    final ok = await attempt(context, () => on ? sb.from('likes').insert(row) : sb.from('likes').delete().match(row));
    if (!ok && mounted) show(!on);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.post;
    final author = p['profile'] as Json;
    final mine = p['author'] == myId;
    final hide = author['hide_likes'] == true && !mine;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ListTile(
        leading: Avatar(author),
        title: Text(author['username'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
        onTap: () => openProfile(context, p['author'] as String),
        trailing: PopupMenuButton<String>(
          onSelected: (v) async {
            final ok = await attempt(context, () async {
              if (v == 'delete') {
                await sb.from('posts').delete().eq('id', p['id']);
                await sb.storage.from('media').remove([p['media_path'] as String]);
              } else {
                await sb.from('reports').insert({'reporter': myId, 'post_id': p['id'], 'reason': 'spam'});
              }
            });
            if (ok && context.mounted) {
              toast(context, v == 'delete' ? 'تم الحذف' : 'وصل بلاغك');
              if (v == 'delete') widget.onChanged();
            }
          },
          itemBuilder: (_) => [
            if (mine) const PopupMenuItem(value: 'delete', child: Text('حذف')) else const PopupMenuItem(value: 'report', child: Text('إبلاغ')),
          ],
        ),
      ),
      GestureDetector(
        onDoubleTap: () {
          if (!liked) like();
        },
        child: AspectRatio(aspectRatio: p['media_type'] == 'video' ? 4 / 5 : 1, child: Media(p, key: ValueKey(p['id']))),
      ),
      Row(children: [
        IconButton(onPressed: like, icon: Icon(liked ? Icons.favorite : Icons.favorite_border, color: liked ? const Color(0xFFFF2D55) : null)),
        Text(hide ? '' : '$likes'),
        const SizedBox(width: 8),
        IconButton(
          onPressed: () => showModalBottomSheet<void>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => Comments(p)),
          icon: const Icon(Icons.mode_comment_outlined),
        ),
        Text('${p['comment_count']}'),
      ]),
      if ((p['caption'] as String).isNotEmpty)
        Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('${author['username']}  ${p['caption']}')),
      const Divider(),
    ]);
  }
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
