import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

/// فلاتر الألوان وإضاءات الاستوديو
const colorLooks = [('', 'أصلي'), ('vivid', 'زاهي'), ('warm', 'دافئ'), ('cool', 'بارد'), ('mono', 'أبيض وأسود')];

const lightLooks = [
  ('flash', 'ضوء فلاش'),
  ('silhouette', 'ظل خلفي'),
  ('direct', 'فلاش مباشر'),
  ('rim', 'إضاءة حواف'),
  ('emergency', 'طوارئ حمراء'),
  ('dappled', 'ضوء مرقّط'),
  ('candle', 'ضوء الشموع'),
  ('lowkey', 'مفتاح منخفض'),
  ('moon', 'ضوء القمر'),
  ('gels', 'هلام ملوّن'),
  ('under', 'إضاءة سفلية'),
  ('venetian', 'ستائر'),
  ('highkey', 'مفتاح عالٍ'),
];

/// التعديلات اليدوية: المفتاح في الإطار، الاسم، الأيقونة، أقل قيمة، أعلى قيمة
const adjustments = [
  ('b', 'السطوع', Icons.brightness_6_outlined, -60, 60),
  ('c', 'التباين', Icons.contrast, -50, 50),
  ('s', 'التشبّع', Icons.water_drop_outlined, -100, 100),
  ('w', 'الحرارة', Icons.thermostat, -50, 50),
  ('g', 'تعتيم الأطراف', Icons.vignette, 0, 100),
];

double _n(Object? v, double d) => v is num && v.isFinite ? v.toDouble() : d;

/// مصفوفة ألوان: تشبّع ثم تباين ثم سطوع وحرارة وتلوين
List<double> _matrix({double con = 1, double sat = 1, double bright = 0, double warm = 0, List<double> tint = const [1, 1, 1]}) {
  const lum = [.2126, .7152, .0722];
  final shift = 128 * (1 - con) + bright;
  return [
    for (var row = 0; row < 3; row++) ...[
      for (var col = 0; col < 3; col++) (lum[col] * (1 - sat) + (row == col ? sat : 0)) * con * tint[row],
      0.0,
      (shift + (row == 0 ? warm : (row == 2 ? -warm : 0))) * tint[row],
    ],
  ];
}

const _identity = <double>[1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0];

List<double> _base(Object? name) => switch (name) {
      'vivid' => const [1.3, -.22, -.03, 0, 0, -.08, 1.15, -.03, 0, 0, -.08, -.22, 1.34, 0, 0],
      'warm' => const [1.12, 0, 0, 0, 8, 0, 1.02, 0, 0, 2, 0, 0, .86, 0, 0],
      'cool' => const [.9, 0, 0, 0, 0, 0, 1, 0, 0, 2, 0, 0, 1.14, 0, 8],
      'mono' => const [.2126, .7152, .0722, 0, 0, .2126, .7152, .0722, 0, 0, .2126, .7152, .0722, 0, 0],
      'flash' => _matrix(con: 1.08, bright: 16),
      'silhouette' => _matrix(con: 1.75, sat: .7, bright: -46, warm: 14),
      'direct' => _matrix(con: 1.28, sat: 1.08, bright: 14, warm: -6),
      'rim' => _matrix(con: 1.2, bright: -30),
      'emergency' => _matrix(con: 1.25, sat: 0, bright: -8, tint: const [1.15, .18, .16]),
      'dappled' => _matrix(con: 1.06, bright: -12, warm: 12),
      'candle' => _matrix(con: 1.08, sat: .85, bright: -22, warm: 30, tint: const [1.05, .88, .66]),
      'lowkey' => _matrix(con: 1.35, sat: .9, bright: -30),
      'moon' => _matrix(con: 1.1, sat: .3, bright: -24, tint: const [.66, .8, 1.14]),
      'gels' => _matrix(con: 1.12, sat: .45, bright: -10),
      'under' => _matrix(con: 1.18, bright: -18),
      'venetian' => _matrix(con: 1.14, sat: .9, bright: -4, warm: 10),
      'highkey' => _matrix(con: .82, sat: .94, bright: 34),
      _ => _identity,
    };

/// دمج مصفوفتين: a ثم b
List<double> _then(List<double> a, List<double> b) => [
      for (var row = 0; row < 3; row++)
        for (var col = 0; col < 5; col++)
          b[row * 5] * a[col] + b[row * 5 + 1] * a[5 + col] + b[row * 5 + 2] * a[10 + col] + (col == 4 ? b[row * 5 + 4] : 0),
    ];

double _strength(Map<dynamic, dynamic> f) => (_n(f['k'], 100) / 100).clamp(0.0, 1.0).toDouble();

/// مصفوفة الإطار كاملة (4×5)، أو null إذا لا تغيير
List<double>? lookMatrix(Map<dynamic, dynamic> f) {
  final name = f['f'];
  final t = _strength(f);
  final b = _n(f['b'], 0).clamp(-60.0, 60.0).toDouble();
  final c = _n(f['c'], 0).clamp(-50.0, 50.0).toDouble();
  final s = _n(f['s'], 0).clamp(-100.0, 100.0).toDouble();
  final w = _n(f['w'], 0).clamp(-50.0, 50.0).toDouble();
  if ((name == null || name == '') && b == 0 && c == 0 && s == 0 && w == 0) return null;
  final base = _base(name);
  final look = [for (var i = 0; i < 15; i++) _identity[i] + (base[i] - _identity[i]) * t];
  return [..._then(look, _matrix(con: 1 + c / 100, sat: 1 + s / 100, bright: b, warm: w)), 0, 0, 0, 1, 0];
}

bool _hasLight(Map<dynamic, dynamic> f) => _n(f['g'], 0) > 0 || (lightLooks.any((l) => l.$1 == f['f']) && _strength(f) > 0);

/// طبقات الضوء والظل فوق الصورة
void paintLight(Canvas canvas, Size size, Map<dynamic, dynamic> f) {
  final name = f['f'];
  final t = _strength(f);
  final w = size.width, h = size.height;
  if (w <= 0 || h <= 0) return;
  final rect = Offset.zero & size;
  final long = math.max(w, h), short = math.min(w, h);
  Color a(int rgb, double opacity) => Color(0xFF000000 | rgb).withAlpha((opacity.clamp(0.0, 1.0) * 255).round());

  void fill(ui.Gradient g, BlendMode mode) => canvas.drawRect(
      rect,
      Paint()
        ..shader = g
        ..blendMode = mode);

  // توهج دائري من نقطة
  void glow(double x, double y, double radius, int rgb, double opacity, [BlendMode mode = BlendMode.screen]) =>
      fill(ui.Gradient.radial(Offset(x * w, y * h), radius * long, [a(rgb, opacity * t), a(rgb, opacity * t * .45), a(rgb, 0)], [0, .5, 1]), mode);

  // تعتيم حول مركز
  void shade(double opacity, [double y = .5, double clear = .35, double x = .5]) => fill(
      ui.Gradient.radial(Offset(x * w, y * h), long * .78, [a(0, 0), a(0, 0), a(0, opacity)], [0, clear.clamp(0.0, .95), 1]), BlendMode.srcOver);

  // تدرج من جهة إلى أخرى
  void side(Offset from, Offset to, int rgb, double opacity, BlendMode mode, [double reach = 1]) => fill(
      ui.Gradient.linear(Offset(from.dx * w, from.dy * h), Offset(to.dx * w, to.dy * h), [a(rgb, opacity * t), a(rgb, 0)], [0, reach]), mode);

  canvas.save();
  canvas.clipRect(rect);
  switch (name) {
    case 'flash':
      glow(.5, .4, .62, 0xFFFFFF, .42, BlendMode.softLight);
      glow(.5, .4, .4, 0xFFF8EC, .2);
      shade(.45 * t);
    case 'silhouette':
      glow(.5, .3, .75, 0xFF9A4D, .85);
      glow(.5, .3, .28, 0xFFE6B0, .55);
      side(const Offset(.5, 1), const Offset(.5, 0), 0x000000, .75, BlendMode.srcOver, .55);
    case 'direct':
      glow(.5, .45, .45, 0xFFFFFF, .5, BlendMode.overlay);
      shade(.72 * t, .45, .3);
    case 'rim':
      shade(.4 * t);
      side(const Offset(0, .4), const Offset(1, .4), 0x6FE3FF, .9, BlendMode.screen, .26);
      side(const Offset(1, .4), const Offset(0, .4), 0xFFB36B, .9, BlendMode.screen, .26);
    case 'emergency':
      glow(0, .25, .9, 0xFF1020, .7);
      glow(1, .85, .6, 0xB0001A, .5);
      shade(.6 * t, .45, .25);
    case 'dappled':
      final r = math.Random(7);
      for (var i = 0; i < 46; i++) {
        final sun = i.isEven;
        final at = Offset(r.nextDouble() * w, r.nextDouble() * h);
        final radius = short * (.035 + r.nextDouble() * .075);
        canvas.drawOval(
            Rect.fromCenter(center: at, width: radius * 2, height: radius * (1.1 + r.nextDouble())),
            Paint()
              ..color = sun ? a(0xFFE3A6, .55 * t) : a(0x102008, .35 * t)
              ..blendMode = sun ? BlendMode.softLight : BlendMode.multiply
              ..maskFilter = MaskFilter.blur(BlurStyle.normal, radius * .35));
        if (sun && i % 4 == 0) {
          canvas.drawCircle(
              at,
              radius * .5,
              Paint()
                ..color = a(0xFFD890, .35 * t)
                ..blendMode = BlendMode.screen
                ..maskFilter = MaskFilter.blur(BlurStyle.normal, radius * .4));
        }
      }
    case 'candle':
      glow(.5, .92, .75, 0xFF8A1E, .5);
      glow(.5, .88, .32, 0xFFD27A, .35);
      shade(.82 * t, .68, .18);
    case 'lowkey':
      side(const Offset(1, .35), const Offset(0, .65), 0x000000, .88, BlendMode.srcOver, .85);
      glow(.18, .3, .55, 0xFFF1DE, .3, BlendMode.softLight);
      shade(.55 * t, .4, .3, .35);
    case 'moon':
      glow(.85, .05, .85, 0x8FB4FF, .42);
      glow(.85, .05, .18, 0xEAF1FF, .5);
      side(const Offset(0, 1), const Offset(.7, .2), 0x020818, .75, BlendMode.srcOver);
    case 'gels':
      side(const Offset(0, .3), const Offset(1, .6), 0xFF1F8F, .85, BlendMode.softLight, .75);
      side(const Offset(1, .6), const Offset(0, .3), 0x00C8FF, .85, BlendMode.softLight, .75);
      side(const Offset(0, .3), const Offset(1, .6), 0xE0107A, .45, BlendMode.screen, .6);
      side(const Offset(1, .6), const Offset(0, .3), 0x0068E0, .45, BlendMode.screen, .6);
    case 'under':
      side(const Offset(.5, 0), const Offset(.5, 1), 0x000000, .85, BlendMode.srcOver, .7);
      glow(.5, 1.05, .7, 0xFFE2B8, .55);
    case 'venetian':
      canvas.save();
      canvas.translate(w / 2, h / 2);
      canvas.rotate(-.35);
      final step = short / 8;
      final bar = Paint()
        ..color = a(0x0A0604, .72 * t)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, step * .08);
      for (var y = -long; y < long; y += step) {
        canvas.drawRect(Rect.fromLTWH(-long, y, long * 2, step * .52), bar);
      }
      canvas.restore();
      glow(.8, .2, .7, 0xFFC27A, .25);
    case 'highkey':
      glow(.5, .35, .7, 0xFFFFFF, .35, BlendMode.softLight);
      fill(ui.Gradient.radial(Offset(w / 2, h / 2), long * .72, [a(0xFFFFFF, 0), a(0xFFFFFF, 0), a(0xFFFFFF, .6 * t)], [0, .45, 1]), BlendMode.screen);
  }
  final g = (_n(f['g'], 0) / 100).clamp(0.0, 1.0).toDouble();
  if (g > 0) shade(.85 * g);
  canvas.restore();
}

class _LightPainter extends CustomPainter {
  _LightPainter(this.f);
  final Map<dynamic, dynamic> f;

  @override
  void paint(Canvas canvas, Size size) => paintLight(canvas, size, f);

  @override
  bool shouldRepaint(_LightPainter old) => old.f['f'] != f['f'] || old.f['k'] != f['k'] || old.f['g'] != f['g'];
}

/// الفلتر (f) وقوته (k) والتعديلات اليدوية، على صورة أو فيديو
Widget toned(Map<dynamic, dynamic> frame, Widget child) {
  final m = lookMatrix(frame);
  var out = m == null ? child : ColorFiltered(colorFilter: ColorFilter.matrix(m), child: child);
  if (_hasLight(frame)) out = CustomPaint(foregroundPainter: _LightPainter(Map.of(frame)), child: out);
  return out;
}

/// يحرق المظهر داخل صورة (للصور الإضافية في المنشور) ويعيد PNG
Future<List<int>> bakeLook(List<int> bytes, Map<dynamic, dynamic> frame, double maxWidth) async {
  final image = await decodeImageFromList(Uint8List.fromList(bytes));
  final scale = math.min(1.0, maxWidth / image.width);
  final size = Size((image.width * scale).roundToDouble(), (image.height * scale).roundToDouble());
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final m = lookMatrix(frame);
  final paint = Paint()..filterQuality = FilterQuality.high;
  if (m != null) paint.colorFilter = ColorFilter.matrix(m);
  canvas.drawImageRect(image, Offset.zero & Size(image.width.toDouble(), image.height.toDouble()), Offset.zero & size, paint);
  if (_hasLight(frame)) paintLight(canvas, size, frame);
  final picture = recorder.endRecording();
  final out = await picture.toImage(size.width.round(), size.height.round());
  final data = await out.toByteData(format: ui.ImageByteFormat.png);
  picture.dispose();
  image.dispose();
  out.dispose();
  return data!.buffer.asUint8List();
}
