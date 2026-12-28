import 'dart:typed_data';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'data.dart';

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

/// صورة أو فيديو. يعمل الفيديو وهو ظاهر فقط ويتوقف عند مغادرته
class Media extends StatefulWidget {
  const Media(this.post, {super.key, this.fit = BoxFit.cover, this.bucket = 'media', this.onRatio, this.onDuration});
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

  bool get isVideo => widget.post['media_type'] == 'video';
  bool get shouldPlay => visible && !paused && foreground && current && tab;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    muted.addListener(applyVolume);
    load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    current = ModalRoute.of(context)?.isCurrent ?? true;
    tab = TabActive.of(context);
    sync();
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
      if (!isVideo && widget.onRatio != null) measure(u);
      sync();
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  void measure(String u) {
    final s = CachedNetworkImageProvider(u, cacheKey: widget.post['media_path'] as String).resolve(ImageConfiguration.empty);
    final l = ImageStreamListener((info, _) {
      if (mounted) widget.onRatio?.call(info.image.width / info.image.height);
    }, onError: (_, __) {});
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
    final next = VideoPlayerController.networkUrl(Uri.parse(url!));
    try {
      await next.initialize();
      if (!mounted) {
        await next.dispose();
        return;
      }
      video = next;
      await next.setLooping(true);
      await next.setVolume(muted.value ? 0 : 1);
      next.addListener(() {
        if (mounted) setState(() {});
      });
      widget.onRatio?.call(next.value.aspectRatio);
      widget.onDuration?.call(next.value.duration);
      if (shouldPlay) await next.play();
    } catch (_) {
      await next.dispose();
      if (mounted) setState(() => failed = true);
    } finally {
      starting = false;
    }
  }

  void applyVolume() => video?.setVolume(muted.value ? 0 : 1);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    muted.removeListener(applyVolume);
    if (listener != null) stream?.removeListener(listener!);
    video?.dispose();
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
      return CachedNetworkImage(
        imageUrl: url!,
        cacheKey: widget.post['media_path'] as String,
        fit: widget.fit,
        width: double.infinity,
        height: double.infinity,
        placeholder: (_, __) => wait,
        errorWidget: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined)),
      );
    }
    final c = video;
    final ready = c != null && c.value.isInitialized;
    return VisibilityDetector(
      key: detector,
      onVisibilityChanged: (v) {
        if (!mounted) return;
        visible = v.visibleFraction > .6;
        sync();
      },
      child: GestureDetector(
        onTap: () {
          setState(() => paused = !paused);
          sync();
        },
        child: ColoredBox(
          color: Colors.black,
          child: Stack(alignment: Alignment.center, fit: StackFit.expand, children: [
            if (ready)
              FittedBox(fit: widget.fit, clipBehavior: Clip.hardEdge, child: SizedBox(width: c.value.size.width, height: c.value.size.height, child: VideoPlayer(c))),
            if (!ready) const Center(child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
            if (paused) const Center(child: Icon(Icons.play_arrow_rounded, color: Colors.white70, size: 72)),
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
  Widget build(BuildContext context) {
    if (post['media_type'] != 'video') return IgnorePointer(child: Media(post));
    return Stack(fit: StackFit.expand, children: [
      FutureBuilder<Uint8List?>(
        future: videoThumb(post['media_path'] as String),
        builder: (_, s) => s.data == null
            ? const ColoredBox(color: Color(0xFF1B2440))
            : Image.memory(s.data!, fit: BoxFit.cover, gaplessPlayback: true),
      ),
      const Positioned(top: 6, left: 6, child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 22, shadows: [Shadow(blurRadius: 6)])),
    ]);
  }
}
