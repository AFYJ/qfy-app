import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';
import 'data.dart';
import 'drafts.dart';
import 'studio.dart';
import 'looks.dart';
import 'media.dart';
import 'publishing.dart';

/// التعديل قبل النشر: الأبعاد، التكبير والتحريك، الكتابة والملصقات
class Editor extends StatefulWidget {
  const Editor(this.file, {super.key, required this.video, required this.kind, this.draft});
  final Json? draft;
  final File file;
  final bool video;
  final String kind;

  @override
  State<Editor> createState() => _EditorState();
}

class _EditorState extends State<Editor> with WidgetsBindingObserver {
  final caption = TextEditingController();
  final boundary = GlobalKey();
  final overlays = <Json>[];
  VideoPlayerController? player;
  double? original;
  late double? chosen = widget.kind == 'post' ? null : 9 / 16;
  double zoom = 1, x = 0, y = 0, baseZoom = 1;
  bool fill = true, busy = false;
  int hours = 24;
  String filter = '';
  double strength = 100;
  final adjust = <String, double>{};
  int tool = 0;
  String adjusting = 'b';
  bool comparing = false;
  Uint8List? poster;
  bool sound = true;
  RangeValues? cut;
  String audience = '';
  int? selected;
  Json? prefs;
  final location = TextEditingController();
  final alt = TextEditingController();
  final extras = <File>[];
  File? cover;
  DateTime? publishAt;
  bool ai = false, sent = false;
  late final draftId = (widget.draft?['id'] as String?) ?? newId();
  List<Json> lists = [];

  String get quality => (prefs?['quality'] as String?) ?? 'standard';
  double get renderWidth => quality == 'saver' ? 1080 : (quality == 'high' ? 2048 : 1440);
  int get jpeg => quality == 'saver' ? 80 : (quality == 'high' ? 95 : 90);

  double get ratio => chosen ?? (original ?? 4 / 5).clamp(widget.kind == 'post' ? .8 : .5, 1.91);
  Json get frame => {'r': ratio, 'fit': fill ? 'cover' : 'contain', 'x': x, 'y': y, 'z': zoom, ...look, if (!sound) 'v': 0};

  /// الفلتر والتعديلات فقط
  Json get look => {
        if (filter.isNotEmpty) 'f': filter,
        if (filter.isNotEmpty && strength < 100) 'k': strength.round(),
        for (final a in adjustments)
          if ((adjust[a.$1] ?? 0).round() != 0) a.$1: adjust[a.$1]!.round(),
      };

  int get length => player?.value.duration.inMilliseconds ?? 0;
  bool get trimmed => cut != null && (cut!.start > 100 || cut!.end < length - 100);

  /// المعاينة تدور داخل الجزء المختار
  void keepInside() {
    final c = player, r = cut;
    if (c == null || r == null || !c.value.isPlaying) return;
    final at = c.value.position.inMilliseconds;
    if (at > r.end || at < r.start - 400) c.seekTo(Duration(milliseconds: r.start.round()));
  }

  Future<File> cutFile() async {
    if (!trimmed) return widget.file;
    final out = await const MethodChannel('qfy/video').invokeMethod<String>('trim', {'path': widget.file.path, 'start': cut!.start.round(), 'end': cut!.end.round()});
    if (out == null) throw 'تعذر قص هذا الفيديو';
    return File(out);
  }

  static String clock(double ms) => '${ms ~/ 60000}:${'${(ms ~/ 1000) % 60}'.padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    widget.video ? loadVideo() : loadImage();
    WidgetsBinding.instance.addObserver(this);
    restore();
    loadPrefs().then((p) {
      if (mounted) setState(() => prefs = {...p, ...?(widget.draft?['prefs'] as Map?)?.cast<String, dynamic>()});
    });
    if (widget.kind == 'story') {
      sb.from('audience_lists').select().then((r) {
        if (mounted) setState(() => lists = r);
      }).catchError((Object _) {});
    }
  }

  Future<void> loadVideo() async {
    const MethodChannel('qfy/thumb').invokeMethod<Uint8List>('get', widget.file.path).then((b) {
      if (mounted && b != null) setState(() => poster = b);
    }).catchError((Object _) {});
    final c = VideoPlayerController.file(widget.file);
    player = c;
    await attempt(context, () async {
      await c.initialize();
      await c.setLooping(true);
      await c.setVolume(sound ? 1 : 0);
      await c.play();
    });
    c.addListener(keepInside);
    if (mounted) {
      setState(() {
        original = c.value.aspectRatio;
        final end = length.toDouble();
        final old = cut;
        cut = old != null && old.end <= end ? old : RangeValues(0, end);
      });
    }
  }

  Future<void> loadImage() async {
    await attempt(context, () async {
      final image = await decodeImageFromList(await widget.file.readAsBytes());
      if (mounted) setState(() => original = image.width / image.height);
      image.dispose();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    player?.dispose();
    caption.dispose();
    location.dispose();
    alt.dispose();
    super.dispose();
  }

  void restore() {
    final d = widget.draft;
    if (d == null) return;
    caption.text = d['caption'] as String;
    location.text = d['location'] as String;
    alt.text = d['alt'] as String;
    overlays.addAll([for (final o in d['overlays'] as List) (o as Map).cast<String, dynamic>()]);
    chosen = (d['chosen'] as num?)?.toDouble();
    zoom = (d['zoom'] as num).toDouble();
    x = (d['x'] as num).toDouble();
    y = (d['y'] as num).toDouble();
    fill = d['fill'] == true;
    hours = d['hours'] as int;
    audience = d['audience'] as String;
    ai = d['ai'] == true;
    filter = (d['filter'] as String?) ?? '';
    strength = ((d['strength'] as num?) ?? 100).toDouble();
    final saved = d['adjust'] as Map?;
    if (saved != null) adjust.addAll({for (final k in saved.keys) '$k': (saved[k] as num).toDouble()});
    final old = ((d['bright'] as num?) ?? 0).toDouble();
    if (saved == null && old != 0) adjust['b'] = old;
    sound = d['sound'] != false;
    final t = d['trim'] as List?;
    if (t != null) cut = RangeValues((t[0] as num).toDouble(), (t[1] as num).toDouble());
    extras.addAll([for (final p in d['extras'] as List) File(p as String)]);
    if (d['cover'] != null) cover = File(d['cover'] as String);
    final at = d['publishAt'] == null ? null : DateTime.parse(d['publishAt'] as String);
    if (at != null && at.isAfter(DateTime.now())) publishAt = at;
  }

  Json snapshot() => {
        'id': draftId,
        'kind': widget.kind,
        'video': widget.video,
        'file': widget.file.path,
        'extras': [for (final f in extras) f.path],
        'cover': cover?.path,
        'caption': caption.text,
        'location': location.text,
        'alt': alt.text,
        'overlays': overlays,
        'chosen': chosen,
        'zoom': zoom,
        'x': x,
        'y': y,
        'fill': fill,
        'hours': hours,
        'audience': audience,
        'ai': ai,
        'filter': filter,
        'strength': strength,
        'adjust': adjust,
        'sound': sound,
        'trim': cut == null ? null : [cut!.start, cut!.end],
        'prefs': prefs,
        'publishAt': publishAt?.toIso8601String(),
      };

  Future<bool> keepDraft() => attempt(context, () => saveDraft(snapshot()));

  /// حفظ تلقائي عند مغادرة التطبيق
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && !sent && !busy) saveDraft(snapshot()).catchError((Object _) {});
  }

  Future<void> leave() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        content: const Text('حفظ هذا العمل كمسودة؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, 'drop'), child: const Text('تجاهل')),
          TextButton(onPressed: () => Navigator.pop(context, 'save'), child: const Text('حفظ مسودة')),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'save') {
      if (!await keepDraft()) return;
    } else {
      await deleteDraft(draftId);
    }
    sent = true;
    if (mounted) Navigator.pop(context, false);
  }

  Future<void> addPhotos() async {
    final files = await ImagePicker().pickMultiImage(maxWidth: renderWidth, imageQuality: jpeg);
    if (!mounted || files.isEmpty) return;
    if (extras.length + files.length > 9) toast(context, 'حتى 10 صور في المنشور');
    setState(() => extras.addAll([for (final f in files.take(9 - extras.length)) File(f.path)]));
  }

  Future<void> pickCover() async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: renderWidth, imageQuality: jpeg);
    if (f != null && mounted) setState(() => cover = File(f.path));
  }

  void add(String value, double size) {
    if (overlays.length >= 15) return toast(context, 'وصلت للحد الأقصى من العناصر');
    setState(() {
      overlays.add({'v': value, 'x': .5, 'y': .5, 's': size, 'c': '#ffffff'});
      selected = overlays.length - 1;
    });
  }

  Future<void> addText() async {
    final input = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        content: TextField(controller: input, autofocus: true, maxLength: 80, decoration: const InputDecoration(hintText: 'اكتب هنا')),
        actions: [TextButton(onPressed: () => Navigator.pop(context, input.text.trim()), child: const Text('إضافة'))],
      ),
    );
    if (value != null && value.isNotEmpty && mounted) add(value, .08);
  }

  Future<void> addSticker() async {
    final s = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Wrap(alignment: WrapAlignment.center, children: [
          for (final e in const ['😂', '❤️', '🔥', '👍', '😍', '😢', '😮', '🎉', '🙏', '👏', '😎', '🤔', '🥳', '💔', '✨', '🌹', '📍', '⭐'])
            TextButton(onPressed: () => Navigator.pop(context, e), child: Text(e, style: const TextStyle(fontSize: 36))),
        ]),
      ),
    );
    if (s != null) add(s, .18);
  }

  /// الصورة تُحفظ بشكلها المعدّل
  Future<File> render() async {
    setState(() {
      selected = null;
      comparing = false;
    });
    await WidgetsBinding.instance.endOfFrame;
    final box = boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await box.toImage(pixelRatio: renderWidth / box.size.width);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final out = File('${Directory.systemTemp.path}/${newId()}.png');
    await out.writeAsBytes(data!.buffer.asUint8List());
    return toJpeg(out, jpeg);
  }

  /// الصور الإضافية تأخذ نفس المظهر
  Future<List<File>> styledExtras() async {
    if (widget.video || look.isEmpty) return extras;
    final out = <File>[];
    for (final f in extras) {
      final png = File('${Directory.systemTemp.path}/${newId()}.png');
      await png.writeAsBytes(await bakeLook(await f.readAsBytes(), look, renderWidth));
      out.add(await toJpeg(png, jpeg));
    }
    return out;
  }

  Future<void> send() async {
    setState(() => busy = true);
    File? source;
    if (!await attempt(context, () async => source = widget.video ? await cutFile() : await render())) {
      if (mounted) setState(() => busy = false);
      return;
    }
    final file = source!;
    if (await file.length() > 50 * 1024 * 1024) {
      if (mounted) {
        toast(context, 'الفيديو أكبر من 50 ميغابايت، قص جزءاً أقصر');
        setState(() => busy = false);
      }
      return;
    }
    if (!mounted) return;
    final ok = await attempt(context, () async {
      await publish(
        file: file,
        video: widget.video,
        kind: widget.kind,
        caption: caption.text.trim(),
        overlays: widget.video ? overlays : const [],
        frame: widget.video ? frame : {'r': ratio},
        hours: hours,
        audience: audience.startsWith('list:') ? 'list' : audience,
        extras: await styledExtras(),
        cover: widget.video ? cover : null,
        extra: widget.kind == 'story'
            ? {if (audience.startsWith('list:')) 'list_id': audience.substring(5), if (ai) 'ai_label': true}
            : {
                ...prefColumns(prefs!),
                'location': location.text.trim(),
                if (!widget.video) 'alt': alt.text.trim(),
                if (ai) 'ai_label': true,
                if (publishAt != null) 'publish_at': publishAt!.toUtc().toIso8601String(),
              },
      );
      sent = true;
      await deleteDraft(draftId).catchError((Object _) {});
    });
    if (!mounted) return;
    if (ok) {
      setState(() => sent = true);
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) {
        toast(context, publishAt == null ? 'تم النشر' : 'تمت الجدولة');
        Navigator.pop(context, true);
      }
    } else {
      setState(() => busy = false);
    }
  }

  Widget stage() {
    final c = player;
    final align = Alignment(-x / 100, -y / 100);
    return AspectRatio(
      aspectRatio: ratio,
      child: RepaintBoundary(
        key: boundary,
        child: ColoredBox(
          color: Colors.black,
          child: Stack(fit: StackFit.expand, children: [
            GestureDetector(
              onTap: () => setState(() => selected = null),
              onScaleStart: (_) => baseZoom = zoom,
              onScaleUpdate: (d) => setState(() {
                zoom = (baseZoom * d.scale).clamp(1.0, 3.0);
                x = (x + d.focalPointDelta.dx * .6).clamp(-100.0, 100.0);
                y = (y + d.focalPointDelta.dy * .6).clamp(-100.0, 100.0);
              }),
              child: widget.video
                  ? (c != null && c.value.isInitialized
                      ? Framed(comparing ? ({...frame}..removeWhere((k, _) => const ['f', 'k', 'b', 'c', 's', 'w', 'g'].contains(k))) : frame, fit: BoxFit.cover, size: c.value.size, child: VideoPlayer(c))
                      : const Center(child: CircularProgressIndicator()))
                  : toned(
                      comparing ? const {} : look,
                      ClipRect(
                        child: Transform.scale(
                          scale: zoom,
                          alignment: align,
                          child: Image.file(widget.file, fit: fill ? BoxFit.cover : BoxFit.contain, alignment: align, width: double.infinity, height: double.infinity),
                        ),
                      ),
                    ),
            ),
            // الطبقة تلتقط اللمس فوق العناصر فقط
            Overlays(overlays, selected: selected, onSelect: (i) => setState(() => selected = i), onMove: (i, dx, dy) {
              setState(() {
                selected = i;
                overlays[i]['x'] = ((overlays[i]['x'] as double) + dx).clamp(0.0, 1.0);
                overlays[i]['y'] = ((overlays[i]['y'] as double) + dy).clamp(0.0, 1.0);
              });
            }),
          ]),
        ),
      ),
    );
  }

  /// شريط الأدوات
  Widget toolDock() {
    final scheme = Theme.of(context).colorScheme;
    const tools = [(Icons.wb_incandescent_outlined, 'إضاءة'), (Icons.palette_outlined, 'ألوان'), (Icons.tune, 'ضبط'), (Icons.crop, 'قياس'), (Icons.layers_outlined, 'إضافة')];
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(16)),
      child: Row(children: [
        for (var i = 0; i < tools.length; i++)
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => setState(() {
                tool = i;
                selected = null;
              }),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(vertical: 7),
                decoration: BoxDecoration(color: tool == i && selected == null ? scheme.primary : Colors.transparent, borderRadius: BorderRadius.circular(12)),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(tools[i].$1, size: 20, color: tool == i && selected == null ? scheme.onPrimary : scheme.onSurface),
                  Text(tools[i].$2, style: TextStyle(fontSize: 11, color: tool == i && selected == null ? scheme.onPrimary : scheme.onSurface)),
                ]),
              ),
            ),
          ),
      ]),
    );
  }

  Widget toolPanel() => AnimatedSize(
        duration: const Duration(milliseconds: 200),
        alignment: Alignment.topCenter,
        child: selected != null
            ? itemTools()
            : switch (tool) {
                0 => lookStrip(lightLooks),
                1 => lookStrip(colorLooks),
                2 => adjustTools(),
                3 => Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
                    for (final r in [(null, 'تلقائي'), (1.0, '1:1'), (4 / 5, '4:5'), (9 / 16, '9:16'), (16 / 9, '16:9')])
                      ChoiceChip(label: Text(r.$2), selected: chosen == r.$1, onSelected: (_) => setState(() => chosen = r.$1)),
                    ActionChip(avatar: const Icon(Icons.fit_screen, size: 18), label: Text(fill ? 'احتواء' : 'ملء'), onPressed: () => setState(() => fill = !fill)),
                  ]),
                _ => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    FilledButton.tonalIcon(onPressed: addText, icon: const Icon(Icons.text_fields), label: const Text('كتابة')),
                    const SizedBox(width: 12),
                    FilledButton.tonalIcon(onPressed: addSticker, icon: const Icon(Icons.emoji_emotions_outlined), label: const Text('ملصق')),
                  ]),
              },
      );

  Widget thumb(Map<String, dynamic> frame) {
    final image = widget.video
        ? (poster == null
            ? const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFE8C7A8), Color(0xFF5B6F8F)])))
            : Image.memory(poster!, fit: BoxFit.cover, gaplessPlayback: true, cacheWidth: 180))
        : Image.file(widget.file, fit: BoxFit.cover, cacheWidth: 180);
    return ClipRRect(borderRadius: BorderRadius.circular(10), child: SizedBox(width: 62, height: 78, child: toned(frame, SizedBox.expand(child: image))));
  }

  /// معاينة حية لكل مظهر، مع قوة المظهر المختار
  Widget lookStrip(List<(String, String)> looks) {
    final scheme = Theme.of(context).colorScheme;
    final items = [if (looks.first.$1.isNotEmpty) ('', 'أصلي'), ...looks];
    return Column(children: [
      SizedBox(
        height: 104,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: items.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (_, i) {
            final on = filter == items[i].$1;
            return GestureDetector(
              onTap: () => setState(() {
                if (filter != items[i].$1) strength = 100;
                filter = items[i].$1;
              }),
              child: Column(children: [
                Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(13), border: Border.all(width: 2, color: on ? scheme.primary : Colors.transparent)),
                  child: thumb(items[i].$1.isEmpty ? const {} : {'f': items[i].$1}),
                ),
                const SizedBox(height: 2),
                Text(items[i].$2, style: TextStyle(fontSize: 11, fontWeight: on ? FontWeight.w700 : FontWeight.w400, color: on ? scheme.primary : scheme.onSurface)),
              ]),
            );
          },
        ),
      ),
      if (filter.isNotEmpty && looks.any((l) => l.$1 == filter))
        Row(children: [
          const Text('القوة', style: TextStyle(fontSize: 12)),
          Expanded(child: Slider(max: 100, value: strength, onChanged: (v) => setState(() => strength = v))),
          SizedBox(width: 34, child: Text('${strength.round()}', textAlign: TextAlign.end)),
        ]),
    ]);
  }

  Widget adjustTools() {
    final now = adjustments.firstWhere((a) => a.$1 == adjusting);
    final value = adjust[adjusting] ?? 0;
    return Column(children: [
      Wrap(alignment: WrapAlignment.center, spacing: 6, children: [
        for (final a in adjustments)
          ChoiceChip(
              avatar: Icon(a.$3, size: 16),
              label: Text((adjust[a.$1] ?? 0).round() == 0 ? a.$2 : '${a.$2} ${adjust[a.$1]!.round()}'),
              selected: adjusting == a.$1,
              onSelected: (_) => setState(() => adjusting = a.$1)),
      ]),
      Row(children: [
        Expanded(child: Slider(min: now.$4.toDouble(), max: now.$5.toDouble(), value: value, onChanged: (v) => setState(() => adjust[adjusting] = v))),
        IconButton(tooltip: 'تصفير', icon: const Icon(Icons.restart_alt), onPressed: () => setState(() => adjust.remove(adjusting))),
      ]),
    ]);
  }

  /// حجم ولون العنصر المحدد
  Widget itemTools() => Column(children: [
        Row(children: [
          Expanded(
            child: Slider(
                min: .04,
                max: .4,
                value: (overlays[selected!]['s'] as double).clamp(.04, .4),
                onChanged: (v) => setState(() => overlays[selected!]['s'] = v)),
          ),
          IconButton(
              onPressed: () => setState(() {
                    overlays.removeAt(selected!);
                    selected = null;
                  }),
              icon: const Icon(Icons.delete_outline)),
          IconButton(tooltip: 'تم', onPressed: () => setState(() => selected = null), icon: const Icon(Icons.check)),
        ]),
        Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
          for (final h in const ['#ffffff', '#000000', '#ff2d55', '#ffcc00', '#34c759', '#0a5bff', '#35c8ff', '#af52de'])
            GestureDetector(
              onTap: () => setState(() => overlays[selected!]['c'] = h),
              child: CircleAvatar(radius: 14, backgroundColor: Colors.grey, child: CircleAvatar(radius: 12, backgroundColor: colorOf(h))),
            ),
        ]),
      ]);

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: sent,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !busy) leave();
        },
        child: page(context),
      );

  Widget page(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('تعديل'), actions: [
          IconButton(
              tooltip: 'حفظ مسودة',
              icon: const Icon(Icons.drafts_outlined),
              onPressed: busy
                  ? null
                  : () async {
                      if (await keepDraft() && context.mounted) toast(context, 'حُفظت المسودة');
                    }),TextButton(onPressed: busy || prefs == null ? null : send, child: Text(busy ? 'جارٍ النشر…' : (publishAt == null ? 'نشر' : 'جدولة')))]),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          if (busy) const LinearProgressIndicator(),
          SizedBox(
            height: MediaQuery.of(context).size.height * .46,
            child: Stack(children: [
              Center(child: stage()),
              if (look.isNotEmpty)
                Positioned(
                  bottom: 8,
                  left: 8,
                  child: Listener(
                    onPointerDown: (_) => setState(() => comparing = true),
                    onPointerUp: (_) => setState(() => comparing = false),
                    onPointerCancel: (_) => setState(() => comparing = false),
                    child: const CircleAvatar(backgroundColor: Colors.black54, child: Icon(Icons.compare, color: Colors.white)),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 8),
          toolDock(),
          const SizedBox(height: 6),
          toolPanel(),
          const SizedBox(height: 10),
          if (widget.video) ...[
            if (cut != null && length > 1000) ...[
              Text('قص الفيديو: من ${clock(cut!.start)} إلى ${clock(cut!.end)}', textAlign: TextAlign.center),
              RangeSlider(
                max: length.toDouble(),
                values: cut!,
                onChanged: (v) {
                  if (v.end - v.start < 1000) return;
                  final moved = v.start != cut!.start ? v.start : v.end - 1500;
                  setState(() => cut = v);
                  player?.seekTo(Duration(milliseconds: moved.clamp(v.start, v.end).round()));
                },
              ),
            ],
            SwitchListTile(
              secondary: const Icon(Icons.volume_up_outlined),
              title: const Text('صوت الفيديو الأصلي'),
              value: sound,
              onChanged: (v) {
                setState(() => sound = v);
                player?.setVolume(v ? 1 : 0);
              },
            ),
          ],
          if (widget.kind == 'story' && schema3) ...[
            Wrap(alignment: WrapAlignment.center, spacing: 6, children: [
              const Padding(padding: EdgeInsets.only(top: 10), child: Text('تنتهي بعد')),
              for (final h in [6, 12, 24, 48]) ChoiceChip(label: Text('$h س'), selected: hours == h, onSelected: (_) => setState(() => hours = h)),
            ]),
            Wrap(alignment: WrapAlignment.center, spacing: 6, children: [
              for (final a in [('', 'حسب إعداداتي'), ('everyone', 'الجميع'), ('followers', 'المتابعون'), ('close', 'المقرّبون'), for (final l in lists) ('list:${l['id']}', l['name'] as String)])
                ChoiceChip(label: Text(a.$2), selected: audience == a.$1, onSelected: (_) => setState(() => audience = a.$1)),
            ]),
          ],
          TextField(controller: caption, maxLength: 2200, minLines: 1, maxLines: 3, decoration: const InputDecoration(labelText: 'الوصف والهاشتاكات و @الإشارات')),
          if (!widget.video && widget.kind == 'post') ...[
            ListTile(leading: const Icon(Icons.add_photo_alternate_outlined), title: const Text('إضافة صور أخرى'), subtitle: Text('${extras.length + 1} من 10. اضغط مطولاً على صورة لتقديمها'), onTap: addPhotos),
            if (extras.isNotEmpty)
              SizedBox(
                height: 80,
                child: ListView(scrollDirection: Axis.horizontal, children: [
                  for (var i = 0; i < extras.length; i++)
                    GestureDetector(
                      onLongPress: () => setState(() => extras.insert(0, extras.removeAt(i))),
                      child: Stack(children: [
                        Padding(padding: const EdgeInsets.all(4), child: Image.file(extras[i], width: 72, height: 72, fit: BoxFit.cover, cacheWidth: 200)),
                        Positioned(top: 0, left: 0, child: GestureDetector(onTap: () => setState(() => extras.removeAt(i)), child: const CircleAvatar(radius: 11, child: Icon(Icons.close, size: 14)))),
                      ]),
                    ),
                ]),
              ),
          ],
          if (widget.video && widget.kind != 'story')
            ListTile(
              leading: cover == null ? const Icon(Icons.image_outlined) : Image.file(cover!, width: 40, height: 40, fit: BoxFit.cover),
              title: const Text('صورة الغلاف'),
              subtitle: const Text('اختيارية، من المعرض'),
              onTap: pickCover,
            ),
          SwitchListTile(secondary: const Icon(Icons.auto_awesome), title: const Text('أُنشئ أو عُدّل بالذكاء الاصطناعي'), value: ai, onChanged: (v) => setState(() => ai = v)),
          if (widget.kind != 'story')
            ListTile(
              leading: const Icon(Icons.schedule),
              title: Text(publishAt == null ? 'جدولة النشر' : timeLabel(publishAt!)),
              subtitle: const Text('بتوقيت هاتفك'),
              trailing: publishAt == null ? null : IconButton(onPressed: () => setState(() => publishAt = null), icon: const Icon(Icons.close)),
              onTap: () async {
                final at = await pickTime(context, publishAt);
                if (at != null && mounted) setState(() => publishAt = at);
              },
            ),
          if (widget.kind != 'story') ...[
            TextField(controller: location, maxLength: 80, decoration: const InputDecoration(labelText: 'الموقع (اختياري)')),
            if (!widget.video) TextField(controller: alt, maxLength: 500, decoration: const InputDecoration(labelText: 'وصف الصورة لقارئ الشاشة (اختياري)')),
            if (prefs != null)
              ExpansionTile(
                leading: const Icon(Icons.tune),
                title: const Text('إعدادات النشر'),
                subtitle: Text(audiences.firstWhere((a) => a.$1 == prefs!['audience'], orElse: () => audiences.first).$2),
                children: [PrefControls(prefs!, quality: !widget.video, onChanged: (patch) => setState(() => prefs = {...prefs!, ...patch}))],
              ),
          ],
        ]),
      );
}
