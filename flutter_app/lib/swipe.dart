import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// سحب الرسالة: إلى اليمين يُظهر وقت الإرسال، وإلى اليسار للرد
class SwipeRow extends StatefulWidget {
  const SwipeRow({super.key, required this.time, required this.onReply, required this.child});
  final String time;
  final VoidCallback? onReply;
  final Widget child;

  @override
  State<SwipeRow> createState() => _SwipeRowState();
}

class _SwipeRowState extends State<SwipeRow> {
  double dx = 0;
  bool dragging = false;
  Timer? back;

  void release() {
    final reply = dx < -48;
    final showTime = dx > 30;
    setState(() {
      dragging = false;
      dx = showTime ? 72 : 0;
    });
    if (reply) {
      HapticFeedback.selectionClick();
      widget.onReply?.call();
    }
    if (showTime) {
      back = Timer(const Duration(milliseconds: 1400), () {
        if (mounted) setState(() => dx = 0);
      });
    }
  }

  @override
  void dispose() {
    back?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) {
          back?.cancel();
          setState(() => dragging = true);
        },
        onHorizontalDragUpdate: (d) => setState(() => dx = (dx + d.delta.dx).clamp(widget.onReply == null ? 0.0 : -72.0, 72.0)),
        onHorizontalDragEnd: (_) => release(),
        onHorizontalDragCancel: release,
        child: Stack(children: [
          if (dx > 0)
            Positioned(
              left: 10,
              top: 0,
              bottom: 0,
              child: Center(child: Text(widget.time, textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 11, color: Colors.grey))),
            ),
          if (dx < 0) const Positioned(right: 14, top: 0, bottom: 0, child: Center(child: Icon(Icons.reply, size: 22, color: Colors.grey))),
          AnimatedContainer(
            duration: Duration(milliseconds: dragging ? 0 : 160),
            transform: Matrix4.translationValues(dx, 0, 0),
            child: widget.child,
          ),
        ]),
      );
}
