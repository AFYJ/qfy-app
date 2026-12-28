import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';
import 'data.dart';

const _recorder = MethodChannel('qfy/recorder');

/// يبدأ التسجيل، أو يطلب إذن المايك ويعيد false
Future<bool> startVoice() async => await _recorder.invokeMethod<bool>('start') ?? false;

/// يوقف التسجيل ويعيد مسار الملف
Future<String?> stopVoice() => _recorder.invokeMethod<String>('stop');

class VoiceMessage extends StatefulWidget {
  const VoiceMessage(this.path, {super.key, required this.color});
  final String path;
  final Color color;

  @override
  State<VoiceMessage> createState() => _VoiceMessageState();
}

class _VoiceMessageState extends State<VoiceMessage> {
  VideoPlayerController? player;
  bool loading = false;

  Future<void> toggle() async {
    var c = player;
    if (c == null) {
      if (loading) return;
      setState(() => loading = true);
      await attempt(context, () async {
        final next = VideoPlayerController.networkUrl(Uri.parse(await mediaUrl(widget.path, 'chat')));
        await next.initialize();
        if (!mounted) {
          await next.dispose();
          return;
        }
        next.addListener(() {
          if (mounted) setState(() {});
        });
        player = next;
      });
      if (!mounted) return;
      setState(() => loading = false);
      c = player;
      if (c == null) return;
    }
    if (c.value.isPlaying) {
      await c.pause();
    } else {
      if (c.value.position >= c.value.duration) await c.seekTo(Duration.zero);
      await c.play();
    }
  }

  @override
  void dispose() {
    player?.dispose();
    super.dispose();
  }

  String clock(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final v = player?.value;
    final total = v?.duration.inMilliseconds ?? 0;
    final progress = total == 0 ? 0.0 : (v!.position.inMilliseconds / total).clamp(0.0, 1.0);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      InkWell(
        onTap: toggle,
        child: Icon(loading ? Icons.hourglass_top : (v?.isPlaying == true ? Icons.pause_circle_filled : Icons.play_circle_fill), color: widget.color, size: 34),
      ),
      const SizedBox(width: 8),
      SizedBox(width: 110, child: LinearProgressIndicator(value: progress, color: widget.color, backgroundColor: widget.color.withAlpha(60))),
      const SizedBox(width: 8),
      Text(v == null ? '🎤' : clock(v.isPlaying ? v.position : v.duration), style: TextStyle(color: widget.color, fontSize: 12)),
    ]);
  }
}
