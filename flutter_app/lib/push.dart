import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'data.dart';

/// سُجّل الجهاز: الإشعارات والتطبيق في الخلفية تأتي من Firebase
bool pushReady = false;
StreamSubscription<String>? _refresh;

/// عند الخروج يُلغى رمز الجهاز فلا تصله إشعارات الحساب
Future<void> startPush({required bool signedIn}) async {
  try {
    await Firebase.initializeApp();
    final messaging = FirebaseMessaging.instance;
    await _refresh?.cancel();
    pushReady = false;
    if (!signedIn) return await messaging.deleteToken();
    Future<void> save(String token) async {
      await sb.rpc<void>('register_push', params: {'t': token});
      pushReady = true;
    }

    _refresh = messaging.onTokenRefresh.listen((t) => save(t).catchError((Object _) {}));
    final token = await messaging.getToken();
    if (token != null) await save(token);
  } catch (_) {}
}
