import 'dart:io';
import 'dart:math';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

SupabaseClient get sb => Supabase.instance.client;
String get myId => sb.auth.currentUser!.id;
const redirect = 'app.qfy.social://login';

typedef Json = Map<String, dynamic>;

const postColumns = '*, profile:profiles!posts_author_fkey(*)';

final _links = <String, ({String url, DateTime until})>{};

Future<String> mediaUrl(String path, [String bucket = 'media']) async {
  final key = '$bucket/$path';
  final hit = _links[key];
  if (hit != null && hit.until.isAfter(DateTime.now())) return hit.url;
  final url = await sb.storage.from(bucket).createSignedUrl(path, 21600);
  _links[key] = (url: url, until: DateTime.now().add(const Duration(hours: 5)));
  return url;
}

const _thumbChannel = MethodChannel('qfy/thumb');
final _thumbs = <String, Future<Uint8List?>>{};

Future<Uint8List?> videoThumb(String path) => _thumbs.putIfAbsent(path, () async {
      try {
        return await _thumbChannel.invokeMethod<Uint8List>('get', await mediaUrl(path));
      } catch (_) {
        _thumbs.remove(path);
        return null;
      }
    });

/// رفع ملف وإرساله في محادثة
Future<void> sendMessage(String to,
    {String kind = 'text', String body = '', File? file, String? postId, String? replyTo, bool once = false}) async {
  var path = '';
  if (file != null) {
    final video = kind == 'video';
    final audio = kind == 'audio';
    path = '$myId/${newId()}.${video ? 'mp4' : (audio ? 'm4a' : 'jpg')}';
    await sb.storage.from('chat').upload(path, file, fileOptions: FileOptions(contentType: video ? 'video/mp4' : (audio ? 'audio/mp4' : 'image/jpeg')));
  }
  await sb.from('messages').insert({
    'sender': myId,
    'recipient': to,
    'kind': kind,
    'body': body,
    'media_path': path,
    if (postId != null) 'post_id': postId,
    if (replyTo != null) 'reply_to': replyTo,
    'once': once,
  });
}

String messagePreview(Json m) => switch (m['kind'] as String) {
      'image' => '📷 صورة',
      'video' => '🎬 فيديو',
      'audio' => '🎤 رسالة صوتية',
      'post' => '↗ منشور',
      'call' => '📞 ${m['body']}',
      _ => m['body'] as String,
    };

String avatarUrl(String path) => sb.storage.from('avatars').getPublicUrl(path);

Future<List<String>> followingIds() async {
  final rows = await sb.from('follows').select('following').eq('follower', myId).eq('status', 'active');
  return [for (final r in rows) r['following'] as String];
}

/// معرّف عشوائي بصيغة UUID
String newId() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

List<String> tagsOf(String text) => {
      for (final m in RegExp(r'#([\p{L}\p{N}_]+)', unicode: true).allMatches(text)) m.group(1)!.toLowerCase()
    }.take(30).toList();

Future<void> publish(
    {required File file, required bool video, required String kind, required String caption, List<Json> overlays = const [], Json frame = const {}}) async {
  final id = newId();
  final png = file.path.endsWith('.png');
  final ext = video ? 'mp4' : (png ? 'png' : 'jpg');
  final path = '$myId/$id.$ext';
  await sb.storage.from('media').upload(path, file,
      fileOptions: FileOptions(contentType: video ? 'video/mp4' : (png ? 'image/png' : 'image/jpeg'), cacheControl: '31536000'));
  try {
    await sb.from('posts').insert({
      'id': id,
      'author': myId,
      'kind': video && kind == 'post' ? 'reel' : kind,
      'media_path': path,
      'media_type': video ? 'video' : 'image',
      'caption': caption,
      'tags': tagsOf(caption),
      'overlays': overlays,
      'frame': frame,
    });
  } catch (_) {
    await sb.storage.from('media').remove([path]);
    rethrow;
  }
}

void toast(BuildContext context, String message) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

String errorText(Object e) {
  if (e is PostgrestException && e.code == '23505') return 'هذا الاسم مستخدم من قبل';
  if (e is PostgrestException && e.code == '42501') return 'إعدادات الخصوصية لا تسمح بهذا';
  if (e is AuthException) {
    if (e.message.contains('Invalid login')) return 'البريد أو كلمة المرور غير صحيحة';
    if (e.message.contains('not confirmed')) return 'أكّد بريدك من الرسالة التي وصلتك أولاً';
    return e.message;
  }
  return 'لم تنجح العملية. تحقق من الإنترنت وحاول مجدداً';
}

/// ينفّذ عملية ويعرض الخطأ إن فشلت
Future<bool> attempt(BuildContext context, Future<void> Function() action) async {
  try {
    await action();
    return true;
  } catch (e) {
    if (context.mounted) toast(context, errorText(e));
    return false;
  }
}

/// القصص الفعالة حسب صاحبها، لإظهار الحلقة الحمراء في كل مكان
final activeStories = ValueNotifier<Map<String, List<Json>>>({});

Future<void> refreshStories(List<String> ids) async {
  if (ids.isEmpty) return;
  final since = DateTime.now().toUtc().subtract(const Duration(hours: 24)).toIso8601String();
  final rows = await sb.from('posts').select(postColumns).inFilter('author', ids).eq('kind', 'story').gt('created_at', since).order('created_at', ascending: true);
  final next = {...activeStories.value}..removeWhere((k, _) => ids.contains(k));
  for (final s in rows) {
    next.putIfAbsent(s['author'] as String, () => []).add(s);
  }
  activeStories.value = next;
}

void clearCaches() {
  activeStories.value = {};
  _links.clear();
  _thumbs.clear();
}
