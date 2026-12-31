import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// تفضيلات هذا الهاتف
final textScale = ValueNotifier<double>(1);
final reduceMotion = ValueNotifier<bool>(false);
bool autoplayVideos = true;

Future<void> loadDevicePrefs() async {
  final p = await SharedPreferences.getInstance();
  textScale.value = p.getDouble('text_scale') ?? 1;
  reduceMotion.value = p.getBool('reduce_motion') ?? false;
  autoplayVideos = p.getBool('autoplay') ?? true;
}

Future<void> setTextScale(double v) async {
  textScale.value = v;
  await (await SharedPreferences.getInstance()).setDouble('text_scale', v);
}

Future<void> setReduceMotion(bool v) async {
  reduceMotion.value = v;
  await (await SharedPreferences.getInstance()).setBool('reduce_motion', v);
}

Future<void> setAutoplay(bool v) async {
  autoplayVideos = v;
  await (await SharedPreferences.getInstance()).setBool('autoplay', v);
}
