import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'settings.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'comments.dart';
import 'data.dart';
import 'people.dart';
import 'search.dart';
import 'ui.dart';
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
            : CachedNetworkImage(imageUrl: avatarUrl(path), width: size, height: size, fit: BoxFit.cover, memCacheWidth: (size * MediaQuery.devicePixelRatioOf(context) * 1.5).round()),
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

/// انتظار، وعند الفشل زر إعادة المحاولة بدل دائرة لا تنتهي
class Waiting extends StatelessWidget {
  const Waiting({super.key, required this.failed, required this.retry});
  final bool failed;
  final VoidCallback retry;

  @override
  Widget build(BuildContext context) => Center(
        child: failed
            ? Column(mainAxisSize: MainAxisSize.min, children: [
                const Text('تعذر التحميل. تحقق من الإنترنت'),
                const SizedBox(height: 12),
                FilledButton(onPressed: retry, child: const Text('إعادة المحاولة')),
              ])
            : const Skeleton.list(),
      );
}

void openProfile(BuildContext context, String id) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfileScreen(userId: id)));

/// الإعجاب المشترك بين المنشور والمقطع: يتغير القلب فوراً ويُلغى إن فشل الحفظ
mixin Likes<T extends StatefulWidget> on State<T> {
  Json get post;
  late bool liked = post['liked'] == true;
  late int likes = post['like_count'] as int;
  bool _liking = false, _touched = false;

  bool get hideLikes => ((post['profile'] as Json)['hide_likes'] == true || post['hide_likes'] == true) && post['author'] != myId;

  @override
  void initState() {
    super.initState();
    if (post['liked'] != null) return;
    sb.from('likes').select().eq('post_id', post['id'] as String).eq('user_id', myId).maybeSingle().then((r) {
      if (_touched) return;
      post['liked'] = r != null;
      if (mounted) setState(() => liked = r != null);
    }).catchError((Object _) {});
  }

  /// الحالة تُحفظ في المنشور نفسه فتبقى بعد التمرير
  void _show(bool on, int count) {
    post['liked'] = on;
    post['like_count'] = count;
    if (mounted) {
      setState(() {
        liked = on;
        likes = count;
      });
    }
  }

  Future<void> like() async {
    if (_liking) return;
    _liking = _touched = true;
    final on = !liked, before = likes;
    _show(on, before + (on ? 1 : -1));
    final row = <String, Object>{'post_id': post['id'] as String, 'user_id': myId};
    try {
      on ? await sb.from('likes').insert(row) : await sb.from('likes').delete().match(row);
    } on PostgrestException catch (e) {
      // كان معجَباً به من قبل
      if (e.code == '23505') {
        _show(true, before);
      } else {
        _show(!on, before);
        if (mounted) toast(context, errorText(e));
      }
    } catch (e) {
      _show(!on, before);
      if (mounted) toast(context, errorText(e));
    } finally {
      _liking = false;
    }
  }
}

Future<void> openComments(BuildContext context, Json post) => showModalBottomSheet<void>(
    context: context, isScrollControlled: true, useSafeArea: true, showDragHandle: true, builder: (_) => Comments(post));

Future<void> sharePost(BuildContext context, Json post) => showModalBottomSheet<void>(
    context: context, isScrollControlled: true, useSafeArea: true, showDragHandle: true, builder: (_) => SharePost(post));

Future<void> postAction(BuildContext context, Json p, String action, VoidCallback onChanged) async {
  if (action == 'manage') {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ManagePost(p)));
    if (changed == true) onChanged();
    return;
  }
  if (action == 'delete' && (!await confirm(context, 'حذف هذا المنشور نهائياً؟ لا يمكن التراجع.', 'حذف') || !context.mounted)) return;
  final ok = await attempt(context, () async {
    if (action == 'delete') {
      await sb.from('posts').delete().eq('id', p['id'] as String);
      await sb.storage.from('media').remove(mediaFiles(p));
    } else if (action == 'hide') {
      await sb.from('hidden_posts').upsert({'user_id': myId, 'post_id': p['id']}, onConflict: 'user_id,post_id', ignoreDuplicates: true);
      hiddenPosts.add(p['id'] as String);
    } else {
      await sb.from('reports').insert({'reporter': myId, 'post_id': p['id'], 'reason': 'spam'});
    }
  });
  if (ok && context.mounted) {
    toast(context, action == 'delete' ? 'تم الحذف' : (action == 'hide' ? 'لن يظهر لك هذا المنشور' : 'وصل بلاغك'));
    if (action != 'report') onChanged();
  }
}

List<PopupMenuEntry<String>> postMenu(Json p) => [
      if (p['author'] == myId) ...const [
        PopupMenuItem(value: 'manage', child: Text('إعدادات المنشور')),
        PopupMenuItem(value: 'delete', child: Text('حذف')),
      ] else ...const [
        PopupMenuItem(value: 'hide', child: Text('لا أريد رؤية هذا')),
        PopupMenuItem(value: 'report', child: Text('إبلاغ')),
      ],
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
        subtitle: ((p['location'] as String?) ?? '').isEmpty ? null : Text(p['location'] as String, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
        onTap: () => openProfile(context, p['author'] as String),
        trailing: PopupMenuButton<String>(
          onSelected: (v) => postAction(context, p, v, widget.onChanged),
          itemBuilder: (_) => postMenu(p),
        ),
      ),
      HeartTap(
        onDoubleTap: () {
          if (!liked) like();
        },
        onTap: video ? null : () => openPhoto(context, p),
        child: ViewCounter(p, child: AspectRatio(
          aspectRatio: ratio,
          child: Stack(fit: StackFit.expand, children: [
            if (((p['extra_media'] as List?) ?? const []).isNotEmpty) Album(p) else Media(p, key: ValueKey(p['id']), onRatio: (r) {
              final next = (frameRatio(p) ?? r).clamp(.8, 1.91).toDouble();
              _ratios[p['media_path'] as String] = next;
              if (mounted && (next - ratio).abs() > .01) setState(() => ratio = next);
            }),
            if (video) const Positioned(left: 8, bottom: 14, child: MuteButton()),
          ]),
        )),
      ),
      if (p['ai_label'] == true) const Padding(padding: EdgeInsets.fromLTRB(16, 6, 16, 0), child: Text('محتوى أُنشئ أو عُدّل بالذكاء الاصطناعي', style: TextStyle(fontSize: 12, color: Colors.grey))),
      if (scheduled(p)) Padding(padding: const EdgeInsets.fromLTRB(16, 6, 16, 0), child: Text('مجدول، لا يراه غيرك بعد', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.primary))),
      Row(children: [
        IconButton(onPressed: like, icon: Icon(liked ? Icons.favorite : Icons.favorite_border, color: liked ? const Color(0xFFFF2D55) : null)),
        if (!hideLikes)
          GestureDetector(
            onTap: p['author'] == myId ? () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => LikedBy(p['id'] as String))) : null,
            child: Padding(padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4), child: Text('$likes')),
          ),
        if (p['comments_off'] != true) ...[
          IconButton(onPressed: () async {
            await openComments(context, p);
            if (mounted) setState(() {});
          }, icon: const Icon(Icons.mode_comment_outlined)),
          Text('${p['comment_count']}'),
        ],
        if (p['allow_share'] != false || p['author'] == myId) IconButton(onPressed: () => sharePost(context, p), icon: const Icon(Icons.send_outlined)),
        if (p['author'] != myId && p['allow_repost'] != false) MarkButton.repost(p),
        const Spacer(),
        MarkButton.save(p),
      ]),
      if ((p['caption'] as String).isNotEmpty)
        Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 4), child: RichCaption(p['caption'] as String, lead: author['username'] as String, lines: 3)),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(timeAgo(p['created_at'] as String), style: const TextStyle(fontSize: 11, color: Colors.grey))),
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


/// عدة صور يقلّبها المشاهد دون تمديد
class Album extends StatefulWidget {
  const Album(this.post, {super.key});
  final Json post;

  @override
  State<Album> createState() => _AlbumState();
}

class _AlbumState extends State<Album> {
  int page = 0;

  @override
  Widget build(BuildContext context) {
    final p = widget.post;
    final items = <Json>[
      p,
      for (final m in p['extra_media'] as List) {...p, 'media_path': m, 'media_type': 'image', 'frame': {'fit': 'contain'}, 'overlays': const []},
    ];
    return Stack(children: [
      PageView(
        onPageChanged: (i) => setState(() => page = i),
        children: [
          for (final item in items)
            item['media_type'] == 'video'
                ? Media(item, key: ValueKey(item['media_path']))
                : GestureDetector(onTap: () => openPhoto(context, item), child: Media(item, key: ValueKey(item['media_path']))),
        ],
      ),
      Positioned(
        bottom: 8,
        left: 0,
        right: 0,
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (var i = 0; i < items.length; i++)
            Container(width: 7, height: 7, margin: const EdgeInsets.symmetric(horizontal: 2), decoration: BoxDecoration(shape: BoxShape.circle, color: i == page ? const Color(0xFFF50263) : Colors.white70)),
        ]),
      ),
    ]);
  }
}

/// تُحتسب المشاهدة مرة لكل حساب بعد ثانيتين من ظهور الفيديو
class ViewCounter extends StatefulWidget {
  const ViewCounter(this.post, {super.key, required this.child});
  final Json post;
  final Widget child;

  @override
  State<ViewCounter> createState() => _ViewCounterState();
}

class _ViewCounterState extends State<ViewCounter> {
  static final _done = <String>{};
  Timer? wait;

  @override
  void dispose() {
    wait?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.post;
    if (p['media_type'] != 'video' || p['author'] == myId) return widget.child;
    final active = TabActive.of(context);
    if (!active) wait?.cancel();
    final id = p['id'] as String;
    return VisibilityDetector(
      key: ValueKey('view-$id-$hashCode'),
      onVisibilityChanged: (info) {
        wait?.cancel();
        if (!active || info.visibleFraction < .6 || _done.contains('$myId$id')) return;
        wait = Timer(const Duration(seconds: 2), () {
          if (!mounted) return;
          _done.add('$myId$id');
          sb.from('views').upsert({'post_id': id, 'user_id': myId}, onConflict: 'post_id,user_id', ignoreDuplicates: true).then((_) {}).catchError((Object _) {});
        });
      },
      child: widget.child,
    );
  }
}

/// قلب كبير يظهر عند الضغط مرتين
class HeartTap extends StatefulWidget {
  const HeartTap({super.key, required this.child, required this.onDoubleTap, this.onTap});
  final Widget child;
  final VoidCallback onDoubleTap;
  final VoidCallback? onTap;

  @override
  State<HeartTap> createState() => _HeartTapState();
}

class _HeartTapState extends State<HeartTap> with SingleTickerProviderStateMixin {
  late final beat = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));

  @override
  void dispose() {
    beat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: widget.onTap,
        onDoubleTap: () {
          HapticFeedback.lightImpact();
          if (!MediaQuery.of(context).disableAnimations) beat.forward(from: 0);
          widget.onDoubleTap();
        },
        child: Stack(alignment: Alignment.center, fit: StackFit.passthrough, children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: beat,
                builder: (_, __) {
                  final t = beat.value;
                  if (t == 0 || t == 1) return const SizedBox();
                  final grow = Curves.elasticOut.transform((t * 2).clamp(0.0, 1.0));
                  return Opacity(
                    opacity: t < .7 ? 1 : (1 - t) / .3,
                    child: Center(child: Transform.scale(scale: grow, child: const Icon(Icons.favorite, color: Colors.white, size: 96, shadows: [Shadow(blurRadius: 18, color: Colors.black45)]))),
                  );
                },
              ),
            ),
          ),
        ]),
      );
}

/// الصورة على كامل الشاشة، وتُكبَّر بإصبعين
void openPhoto(BuildContext context, Json post) => Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
        body: SafeArea(child: InteractiveViewer(maxScale: 4, child: SizedBox.expand(child: Media(post, fit: BoxFit.contain)))),
      ),
    ));

/// وصف فيه وسوم وإشارات تُضغط، ويُطوى إن طال
class RichCaption extends StatefulWidget {
  const RichCaption(this.text, {super.key, this.lead, this.lines = 2, this.style});
  final String text;
  final String? lead;
  final int lines;
  final TextStyle? style;

  @override
  State<RichCaption> createState() => _RichCaptionState();
}

class _RichCaptionState extends State<RichCaption> {
  final taps = <TapGestureRecognizer>[];
  bool open = false;

  void clear() {
    for (final t in taps) {
      t.dispose();
    }
    taps.clear();
  }

  @override
  void dispose() {
    clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    clear();
    final parts = <InlineSpan>[];
    final text = widget.text;
    var last = 0;
    for (final m in RegExp(r'#[\p{L}\p{M}\p{N}_]+|@[a-z0-9_.]*[a-z0-9_]', unicode: true).allMatches(text)) {
      final word = m[0]!;
      parts.add(TextSpan(text: text.substring(last, m.start)));
      final tap = TapGestureRecognizer()
        ..onTap = () => word.startsWith('#')
            ? Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SearchScreen(initial: word)))
            : openByUsername(context, word.substring(1));
      taps.add(tap);
      parts.add(TextSpan(text: word, recognizer: tap, style: const TextStyle(color: Color(0xFFF50263), fontWeight: FontWeight.w600)));
      last = m.end;
    }
    parts.add(TextSpan(text: text.substring(last)));
    return GestureDetector(
      onTap: () => setState(() => open = !open),
      child: Text.rich(
        TextSpan(children: [if (widget.lead != null) TextSpan(text: '${widget.lead}  ', style: const TextStyle(fontWeight: FontWeight.w700)), ...parts]),
        maxLines: open ? 14 : widget.lines,
        overflow: TextOverflow.ellipsis,
        style: widget.style,
      ),
    );
  }
}
