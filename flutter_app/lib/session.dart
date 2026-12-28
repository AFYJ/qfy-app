import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'data.dart';

/// الحسابات المحفوظة على هذا الجهاز للتبديل بينها
const _key = 'qfy_accounts';

Future<List<Json>> accounts() async {
  final prefs = await SharedPreferences.getInstance();
  return [for (final s in prefs.getStringList(_key) ?? <String>[]) jsonDecode(s) as Json];
}

Future<void> _write(List<Json> list) async =>
    (await SharedPreferences.getInstance()).setStringList(_key, [for (final a in list) jsonEncode(a)]);

Future<void> _queue = Future.value();

/// تعديلات متتالية حتى لا يكتب حدثان فوق بعضهما
Future<void> _change(void Function(List<Json>) edit) => _queue = _queue.then((_) async {
      final list = await accounts();
      edit(list);
      await _write(list);
    }).catchError((Object _) {});

Future<void> remember({Json? profile}) async {
  final session = sb.auth.currentSession;
  if (session == null) return;
  final id = session.user.id;
  await _change((list) {
    final i = list.indexWhere((a) => a['id'] == id);
    final old = i < 0 ? <String, dynamic>{} : list[i];
    final next = <String, dynamic>{
      'id': id,
      'token': session.refreshToken,
      'username': profile?['username'] ?? old['username'] ?? '',
      'avatar': profile?['avatar'] ?? old['avatar'] ?? '',
    };
    i < 0 ? list.add(next) : list[i] = next;
  });
}

Future<void> forget(String id) => _change((list) => list.removeWhere((a) => a['id'] == id));
