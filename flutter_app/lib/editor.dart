import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:video_player/video_player.dart';
import 'data.dart';
import 'media.dart';
import 'publishing.dart';

/// التعديل قبل النشر: الأبعاد، التكبير والتحريك، الكتابة والملصقات
class Editor extends StatefulWidget {
  const Editor(this.file, {super.key, required this.video, required this.kind});
  final File file;
  final bool video;
  final String kind;

  @override
  State<Editor> createState() => _EditorState();
}

class _EditorState extends State<Editor> {
  final caption = TextEditingController();
  final boundary = GlobalKey();
  final overlays = <Json>[];
  VideoPlayerController? player;
  double? original;
  late double? chosen = widget.kind == 'post' ? null : 9 / 16;
  double zoom = 1, x = 0, y = 0, baseZoom = 1;
  bool fill = true, busy = false;
  int hours = 24;
  String audience = '';
  int? selected;
  Json? prefs;
  final location = TextEditingController();
  final alt = TextEditingController();

  double get ratio => chosen ?? (original ?? 4 / 5).clamp(widget.kind == 'post' ? .8 : .5, 1.91);
  Json get frame => {'r': ratio, 'fit': fill ? 'cover' : 'contain', 'x': x, 'y': y, 'z': zoom};

  @override
  void initState() {
    super.initState();
    widget.video ? loadVideo() : loadImage();
    if (widget.kind != 'story') {
      loadPrefs().then((p) {
        if (mounted) setState(() => prefs = p);
      });
    }
  }

  Future<void> loadVideo() async {
    final c = VideoPlayerController.file(widget.file);
    player = c;
    await attempt(context, () async {
      await c.initialize();
      await c.setLooping(true);
      await c.play();
    });
    if (mounted) setState(() => original = c.value.aspectRatio);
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
    player?.dispose();
    caption.dispose();
    location.dispose();
    alt.dispose();
    super.dispose();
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
    setState(() => selected = null);
    await WidgetsBinding.instance.endOfFrame;
    final box = boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await box.toImage(pixelRatio: 1440 / box.size.width);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final out = File('${Directory.systemTemp.path}/${newId()}.png');
    await out.writeAsBytes(data!.buffer.asUint8List());
    return toJpeg(out);
  }

  Future<void> send() async {
    setState(() => busy = true);
    final ok = await attempt(context, () async {
      final file = widget.video ? widget.file : await render();
      await publish(
        file: file,
        video: widget.video,
        kind: widget.kind,
        caption: caption.text.trim(),
        overlays: widget.video ? overlays : const [],
        frame: widget.video ? frame : {'r': ratio},
        hours: hours,
        audience: audience,
        extra: widget.kind == 'story'
            ? const {}
            : {...prefColumns(prefs!), 'location': location.text.trim(), if (!widget.video) 'alt': alt.text.trim()},
      );
    });
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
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
                      ? Framed(frame, fit: BoxFit.cover, size: c.value.size, child: VideoPlayer(c))
                      : const Center(child: CircularProgressIndicator()))
                  : ClipRect(
                      child: Transform.scale(
                        scale: zoom,
                        alignment: align,
                        child: Image.file(widget.file, fit: fill ? BoxFit.cover : BoxFit.contain, alignment: align, width: double.infinity, height: double.infinity),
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

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('تعديل'), actions: [TextButton(onPressed: busy || (widget.kind != 'story' && prefs == null) ? null : send, child: Text(busy ? 'جارٍ النشر…' : 'نشر'))]),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          if (busy) const LinearProgressIndicator(),
          SizedBox(height: MediaQuery.of(context).size.height * .5, child: Center(child: stage())),
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            TextButton.icon(onPressed: addText, icon: const Icon(Icons.text_fields), label: const Text('كتابة')),
            TextButton.icon(onPressed: addSticker, icon: const Icon(Icons.emoji_emotions_outlined), label: const Text('ملصق')),
            TextButton.icon(
                onPressed: () => setState(() => fill = !fill), icon: const Icon(Icons.fit_screen), label: Text(fill ? 'احتواء' : 'ملء')),
          ]),
          if (selected != null) ...[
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
            ]),
            Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
              for (final h in const ['#ffffff', '#000000', '#ff2d55', '#ffcc00', '#34c759', '#0a5bff', '#35c8ff', '#af52de'])
                GestureDetector(
                  onTap: () => setState(() => overlays[selected!]['c'] = h),
                  child: CircleAvatar(radius: 14, backgroundColor: Colors.grey, child: CircleAvatar(radius: 12, backgroundColor: colorOf(h))),
                ),
            ]),
          ] else
            Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
              for (final r in [(null, 'تلقائي'), (1.0, '1:1'), (4 / 5, '4:5'), (9 / 16, '9:16'), (16 / 9, '16:9')])
                ChoiceChip(label: Text(r.$2), selected: chosen == r.$1, onSelected: (_) => setState(() => chosen = r.$1)),
            ]),
          if (widget.kind == 'story' && schema3) ...[
            Wrap(alignment: WrapAlignment.center, spacing: 6, children: [
              const Padding(padding: EdgeInsets.only(top: 10), child: Text('تنتهي بعد')),
              for (final h in [6, 12, 24, 48]) ChoiceChip(label: Text('$h س'), selected: hours == h, onSelected: (_) => setState(() => hours = h)),
            ]),
            Wrap(alignment: WrapAlignment.center, spacing: 6, children: [
              for (final a in const [('', 'حسب إعداداتي'), ('everyone', 'الجميع'), ('followers', 'المتابعون'), ('close', 'المقرّبون')])
                ChoiceChip(label: Text(a.$2), selected: audience == a.$1, onSelected: (_) => setState(() => audience = a.$1)),
            ]),
          ],
          TextField(controller: caption, maxLength: 2200, minLines: 1, maxLines: 3, decoration: const InputDecoration(labelText: 'الوصف والهاشتاكات')),
          if (widget.kind != 'story') ...[
            TextField(controller: location, maxLength: 80, decoration: const InputDecoration(labelText: 'الموقع (اختياري)')),
            if (!widget.video) TextField(controller: alt, maxLength: 500, decoration: const InputDecoration(labelText: 'وصف الصورة لقارئ الشاشة (اختياري)')),
            if (prefs != null)
              ExpansionTile(
                leading: const Icon(Icons.tune),
                title: const Text('إعدادات النشر'),
                subtitle: Text(audiences.firstWhere((a) => a.$1 == prefs!['audience'], orElse: () => audiences.first).$2),
                children: [PrefControls(prefs!, onChanged: (k, v) => setState(() => prefs = {...prefs!, k: v}))],
              ),
          ],
        ]),
      );
}
