import 'dart:io';
import 'dart:math';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'media.dart';

SupabaseClient get sb => Supabase.instance.client;
String get myId => sb.auth.currentUser!.id;
const redirect = 'app.qfy.social://login';

typedef Json = Map<String, dynamic>;

const postColumns = '*, profile:profiles!posts_author_fkey(*)';

final _links = <String, ({String url, DateTime until})>{};

/// الرابط المحفوظ إن كان صالحاً
String? cachedUrl(String path, [String bucket = 'media']) {
  final hit = _links['$bucket/$path'];
  return hit != null && hit.until.isAfter(DateTime.now()) ? hit.url : null;
}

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
Future<Json> sendMessage(String to,
    {String kind = 'text', String body = '', File? file, String? postId, String? replyTo, bool once = false, String mediaPath = '', bool forwarded = false}) async {
  var path = mediaPath;
  if (file != null) {
    final video = kind == 'video';
    final audio = kind == 'audio';
    path = '$myId/${newId()}.${video ? 'mp4' : (audio ? 'm4a' : 'jpg')}';
    await sb.storage.from('chat').upload(path, file, fileOptions: FileOptions(contentType: video ? 'video/mp4' : (audio ? 'audio/mp4' : 'image/jpeg')));
  }
  return await sb.from('messages').insert({
    'sender': myId,
    'recipient': to,
    'kind': kind,
    'body': body,
    'media_path': path,
    if (postId != null) 'post_id': postId,
    if (replyTo != null) 'reply_to': replyTo,
    'once': once,
    if (schema3 && forwarded) 'forwarded': true,
  }).select().single();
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
      for (final m in RegExp(r'#([\p{L}\p{M}\p{N}_]+)', unicode: true).allMatches(text)) m.group(1)!.toLowerCase()
    }.take(30).toList();

Future<void> publish(
    {required File file, required bool video, required String kind, required String caption, List<Json> overlays = const [], Json frame = const {}, int hours = 24, String audience = '', Json extra = const {}, List<File> extras = const [], File? cover}) async {
  final id = newId();
  final png = file.path.endsWith('.png');
  final ext = video ? 'mp4' : (png ? 'png' : 'jpg');
  final path = '$myId/$id.$ext';
  await sb.storage.from('media').upload(path, file,
      fileOptions: FileOptions(contentType: video ? 'video/mp4' : (png ? 'image/png' : 'image/jpeg'), cacheControl: '31536000'));
  final uploaded = [path];
  Future<String> add(File f) async {
    final name = '$myId/${newId()}.${f.path.endsWith('.png') ? 'png' : 'jpg'}';
    await sb.storage.from('media').upload(name, f,
        fileOptions: FileOptions(contentType: f.path.endsWith('.png') ? 'image/png' : 'image/jpeg', cacheControl: '31536000'));
    uploaded.add(name);
    return name;
  }

  try {
    final more = [for (final f in extras) await add(f)];
    final coverPath = cover == null ? null : await add(cover);
    await sb.from('posts').insert({
      if (more.isNotEmpty) 'extra_media': more,
      if (coverPath != null) 'cover_path': coverPath,
      'id': id,
      'author': myId,
      'kind': video && kind == 'post' ? 'reel' : kind,
      'media_path': path,
      'media_type': video ? 'video' : 'image',
      'caption': caption,
      'tags': tagsOf(caption),
      'overlays': overlays,
      'frame': frame,
      if (schema3 && kind == 'story' && hours != 24) 'expires_at': DateTime.now().toUtc().add(Duration(hours: hours)).toIso8601String(),
      if (schema3 && kind == 'story' && audience.isNotEmpty) 'audience': audience,
      ...extra,
    });
  } catch (_) {
    await sb.storage.from('media').remove(uploaded);
    rethrow;
  }
}

void toast(BuildContext context, String message) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

String errorText(Object e) {
  if (e is PostgrestException && e.message.contains('rate_limit')) return 'محاولات كثيرة، انتظر قليلاً';
  if (e is String) return e; // رسالة كتبناها للمستخدم
  if (e is PostgrestException && e.code == '23505') return e.message.contains('username') ? 'هذا الاسم مستخدم من قبل' : 'تم هذا من قبل';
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
  final since = DateTime.now().toUtc().subtract(const Duration(hours: 48)).toIso8601String();
  final all = await sb.from('posts').select(postColumns).inFilter('author', ids).eq('kind', 'story').gt('created_at', since).order('created_at', ascending: true);
  final rows = all.where(storyAlive).toList();
  if (rows.isNotEmpty) {
    final seen = await sb.from('views').select('post_id').eq('user_id', myId).inFilter('post_id', [for (final s in rows) s['id'] as String]);
    seenStories.value = {...seenStories.value, for (final v in seen) v['post_id'] as String};
  }
  final next = {...activeStories.value}..removeWhere((k, _) => ids.contains(k));
  for (final s in rows) {
    next.putIfAbsent(s['author'] as String, () => []).add(s);
  }
  activeStories.value = next;
}

void clearCaches() {
  activeStories.value = {};
  seenStories.value = {};
  chatCache.clear();
  _links.clear();
  _thumbs.clear();
  hiddenPosts.clear();
  mutedPosts.clear();
  mutedStories.clear();
  dropVideos();
}

/// هل نُفّذ ملف update-3 على الخادم
bool schema3 = false;

final seenStories = ValueNotifier<Set<String>>({});

/// آخر رسائل كل محادثة، لفتحها فوراً
final chatCache = <String, List<Json>>{};

bool storyAlive(Json s) {
  final until = s['expires_at'] == null
      ? DateTime.parse(s['created_at'] as String).add(const Duration(hours: 24))
      : DateTime.parse(s['expires_at'] as String);
  return until.isAfter(DateTime.now());
}

const _jpegChannel = MethodChannel('qfy/jpeg');

/// يصغّر حجم الصورة المعدّلة دون فرق ظاهر في الجودة
Future<File> toJpeg(File png, [int quality = 92]) async {
  final path = await _jpegChannel.invokeMethod<String>('convert', {'path': png.path, 'quality': quality});
  return path == null ? png : File(path);
}

/// كل ملفات المنشور في التخزين
List<String> mediaFiles(Json p) => [
      p['media_path'] as String,
      for (final m in (p['extra_media'] as List?) ?? const []) m as String,
      if (((p['cover_path'] as String?) ?? '').isNotEmpty) p['cover_path'] as String,
    ];

/// ما أخفيته ومن كتمته، لا يراه غيري
final hiddenPosts = <String>{}, mutedPosts = <String>{}, mutedStories = <String>{};

/// يتغيّر حين يتغيّر ما أكتمه أو أخفيه، فتحدّث الشاشات المفتوحة نفسها
final hiddenChanged = ValueNotifier<int>(0);

String _hiddenState() => ([...hiddenPosts, '|', ...mutedPosts, '|', ...mutedStories]).join(',');

Future<void> loadHidden() async {
  final before = _hiddenState();
  try {
    final me = myId;
    final m = await sb.from('mutes').select().eq('user_id', me);
    final h = await sb.from('hidden_posts').select('post_id').eq('user_id', me);
    mutedPosts
      ..clear()
      ..addAll([for (final r in m) if (r['posts'] == true) r['muted_id'] as String]);
    mutedStories
      ..clear()
      ..addAll([for (final r in m) if (r['stories'] == true) r['muted_id'] as String]);
    hiddenPosts
      ..clear()
      ..addAll([for (final r in h) r['post_id'] as String]);
    if (before != _hiddenState()) hiddenChanged.value++;
  } catch (_) {}
}

bool unwanted(Json p) => hiddenPosts.contains(p['id']) || mutedPosts.contains(p['author']);

/// «منذ ٣ س» بدل التاريخ الطويل
String timeAgo(String iso) {
  final t = DateTime.parse(iso).toLocal();
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'الآن';
  if (d.inHours < 1) return 'منذ ${d.inMinutes} د';
  if (d.inDays < 1) return 'منذ ${d.inHours} س';
  if (d.inDays < 7) return 'منذ ${d.inDays} ي';
  return '${t.day}/${t.month}/${t.year}';
}

/// مجدول ولم يحن وقته
bool scheduled(Json p) => p['publish_at'] != null && DateTime.parse(p['publish_at'] as String).isAfter(DateTime.now());
