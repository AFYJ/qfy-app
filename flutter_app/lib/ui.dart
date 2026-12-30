import 'package:flutter/material.dart';

/// رسالة موحدة عند عدم وجود محتوى، مع ما يمكن فعله
class Empty extends StatelessWidget {
  const Empty(this.icon, this.title, {super.key, this.hint, this.action, this.onAction, this.color});
  final IconData icon;
  final String title;
  final String? hint, action;
  final VoidCallback? onAction;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final main = color ?? scheme.onSurface;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 36),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 52, color: main.withAlpha(150)),
          const SizedBox(height: 14),
          Text(title, textAlign: TextAlign.center, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: main)),
          if (hint != null) ...[
            const SizedBox(height: 6),
            Text(hint!, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: color?.withAlpha(180) ?? scheme.onSurfaceVariant)),
          ],
          if (action != null) ...[
            const SizedBox(height: 16),
            FilledButton(onPressed: onAction, child: Text(action!)),
          ],
        ]),
      ),
    );
  }
}

/// هيكل رمادي ينبض مكان المحتوى أثناء التحميل
class Skeleton extends StatefulWidget {
  const Skeleton.list({super.key}) : kind = 0;
  const Skeleton.feed({super.key}) : kind = 1;
  const Skeleton.profile({super.key}) : kind = 2;
  final int kind;

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton> with SingleTickerProviderStateMixin {
  late final pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 900), lowerBound: .45)..repeat(reverse: true);

  @override
  void dispose() {
    pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fill = Theme.of(context).colorScheme.surfaceContainerHighest;
    Widget box(double w, double h, [double r = 6]) => Container(width: w, height: h, decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(r)));
    Widget row(double avatar) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(children: [
            box(avatar, avatar, avatar * .36),
            const SizedBox(width: 12),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [box(120, 11), const SizedBox(height: 8), box(180, 9)]),
          ]),
        );
    final width = MediaQuery.of(context).size.width;
    final children = switch (widget.kind) {
      1 => [
          SizedBox(
            height: 100,
            child: ListView(scrollDirection: Axis.horizontal, physics: const NeverScrollableScrollPhysics(), children: [
              for (var i = 0; i < 6; i++) Padding(padding: const EdgeInsets.all(10), child: box(60, 60, 22)),
            ]),
          ),
          for (var i = 0; i < 2; i++) ...[row(36), box(width, width, 0), const SizedBox(height: 40)],
        ],
      2 => [
          row(84),
          const SizedBox(height: 16),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: box(width - 32, 40, 10)),
          const SizedBox(height: 20),
          Wrap(spacing: 2, runSpacing: 2, children: [for (var i = 0; i < 9; i++) box((width - 4) / 3, (width - 4) / 3, 0)]),
        ],
      _ => [for (var i = 0; i < 9; i++) row(48)],
    };
    return Semantics(
      label: 'جارٍ التحميل',
      child: FadeTransition(opacity: pulse, child: ListView(physics: const NeverScrollableScrollPhysics(), padding: EdgeInsets.zero, children: children)),
    );
  }
}
