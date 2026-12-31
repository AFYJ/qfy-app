import 'dart:async';
import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'data.dart';
import 'drafts.dart';

typedef Shot = ({File file, bool video, String kind});

/// كل نشر يبدأ من الكاميرا، والمعرض داخلها.
/// بدون kind لا تظهر أوضاع النشر (للمحادثات)
Future<Shot?> openCamera(BuildContext context, {String? kind}) =>
    Navigator.of(context).push<Shot>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => CameraScreen(kind)));

class CameraScreen extends StatefulWidget {
  const CameraScreen(this.kind, {super.key});
  final String? kind;

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> with WidgetsBindingObserver {
  late String kind = widget.kind ?? 'chat';
  CameraController? camera;
  List<CameraDescription> cameras = [];
  int index = 0, seconds = 0;
  Timer? clock;
  bool failed = false, busy = false, torch = false, recording = false, picking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    start();
  }

  Future<void> start() async {
    try {
      if (cameras.isEmpty) cameras = await availableCameras();
      final next = CameraController(cameras[index], ResolutionPreset.veryHigh, enableAudio: true);
      camera = next;
      await next.initialize();
      if (!mounted || camera != next) return next.dispose();
      setState(() => failed = false);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> stopCamera() async {
    final old = camera;
    camera = null;
    clock?.cancel();
    recording = false;
    if (mounted) setState(() {});
    await old?.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      stopCamera();
    } else if (state == AppLifecycleState.resumed && camera == null && !picking) {
      start();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    clock?.cancel();
    camera?.dispose();
    super.dispose();
  }

  Future<void> finish(String path, bool video) async {
    // فيديو النشر قد يكبر هنا لأنه يُقص في التعديل
    final limit = video && widget.kind != null ? 300 : 50;
    if (await File(path).length() > limit * 1024 * 1024) {
      if (mounted) toast(context, 'الملف أكبر من $limit ميغابايت');
      return;
    }
    if (mounted) Navigator.pop(context, (file: File(path), video: video, kind: video && kind == 'post' ? 'reel' : kind));
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    await attempt(context, action);
    if (mounted) setState(() => busy = false);
  }

  Future<void> photo() => run(() async {
        final c = camera;
        if (c == null || !c.value.isInitialized) return;
        final file = await c.takePicture();
        await finish(file.path, false);
      });

  Future<void> record() => run(() async {
        final c = camera;
        if (c == null || !c.value.isInitialized) return;
        if (!recording) {
          await c.startVideoRecording();
          seconds = 0;
          clock = Timer.periodic(const Duration(seconds: 1), (_) {
            setState(() => seconds++);
            if (seconds >= 60) record();
          });
          setState(() => recording = true);
        } else {
          clock?.cancel();
          final file = await c.stopVideoRecording();
          if (mounted) setState(() => recording = false);
          // المسجل يحفظ بامتداد مؤقت أحياناً
          final path = file.path.endsWith('.mp4') ? file.path : (await File(file.path).rename('${file.path}.mp4')).path;
          await finish(path, true);
        }
      });

  Future<void> gallery() => run(() async {
        picking = true;
        try {
          final picker = ImagePicker();
          final file = kind == 'reel'
              ? await picker.pickVideo(source: ImageSource.gallery)
              : await picker.pickMedia(maxWidth: 2048, maxHeight: 2730, imageQuality: 95);
          if (file == null) return;
          final video = kind == 'reel' || (file.mimeType?.startsWith('video') ?? RegExp(r'\.(mp4|mov|3gp|mkv|webm)$', caseSensitive: false).hasMatch(file.path));
          await finish(file.path, video);
        } finally {
          picking = false;
          if (mounted && camera == null) await start();
        }
      });

  Future<void> flip() async {
    if (cameras.length < 2 || recording) return;
    index = (index + 1) % cameras.length;
    torch = false;
    await stopCamera();
    await start();
  }

  Future<void> light() => run(() async {
        await camera?.setFlashMode(torch ? FlashMode.off : FlashMode.torch);
        setState(() => torch = !torch);
      });

  @override
  Widget build(BuildContext context) {
    final c = camera;
    final ready = c != null && c.value.isInitialized;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(children: [
          Row(children: [
            IconButton(onPressed: () => Navigator.pop(context), color: Colors.white, icon: const Icon(Icons.close)),
            const Spacer(),
            if (recording) Text('● 0:${'$seconds'.padLeft(2, '0')}', textDirection: TextDirection.ltr, style: const TextStyle(color: Color(0xFFFF2D55), fontWeight: FontWeight.w800)),
            const Spacer(),
            if (widget.kind != null)
              IconButton(
                  tooltip: 'المسودات',
                  color: Colors.white,
                  icon: const Icon(Icons.drafts_outlined),
                  onPressed: recording
                      ? null
                      : () async {
                          await stopCamera();
                          if (!context.mounted) return;
                          await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const Drafts()));
                          if (mounted && camera == null) await start();
                        }),
            IconButton(onPressed: ready ? light : null, color: Colors.white, icon: Icon(torch ? Icons.flash_on : Icons.flash_off)),
          ]),
          Expanded(
            child: Center(
              child: ready
                  ? CameraPreview(c)
                  : failed
                      ? const Padding(
                          padding: EdgeInsets.all(32),
                          child: Text('تعذر فتح الكاميرا. اسمح للتطبيق بها من إعدادات الهاتف، أو اختر من المعرض.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white)),
                        )
                      : const CircularProgressIndicator(),
            ),
          ),
          const Padding(padding: EdgeInsets.all(6), child: Text('اضغط للتصوير، واضغط مطولاً للفيديو', style: TextStyle(color: Colors.white60, fontSize: 12))),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            IconButton(tooltip: 'المعرض', iconSize: 34, color: Colors.white, onPressed: busy || recording ? null : gallery, icon: const Icon(Icons.photo_library_outlined)),
            GestureDetector(
              onTap: !ready ? null : (recording || kind == 'reel' ? record : photo),
              onLongPress: !ready || recording ? null : record,
              onLongPressUp: () {
                if (recording && kind != 'reel') record();
              },
              child: Container(
                width: 76,
                height: 76,
                padding: EdgeInsets.all(recording ? 20 : 5),
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 4)),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: recording || kind == 'reel' ? const Color(0xFFFF2D55) : Colors.white,
                    borderRadius: BorderRadius.circular(recording ? 6 : 40),
                  ),
                ),
              ),
            ),
            IconButton(tooltip: 'قلب الكاميرا', iconSize: 34, color: Colors.white, onPressed: recording ? null : flip, icon: const Icon(Icons.cameraswitch_outlined)),
          ]),
          if (widget.kind != null)
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (final k in const [('post', 'منشور'), ('story', 'قصة'), ('reel', 'مقطع')])
                TextButton(
                  onPressed: recording ? null : () => setState(() => kind = k.$1),
                  child: Text(k.$2, style: TextStyle(color: kind == k.$1 ? Colors.white : Colors.white54, fontWeight: kind == k.$1 ? FontWeight.w800 : FontWeight.w400)),
                ),
            ])
          else
            const SizedBox(height: 12),
        ]),
      ),
    );
  }
}
