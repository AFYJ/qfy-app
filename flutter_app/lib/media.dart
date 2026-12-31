import 'dart:typed_data';
import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'data.dart';
import 'prefs.dart';

/// كتم الصوت مشترك بين كل المقاطع
final muted = ValueNotifier<bool>(false);

/// يخبر المشغّلات هل تبويبها ظاهر
class TabActive extends InheritedWidget {
  const TabActive({super.key, required this.active, required super.child});
  final bool active;

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<TabActive>()?.active ?? true;

  @override
  bool updateShouldNotify(TabActive old) => old.active != active;
}

final _played = <String>{};

/// الفيديو المحفوظ يُشغَّل من الهاتف. ما يُعاد تشغيله مرة ثانية يُحفظ فلا يستهلك الإنترنت بعدها
Future<VideoPlayerController> videoFor(String url, String path) async {
  try {
    final saved = await DefaultCacheManager().getFileFromCache(path);
    if (saved != null) return VideoPlayerController.file(File(saved.file.path));
    if (!_played.add(path)) {
      DefaultCacheManager().downloadFile(url, key: path).then((_) {}).catchError((Object _) {});
    }
  } catch (_) {}
  return VideoPlayerController.networkUrl(Uri.parse(url));
}

/// آخر المشغّلات تبقى جاهزة، فيعود المقطع من حيث توقف دون إعادة تحميل
final _ready = <String, VideoPlayerController>{};
const _keep = 3;

VideoPlayerController? _take(String path) {
  final c = _ready.remove(path);
  if (c == null || !c.value.hasError) return c;
  c.dispose();
  return null;
}

void _park(String path, VideoPlayerController c) {
  if (c.value.hasError) {
    c.dispose();
    return;
  }
  c.pause();
  _ready.remove(path)?.dispose();
  _ready[path] = c;
  while (_ready.length > _keep) {
    _ready.remove(_ready.keys.first)?.dispose();
  }
}

/// عند تبديل الحساب أو الخروج
void dropVideos() {
  for (final c in _ready.values) {
    c.dispose();
  }
  _ready.clear();
}

final _warming = <String, Future<void>>{};

/// يجهّز المقطع التالي قبل الوصول إليه
void preloadVideo(Json post) {
  if (post['media_type'] != 'video' || !autoplayVideos) return;
  final path = post['media_path'] as String;
  if (_ready.containsKey(path) || _warming.containsKey(path)) return;
  _warming[path] = () async {
    VideoPlayerController? c;
    try {
      c = await videoFor(await mediaUrl(path, 'media'), path);
      await c.initialize();
      await c.setLooping(true);
      _park(path, c);
    } catch (_) {
      await c?.dispose();
    } finally {
      _warming.remove(path);
    }
  }();
}

/// صورة أو فيديو. يعمل الفيديو وهو ظاهر فقط ويتوقف عند مغادرته
class Media extends StatefulWidget {
  const Media(this.post, {super.key, this.fit = BoxFit.cover, this.bucket = 'media', this.onRatio, this.onDuration, this.onReady, this.hold = false, this.tapToPause = false, this.decodeWidth});
  final int? decodeWidth;
  final bool tapToPause;
  final VoidCallback? onReady;
  final bool hold;
  final Json post;
  final BoxFit fit;
  final String bucket;
  final ValueChanged<double>? onRatio;
  final ValueChanged<Duration>? onDuration;

  @override
  State<Media> createState() => _MediaState();
}

class _MediaState extends State<Media> with WidgetsBindingObserver {
  final detector = UniqueKey();
  VideoPlayerController? video;
  ImageStream? stream;
  ImageStreamListener? listener;
  String? url;
  bool failed = false, visible = false, paused = false, starting = false, foreground = true, current = true, tab = true;
  double get volume {
    final f = widget.post['frame'];
    return muted.value || (f is Map && f['v'] == 0) ? 0 : 1;
  }

  bool get isVideo => widget.post['media_type'] == 'video';
  /// ينتظر لمسة: التشغيل التلقائي متوقف (القصص مستثناة)
  bool get waits => !autoplayVideos && widget.onDuration == null;
  bool get manual => widget.tapToPause || waits;
  bool keeps(Media w) => w.bucket == 'media' && w.onDuration == null;
  bool get shouldPlay => visible && !paused && !widget.hold && foreground && current && tab;

  @override
  void initState() {
    super.initState();
    paused = waits;
    WidgetsBinding.instance.addObserver(this);
    muted.addListener(applyVolume);
    reuse();
    load();
  }

  void reuse() {
    if (!isVideo || !keeps(widget)) return;
    final path = widget.post['media_path'] as String;
    final c = _take(path);
    if (c == null) return;
    video = c;
    url = cachedUrl(path);
    c.addListener(tick);
    applyVolume();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && video == c) widget.onRatio?.call(c.value.aspectRatio);
    });
  }

  void tick() {
    if (mounted) setState(() {});
  }

  void release(Media from) {
    final c = video;
    if (c == null) return;
    video = null;
    c.removeListener(tick);
    if (keeps(from) && c.value.isInitialized) {
      _park(from.post['media_path'] as String, c);
    } else {
      c.dispose();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    current = ModalRoute.of(context)?.isCurrent ?? true;
    tab = TabActive.of(context);
    sync();
  }

  @override
  void didUpdateWidget(Media old) {
    super.didUpdateWidget(old);
    if (old.post['media_path'] != widget.post['media_path']) {
      if (listener != null) stream?.removeListener(listener!);
      listener = null;
      release(old);
      url = null;
      reuse();
      load();
    } else if (old.hold != widget.hold) {
      sync();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    sync();
  }

  Future<void> load() async {
    if (failed) setState(() => failed = false);
    try {
      final u = await mediaUrl(widget.post['media_path'] as String, widget.bucket);
      if (!mounted) return;
      setState(() => url = u);
      if (!isVideo && (widget.onRatio != null || widget.onReady != null)) measure(u);
      sync();
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  void measure(String u) {
    final s = CachedNetworkImageProvider(u, cacheKey: widget.post['media_path'] as String).resolve(ImageConfiguration.empty);
    final l = ImageStreamListener((info, _) {
      if (!mounted) return;
      widget.onRatio?.call(info.image.width / info.image.height);
      widget.onReady?.call();
    }, onError: (_, __) {
      if (mounted) widget.onReady?.call();
    });
    s.addListener(l);
    stream = s;
    listener = l;
  }

  Future<void> sync() async {
    if (!isVideo || url == null) return;
    final c = video;
    if (c != null) {
      if (!c.value.isInitialized) return;
      shouldPlay ? await c.play() : await c.pause();
      return;
    }
    if (!shouldPlay || starting) return;
    starting = true;
    VideoPlayerController? made;
    try {
      final path = widget.post['media_path'] as String;
      await _warming[path];
      final warmed = keeps(widget) ? _take(path) : null;
      final next = made = warmed ?? await videoFor(url!, path);
      if (warmed == null) await next.initialize();
      if (!mounted) {
        keeps(widget) ? _park(widget.post['media_path'] as String, next) : await next.dispose();
        return;
      }
      video = next;
      await next.setLooping(true);
      await next.setVolume(volume);
      next.addListener(tick);
      widget.onRatio?.call(next.value.aspectRatio);
      widget.onDuration?.call(next.value.duration);
      if (shouldPlay) await next.play();
    } catch (_) {
      await made?.dispose();
      if (mounted) setState(() => failed = true);
    } finally {
      starting = false;
    }
  }

  void applyVolume() => video?.setVolume(volume);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    muted.removeListener(applyVolume);
    if (listener != null) stream?.removeListener(listener!);
    release(widget);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (failed) {
      return Center(child: IconButton(onPressed: load, icon: const Icon(Icons.refresh, size: 34, color: Colors.grey)));
    }
    const wait = ColoredBox(color: Color(0x14000000), child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
    if (url == null) return wait;
    if (!isVideo) {
      final alt = (widget.post['alt'] as String?) ?? '';
      final image = CachedNetworkImage(
        imageUrl: url!,
        cacheKey: widget.post['media_path'] as String,
        fit: widget.fit,
        memCacheWidth: widget.decodeWidth,
        width: double.infinity,
        height: double.infinity,
        placeholder: (_, __) => wait,
        errorWidget: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined)),
      );
      return alt.isEmpty ? image : Semantics(image: true, label: alt, child: image);
    }
    final c = video;
    final ready = c != null && c.value.isInitialized;
    return VisibilityDetector(
      key: detector,
      onVisibilityChanged: (v) {
        if (!mounted) return;
        visible = v.visibleFraction > .6;
        if (v.visibleFraction == 0 && manual) paused = waits;
        sync();
      },
      // في المقاطع اللمسة توقف وتشغّل، وفي غيرها تكتم الصوت
      child: GestureDetector(
        onTap: () {
          if (!manual) {
            muted.value = !muted.value;
            return;
          }
          setState(() => paused = !paused);
          sync();
        },
        onLongPressStart: (_) {
          paused = true;
          sync();
        },
        onLongPressEnd: (_) {
          paused = waits;
          sync();
        },
        child: ColoredBox(
          color: Colors.black,
          child: Stack(alignment: Alignment.center, fit: StackFit.expand, children: [
            if (ready) Framed(widget.post['frame'], fit: widget.fit, size: c.value.size, child: VideoPlayer(c)),
            if (ready) Overlays(widget.post['overlays']),
            if (!ready && !paused) const Center(child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
            if (manual && paused) const Center(child: IgnorePointer(child: Icon(Icons.play_arrow_rounded, color: Colors.white70, size: 84))),
            if (ready)
              Positioned(left: 0, right: 0, bottom: 0, child: VideoProgressIndicator(c, allowScrubbing: true, padding: const EdgeInsets.only(top: 12))),
          ]),
        ),
      ),
    );
  }
}

/// مربع في الشبكة: الصورة نفسها أو أول لقطة من الفيديو
class PostThumb extends StatelessWidget {
  const PostThumb(this.post, {super.key});
  final Json post;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    // 1.8 تكفي الصورة العريضة داخل مربع
    final decode = box.maxWidth.isFinite ? (box.maxWidth * MediaQuery.devicePixelRatioOf(context) * 1.8).round() : null;
    final cover = (post['cover_path'] as String?) ?? '';
    if (post['media_type'] != 'video') {
      final image = IgnorePointer(child: Media(post, decodeWidth: decode));
      if (((post['extra_media'] as List?) ?? const []).isEmpty) return image;
      return Stack(fit: StackFit.expand, children: [image, const Positioned(top: 6, left: 6, child: Icon(Icons.collections, color: Colors.white, size: 18, shadows: [Shadow(blurRadius: 6)]))]);
    }
    return Stack(fit: StackFit.expand, children: [
      if (cover.isNotEmpty)
        IgnorePointer(child: Media({'id': post['id'], 'media_path': cover, 'media_type': 'image'}, decodeWidth: decode))
      else
        FutureBuilder<Uint8List?>(
        future: videoThumb(post['media_path'] as String),
        builder: (_, s) => s.data == null
            ? const ColoredBox(color: Color(0xFF3A1426))
            : Image.memory(s.data!, fit: BoxFit.cover, gaplessPlayback: true),
      ),
      const Positioned(top: 6, left: 6, child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 22, shadows: [Shadow(blurRadius: 6)])),
    ]);
  });
}

double _num(Object? v, double fallback) => v is num ? v.toDouble() : fallback;

/// التكبير والتحريك كما اختارهما الناشر
class Framed extends StatelessWidget {
  const Framed(this.frame, {super.key, required this.fit, required this.size, required this.child});
  final Object? frame;
  final BoxFit fit;
  final Size size;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final f = frame is Map ? frame as Map : const {};
    final align = Alignment((-_num(f['x'], 0) / 100).clamp(-1.0, 1.0), (-_num(f['y'], 0) / 100).clamp(-1.0, 1.0));
    final chosen = f['fit'] == 'contain' ? BoxFit.contain : (f['fit'] == 'cover' ? BoxFit.cover : fit);
    return toned(
      f,
      ClipRect(
        child: Transform.scale(
          scale: _num(f['z'], 1).clamp(1.0, 3.0),
          alignment: align,
          child: FittedBox(fit: chosen, alignment: align, clipBehavior: Clip.hardEdge, child: SizedBox(width: size.width, height: size.height, child: child)),
        ),
      ),
    );
  }
}

const filterNames = [('', 'أصلي'), ('vivid', 'زاهي'), ('warm', 'دافئ'), ('cool', 'بارد'), ('mono', 'أبيض وأسود')];

/// الفلتر (f) والسطوع (b من -60 إلى 60)
Widget toned(Map<dynamic, dynamic> frame, Widget child) {
  final name = frame['f'], b = _num(frame['b'], 0).clamp(-60.0, 60.0);
  if ((name == null || name == '') && b == 0) return child;
  final m = switch (name) {
    'vivid' => <double>[1.3, -.22, -.03, 0, 0, -.08, 1.15, -.03, 0, 0, -.08, -.22, 1.34, 0, 0],
    'warm' => <double>[1.12, 0, 0, 0, 8, 0, 1.02, 0, 0, 2, 0, 0, .86, 0, 0],
    'cool' => <double>[.9, 0, 0, 0, 0, 0, 1, 0, 0, 2, 0, 0, 1.14, 0, 8],
    'mono' => <double>[.2126, .7152, .0722, 0, 0, .2126, .7152, .0722, 0, 0, .2126, .7152, .0722, 0, 0],
    _ => <double>[1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0],
  };
  for (final i in const [4, 9, 14]) {
    m[i] += b;
  }
  return ColorFiltered(colorFilter: ColorFilter.matrix([...m, 0, 0, 0, 1, 0]), child: child);
}

Color colorOf(Object? hex) {
  final v = hex is String && hex.length == 7 ? int.tryParse(hex.substring(1), radix: 16) : null;
  return v == null ? Colors.white : Color(0xFF000000 | v);
}

/// الكتابة والملصقات. الموضع والحجم نسبة من عرض الإطار
class Overlays extends StatelessWidget {
  const Overlays(this.items, {super.key, this.selected, this.onSelect, this.onMove});
  final Object? items;
  final int? selected;
  final ValueChanged<int>? onSelect;
  final void Function(int index, double dx, double dy)? onMove;

  @override
  Widget build(BuildContext context) {
    final list = items is List ? items as List : const [];
    return LayoutBuilder(
      builder: (_, box) => Stack(children: [
        for (var i = 0; i < list.length && i < 15; i++)
          if (list[i] is Map)
            Positioned(
              left: _num(list[i]['x'], .5).clamp(0.0, 1.0) * box.maxWidth,
              top: _num(list[i]['y'], .5).clamp(0.0, 1.0) * box.maxHeight,
              child: FractionalTranslation(
                translation: const Offset(-.5, -.5),
                child: GestureDetector(
                  onTap: onSelect == null ? null : () => onSelect!(i),
                  onPanUpdate: onMove == null ? null : (d) => onMove!(i, d.delta.dx / box.maxWidth, d.delta.dy / box.maxHeight),
                  child: DecoratedBox(
                    decoration: BoxDecoration(border: selected == i ? Border.all(color: const Color(0xFFFF8AB8), width: 1.5) : null),
                    child: Text('${list[i]['v']}',
                        softWrap: false,
                        style: TextStyle(
                            color: colorOf(list[i]['c']),
                            fontSize: _num(list[i]['s'], .08).clamp(.03, .6) * box.maxWidth,
                            fontWeight: FontWeight.w700,
                            shadows: const [Shadow(blurRadius: 6, color: Colors.black54)])),
                  ),
                ),
              ),
            ),
      ]),
    );
  }
}
