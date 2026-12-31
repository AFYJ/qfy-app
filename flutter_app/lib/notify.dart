import 'dart:async';
import 'package:flutter/services.dart';
import 'data.dart';
import 'live.dart';
import 'push.dart';

const _channel = MethodChannel('qfy/notify');

/// المحادثة المفتوحة الآن، فلا تُنبّه عن رسائلها
String? openPeer;

StreamSubscription<Json>? _feed;
final _seen = <String>{};

Future<void> askNotifications() => _channel.invokeMethod<void>('ask').catchError((Object _) {});

Future<void> notify(String key, String title, String body) =>
    _channel.invokeMethod<void>('show', {'tag': key, 'title': title, 'body': body}).catchError((Object _) {});

/// تنبيهات الرسائل ما دام التطبيق يعمل، في الواجهة أو الخلفية
void listenNotifications(String? userId) {
  _feed?.cancel();
  _seen.clear();
  if (userId == null) return;
  _feed = live.messages.listen((m) async {
    final id = m['id'], from = m['sender'];
    if (id is! String || from is! String || m['recipient'] != userId || m['read_at'] != null) return;
    if (DateTime.now().toUtc().difference(DateTime.parse(m['created_at'] as String)).inSeconds > 60) return;
    if (!_seen.add(id) || (live.foreground && openPeer == from) || (!live.foreground && pushReady)) return;
    try {
      final pref = await sb.from('chat_prefs').select().eq('user_id', userId).eq('other_id', from).maybeSingle();
      if (pref?['muted'] == true) return;
      final mine = await sb.from('notify_prefs').select('messages').eq('user_id', userId).maybeSingle();
      if (mine?['messages'] == false) return;
      final who = await sb.from('profiles').select('username').eq('id', from).single();
      await notify(from, who['username'] as String, messagePreview(m));
    } catch (_) {}
  });
}
