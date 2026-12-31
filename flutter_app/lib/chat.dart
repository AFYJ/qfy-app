import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'call.dart';
import 'camera.dart';
import 'data.dart';
import 'ui.dart';
import 'live.dart';
import 'media.dart';
import 'people.dart';
import 'notify.dart';
import 'swipe.dart';
import 'settings.dart';
import 'social.dart';
import 'stories.dart';
import 'voice.dart';
import 'widgets.dart';

/// يستدعي reload عند أي تغيير في صفوف تخصني
RealtimeChannel watch(String table, String column, VoidCallback reload) => sb
    .channel('$table-$column-${newId()}')
    .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: column, value: myId),
        callback: (_) => reload())
    .subscribe();

Future<List<Json>> followedProfiles() async {
  final ids = await followingIds();
  if (ids.isEmpty) return [];
  return sb.from('profiles').select().inFilter('id', ids);
}

void openChat(BuildContext context, Json peer) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ChatScreen(peer)));

String when(String iso) {
  final t = DateTime.parse(iso).toLocal();
  final now = DateTime.now();
  final clock = '${t.hour}:${t.minute.toString().padLeft(2, '0')}';
  if (t.year == now.year && t.month == now.month && t.day == now.day) return clock;
  return '${t.day}/${t.month} $clock';
}

class Inbox extends StatefulWidget {
  const Inbox({super.key, this.requestsOnly = false});
  final bool requestsOnly;

  @override
  State<Inbox> createState() => _InboxState();
}

typedef Conversation = ({Json peer, Json last, int unread, bool pinned, bool archived, bool silent});

class _InboxState extends State<Inbox> {
  List<Conversation>? chats;
  Set<String> requests = {};
  bool failed = false;
  bool archived = false;
  String filter = '';
  Timer? wait;
  late final Timer poll;
  late final List<StreamSubscription<Object?>> feeds;

  @override
  void initState() {
    super.initState();
    feeds = [live.messages.listen((_) => soon()), live.gone.listen((_) => soon()), live.resync.listen((_) => soon())];
    // احتياط عند انقطاع القناة الفورية
    poll = Timer.periodic(const Duration(seconds: 8), (_) {
      if (mounted && !live.online && live.foreground && (ModalRoute.of(context)?.isCurrent ?? true)) load();
    });
    load();
  }

  void soon() {
    wait?.cancel();
    wait = Timer(const Duration(milliseconds: 150), load);
  }

  @override
  void dispose() {
    wait?.cancel();
    poll.cancel();
    for (final s in feeds) {
      s.cancel();
    }
    super.dispose();
  }

  Future<void> load() async {
    if (!mounted) return;
    if (failed) setState(() => failed = false);
    final ok = await attempt(context, () async {
      final rows = await sb.rpc<List<dynamic>>('my_chats');
      final prefs = await sb.from('chat_prefs').select().eq('user_id', myId);
      final asked = await sb.rpc<List<dynamic>>('chat_requests').catchError((Object _) => <dynamic>[]);
      final pref = {for (final p in prefs) p['other_id']: p};
      final last = <String, Json>{for (final r in rows) (r as Map)['peer'] as String: (r['msg'] as Map).cast<String, dynamic>()};
      final unread = <String, int>{for (final r in rows) (r as Map)['peer'] as String: (r['unread'] as num).toInt()};
      final people = last.isEmpty ? <Json>[] : await sb.from('profiles').select().inFilter('id', last.keys.toList());
      final list = <Conversation>[
        for (final p in people)
          (
            peer: p,
            last: last[p['id']]!,
            unread: unread[p['id']] ?? 0,
            pinned: pref[p['id']]?['pinned'] == true,
            archived: pref[p['id']]?['archived'] == true,
            silent: pref[p['id']]?['muted'] == true
          ),
      ]..sort((a, b) => a.pinned != b.pinned
          ? (a.pinned ? -1 : 1)
          : (b.last['created_at'] as String).compareTo(a.last['created_at'] as String));
      if (mounted) {
        setState(() {
          requests = {for (final x in asked) x as String};
          chats = list;
        });
      }
    });
    if (!ok && mounted && chats == null) setState(() => failed = true);
  }

  Future<void> open(Json peer) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ChatScreen(peer, request: requests.contains(peer['id']))));
    await load();
  }

  Future<void> start() async {
    final peer = await showModalBottomSheet<Json>(
      context: context,
      showDragHandle: true,
      builder: (_) => FutureBuilder<List<Json>>(
        future: followedProfiles(),
        builder: (context, s) {
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          if (s.data!.isEmpty) return const Empty(Icons.person_add_alt, 'تابع أشخاصاً لتراسلهم');
          return ListView(children: [
            for (final p in s.data!) ListTile(leading: Avatar(p, story: false), title: Text(p['username'] as String), onTap: () => Navigator.pop(context, p)),
          ]);
        },
      ),
    );
    if (peer != null && mounted) await open(peer);
  }

  Future<void> options(Conversation c) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.push_pin_outlined), title: Text(c.pinned ? 'إلغاء التثبيت' : 'تثبيت'), onTap: () => Navigator.pop(context, 'pin')),
          ListTile(leading: const Icon(Icons.archive_outlined), title: Text(c.archived ? 'إلغاء الأرشفة' : 'أرشفة'), onTap: () => Navigator.pop(context, 'archive')),
          if (schema3)
            ListTile(leading: const Icon(Icons.notifications_off_outlined), title: Text(c.silent ? 'إلغاء الكتم' : 'كتم'), onTap: () => Navigator.pop(context, 'mute')),
          ListTile(leading: const Icon(Icons.delete_outline, color: Colors.red), title: const Text('مسح المحادثة من عندي'), onTap: () => Navigator.pop(context, 'clear')),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'clear' && !await confirm(context, 'تُمسح المحادثة من عندك فقط.', 'مسح')) return;
    if (!mounted) return;
    await attempt(context, () => sb.from('chat_prefs').upsert({
          'user_id': myId,
          'other_id': c.peer['id'],
          if (choice == 'pin') 'pinned': !c.pinned,
          if (choice == 'archive') 'archived': !c.archived,
          if (choice == 'mute') 'muted': !c.silent,
          if (choice == 'clear') 'cleared_at': DateTime.now().toUtc().toIso8601String(),
        }, onConflict: 'user_id,other_id'));
    chatCache.remove(c.peer['id']);
    await load();
  }

  @override
  Widget build(BuildContext context) {
    final asking = chats?.where((c) => requests.contains(c.peer['id']) && !c.archived).length ?? 0;
    final list = chats
        ?.where((c) => c.archived == archived && requests.contains(c.peer['id']) == widget.requestsOnly && (c.peer['username'] as String).contains(filter))
        .toList();
    return Scaffold(
      appBar: AppBar(title: Text(widget.requestsOnly ? 'طلبات المراسلة' : (archived ? 'المؤرشفة' : 'الرسائل'), style: const TextStyle(fontWeight: FontWeight.w800)), actions: widget.requestsOnly ? null : [
        IconButton(onPressed: () => setState(() => archived = !archived), icon: Icon(archived ? Icons.inbox : Icons.archive_outlined)),
        IconButton(onPressed: start, icon: const Icon(Icons.edit_square)),
      ]),
      body: list == null
          ? Waiting(failed: failed, retry: load)
          : RefreshIndicator(
              onRefresh: load,
              child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                  child: TextField(
                    onChanged: (v) => setState(() => filter = v.trim().toLowerCase()),
                    decoration: InputDecoration(
                      hintText: 'بحث',
                      prefixIcon: const Icon(Icons.search),
                      isDense: true,
                      filled: true,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    ),
                  ),
                ),
                if (!widget.requestsOnly && !archived && filter.isEmpty) const Notes(),
                if (!widget.requestsOnly && !archived && filter.isEmpty && asking > 0)
                  ListTile(
                    leading: const CircleAvatar(child: Icon(Icons.mark_chat_unread_outlined)),
                    title: Text('طلبات المراسلة ($asking)'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () async {
                      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const Inbox(requestsOnly: true)));
                      await load();
                    },
                  ),
                if (list.isEmpty) Empty(Icons.send_outlined, filter.isNotEmpty ? 'لا توجد نتائج' : (archived ? 'لا توجد محادثات مؤرشفة' : 'لا توجد رسائل'), action: filter.isEmpty && !archived && !widget.requestsOnly ? 'ابدأ محادثة' : null, onAction: start),
                for (final c in list)
                  ListTile(
                    key: ValueKey(c.peer['id']),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                    leading: Avatar(c.peer, size: 56),
                    title: Row(children: [
                      Flexible(child: Text(c.peer['username'] as String, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: c.unread > 0 ? FontWeight.w800 : FontWeight.w500))),
                      if (c.silent) const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Icon(Icons.notifications_off, size: 14)),
                      if (c.pinned) const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Icon(Icons.push_pin, size: 14)),
                    ]),
                    subtitle: Text('${c.last['sender'] == myId ? 'أنت: ' : ''}${messagePreview(c.last)} · ${when(c.last['created_at'] as String)}',
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: c.unread > 0 ? FontWeight.w800 : null)),
                    trailing: c.unread > 0
                        ? Badge(label: Text('${c.unread}'), backgroundColor: const Color(0xFFF50263))
                        : IconButton(
                            onPressed: () async {
                              final shot = await openCamera(context);
                              if (shot == null || !context.mounted) return;
                              await attempt(context, () => sendMessage(c.peer['id'] as String, kind: shot.video ? 'video' : 'image', file: shot.file));
                              await load();
                            },
                            icon: const Icon(Icons.photo_camera_outlined)),
                    onTap: () => open(c.peer),
                    onLongPress: () => options(c),
                  ),
              ]),
            ),
    );
  }
}

const chatColors = [Color(0xFFF50263), Color(0xFF7B2FF7), Color(0xFF0A5BFF), Color(0xFF00A884), Color(0xFFF77737), Color(0xFF37404F)];

const reactionChoices = ['❤️', '😂', '😮', '😢', '😡', '👍'];

bool sameRow(Json a, Json b) => a.length == b.length && a.keys.every((k) => jsonEncode(a[k]) == jsonEncode(b[k]));

class ChatScreen extends StatefulWidget {
  const ChatScreen(this.peer, {super.key, this.request = false});
  final Json peer;
  final bool request;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final text = TextEditingController();
  final scroll = ScrollController();
  List<Json>? messages;
  final hidden = <String>{};
  final selected = <String>{};
  DateTime? cleared;
  Json? replyTo;
  bool sending = false, recording = false, older = false, loadingOlder = false;
  Color color = chatColors.first;
  bool loadFailed = false;
  late final RealtimeChannel pair;
  late final List<StreamSubscription<Object?>> feeds;
  late final Timer poll;
  final typing = ValueNotifier<bool>(false);
  Timer? typingEnd;
  DateTime typedAt = DateTime(2000);
  String typed = '';
  bool pairReady = false, catching = false;
  int ticks = 0;
  /// طلب مراسلة؟ مجهول حتى يُحمَّل، فلا تُرسل «شوهدت» قبل معرفته
  late bool? asking = widget.request ? true : null;
  DateTime? seen;
  bool get request => asking == true;

  Future<void> loadSeen() async {
    try {
      final v = await sb.rpc<dynamic>('last_seen', params: {'other': peerId});
      if (mounted) setState(() => seen = v == null ? null : DateTime.parse(v as String));
    } catch (_) {}
  }

  String? get activity {
    final t = seen;
    if (t == null) return null;
    return DateTime.now().difference(t.toLocal()).inMinutes < 2 ? 'نشط الآن' : 'آخر ظهور ${timeAgo(t.toIso8601String())}';
  }

  String get peerId => widget.peer['id'] as String;

  @override
  void initState() {
    super.initState();
    messages = chatCache[peerId];
    openPeer = peerId;
    feeds = [live.messages.listen(apply), live.gone.listen(gone), live.resync.listen((_) => catchUp())];
    final ids = [myId, peerId]..sort();
    pair = sb.channel('pair:${ids[0]}:${ids[1]}', opts: const RealtimeChannelConfig(private: true)).onBroadcast(event: 'typing', callback: peerTyping);
    pair.subscribe((status, _) => pairReady = status == RealtimeSubscribeStatus.subscribed);
    text.addListener(announceTyping);
    // كل ثلاث ثوانٍ عند انقطاع القناة الفورية، وكل عشرين ثانية للاطمئنان
    poll = Timer.periodic(const Duration(seconds: 1), (_) {
      ticks++;
      if (ticks % 60 == 0 && live.foreground) loadSeen();
      if (ticks % (live.online ? 20 : 3) == 0 && mounted && live.foreground && (ModalRoute.of(context)?.isCurrent ?? true)) catchUp();
    });
    scroll.addListener(() {
      if (scroll.position.pixels > scroll.position.maxScrollExtent - 300) loadOlder();
    });
    loadColor();
    loadSeen();
    load();
  }

  Future<void> loadColor() async {
    final v = (await SharedPreferences.getInstance()).getInt('chat_color_$peerId');
    if (mounted && v != null && v < chatColors.length) setState(() => color = chatColors[v]);
  }

  void peerTyping(Map<String, dynamic> p) {
    final data = p['payload'] is Map ? p['payload'] as Map : p;
    if (!mounted || data['from'] != peerId) return;
    typingEnd?.cancel();
    typing.value = data['stop'] != true;
    if (typing.value) typingEnd = Timer(const Duration(seconds: 4), () => typing.value = false);
  }

  void announceTyping() {
    final value = text.text;
    if (value == typed) return;
    typed = value;
    if (!pairReady) return;
    final stop = value.trim().isEmpty;
    final now = DateTime.now();
    if (!stop && now.difference(typedAt).inMilliseconds < 2000) return;
    typedAt = stop ? DateTime(2000) : now;
    pair.sendBroadcastMessage(event: 'typing', payload: {'from': myId, 'stop': stop});
  }

  /// يجلب ما فات دون إعادة بناء المحادثة إن لم يتغير شيء
  Future<void> catchUp() async {
    if (catching || messages == null) return;
    catching = true;
    try {
      final rows = await between().order('created_at', ascending: false).limit(20);
      if (!mounted || messages == null) return;
      final fresh = {for (final m in rows) m['id'] as String: m};
      DateTime at(Json m) => DateTime.parse(m['created_at'] as String);
      var changed = false, unread = false;
      final next = <Json>[];
      for (final m in messages!) {
        final now = fresh.remove(m['id']);
        if (now != null) {
          if (!sameRow(now, m)) changed = true;
          next.add(now);
        } else if (m['pending'] != true && rows.isNotEmpty && !at(m).isBefore(at(rows.last)) && !at(m).isAfter(at(rows.first))) {
          changed = true; // حُذفت
        } else {
          next.add(m);
        }
      }
      for (final m in fresh.values) {
        if (!keep(m)) continue;
        next.add(m);
        changed = true;
        if (m['recipient'] == myId && m['read_at'] == null) unread = true;
      }
      if (changed) put(next);
      if (unread) markRead();
    } catch (_) {
    } finally {
      catching = false;
    }
  }

  @override
  void dispose() {
    for (final s in feeds) {
      s.cancel();
    }
    poll.cancel();
    if (openPeer == peerId) openPeer = null;
    typingEnd?.cancel();
    typing.dispose();
    sb.removeChannel(pair);
    if (recording) stopVoice();
    text.dispose();
    scroll.dispose();
    super.dispose();
  }

  bool keep(Json m) =>
      !hidden.contains(m['id']) && (cleared == null || DateTime.parse(m['created_at'] as String).isAfter(cleared!));

  void put(List<Json> list) {
    list.sort((a, b) => DateTime.parse(b['created_at'] as String).compareTo(DateTime.parse(a['created_at'] as String)));
    chatCache[peerId] = [for (final m in list.take(40)) if (m['pending'] != true) m];
    setState(() => messages = list);
  }

  void apply(Json m) {
    final other = m['sender'] == myId ? m['recipient'] : m['sender'];
    if (!mounted || other != peerId || messages == null || !keep(m)) return;
    // نفس الرسالة تصل من قناتين
    var known = false;
    for (final x in messages!) {
      if (x['id'] != m['id']) continue;
      if (sameRow(x, m)) return;
      known = true;
    }
    // تعديل على رسالة أقدم من المعروض لا يُدرجها في غير موضعها
    if (!known && older && messages!.isNotEmpty && DateTime.parse(m['created_at'] as String).isBefore(DateTime.parse(messages!.last['created_at'] as String))) return;
    if (m['sender'] == peerId) typing.value = false;
    bool echo(Json x) => m['sender'] == myId && x['pending'] == true && x['kind'] == m['kind'] && x['body'] == m['body'];
    put([m, ...messages!.where((x) => x['id'] != m['id'] && !echo(x))]);
    if (m['recipient'] == myId && m['read_at'] == null) markRead();
  }

  void gone(String id) {
    if (mounted && messages != null && messages!.any((m) => m['id'] == id)) put(messages!.where((m) => m['id'] != id).toList());
  }

  void markRead() {
    if (asking != false) return;
    sb.rpc<void>('mark_read', params: {'other': peerId}).then((_) {}).catchError((Object _) {});
  }

  PostgrestFilterBuilder<List<Json>> between() =>
      sb.from('messages').select().or('and(sender.eq.$myId,recipient.eq.$peerId),and(sender.eq.$peerId,recipient.eq.$myId)');

  Future<void> load() async {
    if (loadFailed) setState(() => loadFailed = false);
    final ok = await attempt(context, () async {
        final pref = await sb.from('chat_prefs').select().eq('user_id', myId).eq('other_id', peerId).maybeSingle();
        final hides = await sb.from('message_hides').select('message_id').eq('user_id', myId);
        final rows = await between().order('created_at', ascending: false).limit(40);
        final followed = await sb.from('follows').select('follower').eq('follower', myId).eq('following', peerId).eq('status', 'active');
        final answered = await sb.from('messages').select('id').eq('sender', myId).eq('recipient', peerId).limit(1);
        if (!mounted) return;
        asking = followed.isEmpty && answered.isEmpty && rows.any((m) => m['sender'] == peerId);
        hidden
          ..clear()
          ..addAll([for (final h in hides) h['message_id'] as String]);
        cleared = pref?['cleared_at'] == null ? null : DateTime.parse(pref!['cleared_at'] as String);
        older = rows.length == 40;
        put([for (final m in messages ?? <Json>[]) if (m['pending'] == true) m, for (final m in rows) if (keep(m)) m]);
        if (rows.any((m) => m['recipient'] == myId && m['read_at'] == null)) markRead();
      });
    if (!ok && mounted && messages == null) setState(() => loadFailed = true);
  }

  Future<void> loadOlder() async {
    if (!older || loadingOlder || messages == null || messages!.isEmpty) return;
    loadingOlder = true;
    try {
      final rows = await between().lt('created_at', messages!.last['created_at'] as String).order('created_at', ascending: false).limit(40);
      if (mounted) {
        older = rows.length == 40;
        put([...messages!, for (final m in rows) if (keep(m)) m]);
      }
    } catch (_) {}
    loadingOlder = false;
  }

  /// النص والملصق يظهران فوراً ثم يُؤكَّدان
  Future<bool> send({String kind = 'text', String body = '', File? file, bool once = false, String? replyId}) async {
    final reply = replyId ?? replyTo?['id'] as String?;
    final temp = 'tmp-${newId()}';
    if (file == null && messages != null) {
      put([
        {'id': temp, 'sender': myId, 'recipient': peerId, 'kind': kind, 'body': body, 'media_path': '', 'reply_to': reply, 'once': false, 'pending': true,
          'created_at': DateTime.now().toUtc().toIso8601String()},
        ...messages!,
      ]);
    } else {
      setState(() => sending = true);
    }
    setState(() => replyTo = null);
    Json? row;
    final ok = await attempt(context, () async => row = await sendMessage(peerId, kind: kind, body: body, file: file, replyTo: reply, once: once));
    if (!mounted) return ok;
    setState(() => sending = false);
    if (messages != null) {
      // الرسالة الفاشلة تبقى ليعيد المستخدم إرسالها
      put([
        if (row != null) row!,
        for (final m in messages!)
          if (m['id'] == temp) ...[if (!ok) {...m, 'failed': true}] else if (m['id'] != row?['id']) m,
      ]);
    }
    if (ok && asking != false) {
      setState(() => asking = false);
      markRead();
    }
    return ok;
  }

  Future<void> sendText() async {
    final body = text.text.trim();
    if (body.isEmpty) return;
    text.clear();
    await send(body: body);
  }

  Future<void> record() async {
    final ok = await startVoice();
    if (!mounted) return;
    if (ok) {
      setState(() => recording = true);
    } else {
      toast(context, 'اسمح باستخدام المايك ثم اضغط مرة أخرى');
    }
  }

  Future<void> finishRecording(bool keepIt) async {
    setState(() => recording = false);
    final path = await stopVoice();
    if (!keepIt || path == null || !mounted) return;
    await send(kind: 'audio', file: File(path));
  }

  /// الكاميرا ومنها المعرض
  Future<void> media({bool once = false}) async {
    final shot = await openCamera(context);
    if (shot == null || !mounted) return;
    if (await shot.file.length() > 25 * 1024 * 1024) {
      if (mounted) toast(context, 'الملف أكبر من 25 ميغابايت');
      return;
    }
    await send(kind: shot.video ? 'video' : 'image', file: shot.file, once: once);
  }

  Future<void> attach() async {
    final once = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('الكاميرا والمعرض'), onTap: () => Navigator.pop(context, false)),
          ListTile(leading: const Icon(Icons.timer_outlined), title: const Text('صورة أو فيديو يُفتح مرة واحدة'), onTap: () => Navigator.pop(context, true)),
        ]),
      ),
    );
    if (once != null) await media(once: once);
  }

  Future<void> stickers() async {
    final s = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Wrap(alignment: WrapAlignment.center, children: [
          for (final e in const ['😂', '❤️', '🔥', '👍', '😍', '😢', '😮', '🎉', '🙏', '👏', '😎', '🤔', '🥳', '💔', '✨', '🌹'])
            TextButton(onPressed: () => Navigator.pop(context, e), child: Text(e, style: const TextStyle(fontSize: 36))),
        ]),
      ),
    );
    if (s != null) await send(kind: 'sticker', body: s);
  }

  Future<void> remove(List<Json> list, {required bool everyone}) async {
    await attempt(context, () async {
      if (everyone) {
        final mine = [for (final m in list) if (m['sender'] == myId) m];
        final paths = [for (final m in mine) if ((m['media_path'] as String).isNotEmpty) m['media_path'] as String];
        if (paths.isNotEmpty) await sb.storage.from('chat').remove(paths);
        await sb.from('messages').delete().inFilter('id', [for (final m in mine) m['id'] as String]);
        put(messages!.where((m) => !mine.any((x) => x['id'] == m['id'])).toList());
      } else {
        await sb.from('message_hides').upsert([for (final m in list) {'user_id': myId, 'message_id': m['id']}],
            onConflict: 'user_id,message_id', ignoreDuplicates: true);
        hidden.addAll([for (final m in list) m['id'] as String]);
        put(messages!.where(keep).toList());
      }
    });
  }

  Map<String, dynamic> reactionsOf(Json m) => m['reactions'] is Map ? Map<String, dynamic>.from(m['reactions'] as Map) : {};

  /// الضغط على نفس التعبير يزيله
  Future<void> react(Json m, String emoji) async {
    if (m['pending'] == true) return;
    final mine = reactionsOf(m);
    final next = mine[myId] == emoji ? '' : emoji;
    next.isEmpty ? mine.remove(myId) : mine[myId] = next;
    put([for (final x in messages!) x['id'] == m['id'] ? {...x, 'reactions': mine} : x]);
    if (!await attempt(context, () => sb.rpc<void>('react', params: {'msg': m['id'], 'emoji': next}))) await catchUp();
  }

  Future<void> failedOptions(Json m) async {
    final again = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.refresh), title: const Text('إعادة الإرسال'), onTap: () => Navigator.pop(context, true)),
          ListTile(leading: const Icon(Icons.delete_outline), title: const Text('حذف'), onTap: () => Navigator.pop(context, false)),
        ]),
      ),
    );
    if (again == null || !mounted) return;
    put(messages!.where((x) => x['id'] != m['id']).toList());
    if (again) await send(kind: m['kind'] as String, body: m['body'] as String, replyId: m['reply_to'] as String?);
  }

  Future<void> report(Json m) async {
    final ok = await attempt(context, () => sb.from('reports').insert({'reporter': myId, 'user_id': m['sender'], 'reason': 'رسالة: ${messagePreview(m)}'.characters.take(200).toString()}));
    if (ok && mounted) toast(context, 'وصل بلاغك');
  }

  Future<void> options(Json m) async {
    if (m['pending'] == true) return;
    final mine = m['sender'] == myId;
    final forwardable = m['once'] != true && m['kind'] != 'call';
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            for (final e in reactionChoices) TextButton(style: TextButton.styleFrom(minimumSize: const Size(44, 44), padding: EdgeInsets.zero), onPressed: () => Navigator.pop(context, e), child: Text(e, style: const TextStyle(fontSize: 26))),
          ]),
          ListTile(leading: const Icon(Icons.reply), title: const Text('رد'), onTap: () => Navigator.pop(context, 'reply')),
          if (forwardable) ListTile(leading: const Icon(Icons.shortcut), title: const Text('إعادة توجيه'), onTap: () => Navigator.pop(context, 'forward')),
          if (m['kind'] == 'text') ListTile(leading: const Icon(Icons.copy), title: const Text('نسخ'), onTap: () => Navigator.pop(context, 'copy')),
          ListTile(leading: const Icon(Icons.checklist), title: const Text('تحديد رسائل'), onTap: () => Navigator.pop(context, 'select')),
          ListTile(leading: const Icon(Icons.visibility_off_outlined), title: const Text('حذف من عندي'), onTap: () => Navigator.pop(context, 'hide')),
          if (mine) ListTile(leading: const Icon(Icons.delete_outline, color: Colors.red), title: const Text('حذف عند الطرفين'), onTap: () => Navigator.pop(context, 'unsend')),
          if (!mine) ListTile(leading: const Icon(Icons.flag_outlined), title: const Text('إبلاغ'), onTap: () => Navigator.pop(context, 'report')),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    if (reactionChoices.contains(choice)) return react(m, choice);
    switch (choice) {
      case 'reply':
        setState(() => replyTo = m);
      case 'report':
        await report(m);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: m['body'] as String));
      case 'select':
        setState(() => selected.add(m['id'] as String));
      case 'forward':
        await showModalBottomSheet<void>(context: context, showDragHandle: true, isScrollControlled: true, builder: (_) => Forward(m));
      default:
        await remove([m], everyone: choice == 'unsend');
    }
  }

  Future<void> openMedia(Json m) async {
    if (m['once'] == true && m['sender'] != myId) {
      if (m['opened_at'] != null) return;
      final ok = await attempt(context, () => sb.rpc<void>('open_once', params: {'msg': m['id']}));
      if (!ok || !mounted) return;
    }
    final kind = m['kind'] == 'image' ? 'image' : 'video';
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
        body: SafeArea(child: Media({'media_path': m['media_path'], 'media_type': kind}, bucket: 'chat', fit: BoxFit.contain)),
      ),
    ));
  }

  Future<void> openShared(String id) => attempt(context, () async {
        final p = await sb.from('posts').select(postColumns).eq('id', id).maybeSingle();
        if (!mounted) return;
        if (p == null) return toast(context, 'لم يعد متاحاً');
        if (p['kind'] == 'story') {
          push(context, StoryViewer([
            [p]
          ]));
          return;
        }
        push(context, Builder(builder: (context) => Scaffold(appBar: AppBar(title: const Text('المنشور')), body: ListView(children: [PostCard(p, onChanged: () => Navigator.pop(context))]))));
      });

  Widget content(Json m, Color ink) {
    final kind = m['kind'] as String;
    final once = m['once'] == true;
    final body = m['body'] as String;
    if (kind == 'sticker') return Text(body, style: const TextStyle(fontSize: 52));
    if (kind == 'image' && !once) {
      return GestureDetector(
        onTap: () => openMedia(m),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: SizedBox(width: 210, height: 260, child: IgnorePointer(child: Media({'media_path': m['media_path'], 'media_type': 'image'}, bucket: 'chat'))),
        ),
      );
    }
    if (kind == 'audio') return VoiceMessage(m['media_path'] as String, color: ink);
    if (kind == 'image' || kind == 'video' || kind == 'post') {
      final opened = once && m['opened_at'] != null;
      return InkWell(
        onTap: () => kind == 'post' ? (m['post_id'] == null ? null : openShared(m['post_id'] as String)) : openMedia(m),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(opened ? Icons.check_circle_outline : Icons.play_circle_outline, color: ink),
          const SizedBox(width: 8),
          Text(once ? (opened ? 'فُتحت' : 'وسائط مؤقتة') : messagePreview(m), style: TextStyle(color: ink)),
        ]),
      );
    }
    final words = Text(kind == 'call' ? '📞 $body' : body, style: TextStyle(color: ink, fontSize: 16));
    // مشاركة حساب
    if (m['post_id'] == null && RegExp(r'^@[a-z0-9_.]{3,20}$').hasMatch(body)) {
      return InkWell(
        onTap: () => openByUsername(context, body.substring(1)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.account_circle_outlined, color: ink),
          const SizedBox(width: 8),
          Text(body, textDirection: TextDirection.ltr, style: TextStyle(color: ink, fontSize: 16, fontWeight: FontWeight.w700, decoration: TextDecoration.underline, decorationColor: ink)),
        ]),
      );
    }
    if (m['post_id'] == null) return words;
    // رد على قصة
    return InkWell(
      onTap: () => openShared(m['post_id'] as String),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('↩ رد على قصة', style: TextStyle(color: ink.withAlpha(170), fontSize: 12)),
        words,
      ]),
    );
  }

  Widget bubble(int i) {
    final m = messages![i];
    final mine = m['sender'] == myId;
    final scheme = Theme.of(context).colorScheme;
    final plain = m['kind'] == 'sticker' || (m['kind'] == 'image' && m['once'] != true);
    final ink = mine && !plain ? Colors.white : scheme.onSurface;
    final id = m['id'] as String;
    // صورة الطرف الآخر بجانب آخر رسالة من مجموعته
    final lastOfGroup = i == 0 || messages![i - 1]['sender'] != m['sender'];
    Json? quoted;
    if (m['reply_to'] != null) {
      for (final x in messages!) {
        if (x['id'] == m['reply_to']) quoted = x;
      }
    }
    final box = Container(
      padding: plain ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * .72),
      decoration: plain
          ? null
          : BoxDecoration(
              color: mine ? null : scheme.surfaceContainerHighest,
              gradient: mine ? LinearGradient(begin: Alignment.topRight, end: Alignment.bottomLeft, colors: [color, Color.lerp(color, Colors.purple, .35)!]) : null,
              borderRadius: BorderRadius.circular(22),
            ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (m['forwarded'] == true) Text('↪ معاد توجيهها', style: TextStyle(color: ink.withAlpha(170), fontSize: 11)),
        if (quoted != null)
          Container(
            margin: const EdgeInsets.only(bottom: 4),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(color: ink.withAlpha(30), borderRadius: BorderRadius.circular(10)),
            child: Text(messagePreview(quoted), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink.withAlpha(200), fontSize: 12)),
          ),
        content(m, ink),
      ]),
    );
    final reactions = reactionsOf(m).values.map((v) => '$v').toList();
    final line = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: m['failed'] == true
          ? () => failedOptions(m)
          : (selected.isEmpty ? null : () => setState(() => selected.contains(id) ? selected.remove(id) : selected.add(id))),
      onDoubleTap: () => react(m, '❤️'),
      onLongPress: () => options(m),
      child: Container(
        color: selected.contains(id) ? color.withAlpha(40) : null,
        padding: EdgeInsets.fromLTRB(8, 1.5, 8, lastOfGroup ? 8 : 1.5),
        child: Row(
          mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (!mine) SizedBox(width: 34, child: lastOfGroup ? Avatar(widget.peer, size: 28, story: false) : null),
            Column(crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Opacity(opacity: m['pending'] == true ? .55 : 1, child: box),
              if (reactions.isNotEmpty)
                GestureDetector(
                  onTap: () => react(m, (reactionsOf(m)[myId] ?? reactions.first) as String),
                  child: Container(
                    margin: const EdgeInsets.only(top: 2),
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(14), border: Border.all(color: scheme.surface, width: 1.5)),
                    child: Text('${reactions.toSet().join()}${reactions.length > 1 ? ' ${reactions.length}' : ''}', style: const TextStyle(fontSize: 14)),
                  ),
                ),
            ]),
          ],
        ),
      ),
    );
    return SwipeRow(
      time: when(m['created_at'] as String),
      onReply: m['pending'] == true ? null : () => setState(() => replyTo = m),
      child: line,
    );
  }

  Widget row(int i) {
    final m = messages![i];
    final day = DateTime.parse(m['created_at'] as String).toLocal();
    final previous = i + 1 < messages!.length ? DateTime.parse(messages![i + 1]['created_at'] as String).toLocal() : null;
    final newDay = previous == null || previous.day != day.day || previous.month != day.month || previous.year != day.year;
    return Column(key: ValueKey(m['id']), children: [
      if (newDay) Padding(padding: const EdgeInsets.all(12), child: Text('${day.day}/${day.month}/${day.year}', style: const TextStyle(fontSize: 12, color: Colors.grey))),
      bubble(i),
      if (m['sender'] == myId && (i == 0 || m['failed'] == true))
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Text(
                m['failed'] == true
                    ? 'لم تُرسل. اضغط عليها للإعادة'
                    : (m['pending'] == true ? 'جارٍ الإرسال…' : (m['read_at'] != null ? 'شوهدت' : 'أُرسلت')),
                style: TextStyle(fontSize: 11, color: m['failed'] == true ? Colors.red : Colors.grey)),
          ),
        ),
    ]);
  }

  Widget composer() {
    final fill = Theme.of(context).colorScheme.surfaceContainerHighest;
    if (recording) {
      return Row(children: [
        IconButton(onPressed: () => finishRecording(false), icon: const Icon(Icons.delete_outline)),
        const Icon(Icons.mic, color: Colors.red),
        const Expanded(child: Padding(padding: EdgeInsets.all(12), child: Text('جارٍ التسجيل… (حتى 3 دقائق)'))),
        IconButton.filled(onPressed: () => finishRecording(true), icon: const Icon(Icons.send_rounded)),
      ]);
    }
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(28)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        IconButton.filled(
            style: IconButton.styleFrom(backgroundColor: color, foregroundColor: Colors.white),
            onPressed: media,
            icon: const Icon(Icons.photo_camera)),
        Expanded(
          child: TextField(
            controller: text,
            minLines: 1,
            maxLines: 5,
            maxLength: 1000,
            textInputAction: TextInputAction.newline,
            decoration: const InputDecoration(hintText: 'مراسلة…', counterText: '', filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 12)),
          ),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: text,
          builder: (_, value, __) => value.text.trim().isEmpty
              ? Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(visualDensity: VisualDensity.compact, onPressed: record, icon: const Icon(Icons.mic_none)),
                  IconButton(visualDensity: VisualDensity.compact, onPressed: attach, icon: const Icon(Icons.image_outlined)),
                  IconButton(visualDensity: VisualDensity.compact, onPressed: stickers, icon: const Icon(Icons.emoji_emotions_outlined)),
                ])
              : TextButton(onPressed: sendText, child: Text('إرسال', style: TextStyle(color: color, fontWeight: FontWeight.w800))),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = messages;
    final chosen = [for (final m in list ?? <Json>[]) if (selected.contains(m['id'])) m];
    return PopScope(
      canPop: selected.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(selected.clear);
      },
      child: Scaffold(
        appBar: selected.isNotEmpty
            ? AppBar(
                leading: IconButton(onPressed: () => setState(selected.clear), icon: const Icon(Icons.close)),
                title: Text('${selected.length}'),
                actions: [
                  IconButton(
                      tooltip: 'حذف من عندي',
                      onPressed: () async {
                        selected.clear();
                        await remove(chosen, everyone: false);
                      },
                      icon: const Icon(Icons.visibility_off_outlined)),
                  if (chosen.every((m) => m['sender'] == myId))
                    IconButton(
                        tooltip: 'حذف عند الطرفين',
                        onPressed: () async {
                          if (!await confirm(context, 'حذف ${chosen.length} رسالة عند الطرفين؟', 'حذف') || !mounted) return;
                          selected.clear();
                          await remove(chosen, everyone: true);
                        },
                        icon: const Icon(Icons.delete_outline, color: Colors.red)),
                ],
              )
            : AppBar(
                titleSpacing: 0,
                title: InkWell(
                  onTap: () async {
                    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ChatInfo(widget.peer)));
                    chatCache.remove(peerId);
                    await loadColor();
                    await load();
                  },
                  child: Row(children: [
                    Avatar(widget.peer, size: 34),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                        Text(widget.peer['username'] as String, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                        ValueListenableBuilder<bool>(
                          valueListenable: typing,
                          builder: (_, on, __) => on
                              ? Text('يكتب…', style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w600))
                              : (activity == null ? const SizedBox.shrink() : Text(activity!, style: const TextStyle(fontSize: 12, color: Colors.grey))),
                        ),
                      ]),
                    ),
                  ]),
                ),
                actions: [
                  IconButton(tooltip: 'مكالمة صوتية', onPressed: () => calls.start(widget.peer, video: false), icon: const Icon(Icons.call_outlined)),
                  IconButton(tooltip: 'مكالمة فيديو', onPressed: () => calls.start(widget.peer, video: true), icon: const Icon(Icons.videocam_outlined)),
                ],
              ),
        body: SafeArea(
          child: Column(children: [
            Expanded(
              child: list == null
                  ? (loadFailed ? Waiting(failed: true, retry: load) : const Center(child: CircularProgressIndicator()))
                  : ListView.builder(
                      controller: scroll,
                      reverse: true,
                      itemCount: list.length,
                      findChildIndexCallback: (key) {
                        final i = list.indexWhere((m) => m['id'] == (key as ValueKey).value);
                        return i < 0 ? null : i;
                      },
                      itemBuilder: (_, i) => row(i)),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: typing,
              builder: (context, on, _) => !on
                  ? const SizedBox.shrink()
                  : Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Container(
                        margin: const EdgeInsets.fromLTRB(42, 2, 42, 4),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                        decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(18)),
                        child: const Text('يكتب…'),
                      ),
                    ),
            ),
            if (request)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Column(children: [
                  const Text('هذا طلب مراسلة. لن يعرف أنك قرأته حتى ترد.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: Colors.grey)),
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    TextButton(
                        onPressed: () async {
                          if (!await confirm(context, 'حظر ${widget.peer['username']}؟', 'حظر') || !context.mounted) return;
                          if (await attempt(context, () => sb.from('blocks').insert({'blocker': myId, 'blocked': peerId})) && context.mounted) Navigator.pop(context);
                        },
                        child: const Text('حظر', style: TextStyle(color: Colors.red))),
                    TextButton(
                        onPressed: () async {
                          final ok = await attempt(context, () => sb.from('chat_prefs').upsert({'user_id': myId, 'other_id': peerId, 'cleared_at': DateTime.now().toUtc().toIso8601String()}, onConflict: 'user_id,other_id'));
                          chatCache.remove(peerId);
                          if (ok && context.mounted) Navigator.pop(context);
                        },
                        child: const Text('حذف الطلب')),
                  ]),
                ]),
              ),
            if (sending) const LinearProgressIndicator(minHeight: 2),
            if (replyTo != null)
              ListTile(
                dense: true,
                leading: Icon(Icons.reply, color: color),
                title: Text(replyTo!['sender'] == myId ? 'الرد على نفسك' : 'الرد على ${widget.peer['username']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(messagePreview(replyTo!), maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: IconButton(onPressed: () => setState(() => replyTo = null), icon: const Icon(Icons.close)),
              ),
            Padding(padding: const EdgeInsets.fromLTRB(8, 4, 8, 8), child: composer()),
          ]),
        ),
      ),
    );
  }
}

class Forward extends StatefulWidget {
  const Forward(this.message, {super.key});
  final Json message;

  @override
  State<Forward> createState() => _ForwardState();
}

class _ForwardState extends State<Forward> {
  late final people = followedProfiles();
  final sent = <String>{};

  /// الملف يُنسخ إلى مجلدي حتى لا يختفي لو حذفه صاحبه
  Future<void> send(String to) => attempt(context, () async {
        final m = widget.message;
        var path = m['media_path'] as String;
        if (path.isNotEmpty) {
          final copy = '$myId/${newId()}.${path.split('.').last}';
          await sb.storage.from('chat').copy(path, copy);
          path = copy;
        }
        await sendMessage(to, kind: m['kind'] as String, body: m['body'] as String, postId: m['post_id'] as String?, mediaPath: path, forwarded: true);
        if (mounted) setState(() => sent.add(to));
      });

  @override
  Widget build(BuildContext context) => SizedBox(
        height: MediaQuery.of(context).size.height * .55,
        child: FutureBuilder<List<Json>>(
          future: people,
          builder: (context, s) {
            if (!s.hasData) return const Center(child: CircularProgressIndicator());
            if (s.data!.isEmpty) return const Center(child: Text('تابع أشخاصاً لتوجّه إليهم'));
            return ListView(children: [
              for (final p in s.data!)
                ListTile(
                  leading: Avatar(p, story: false),
                  title: Text(p['username'] as String),
                  trailing: FilledButton(onPressed: sent.contains(p['id']) ? null : () => send(p['id'] as String), child: Text(sent.contains(p['id']) ? 'أُرسل' : 'إرسال')),
                ),
            ]);
          },
        ),
      );
}

/// إعدادات المحادثة
class ChatInfo extends StatefulWidget {
  const ChatInfo(this.peer, {super.key});
  final Json peer;

  @override
  State<ChatInfo> createState() => _ChatInfoState();
}

class _ChatInfoState extends State<ChatInfo> {
  bool silent = false;
  int color = 0;
  List<Json> shared = [], found = [];

  String get peerId => widget.peer['id'] as String;
  String get pair => 'and(sender.eq.$myId,recipient.eq.$peerId),and(sender.eq.$peerId,recipient.eq.$myId)';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() => attempt(context, () async {
        final saved = (await SharedPreferences.getInstance()).getInt('chat_color_$peerId');
        final pref = await sb.from('chat_prefs').select().eq('user_id', myId).eq('other_id', peerId).maybeSingle();
        final images = await sb.from('messages').select().or(pair).eq('kind', 'image').eq('once', false).order('created_at', ascending: false).limit(30);
        if (!mounted) return;
        setState(() {
          color = saved ?? 0;
          silent = pref?['muted'] == true;
          shared = images;
        });
      });

  Future<void> search(String q) async {
    final clean = q.replaceAll(RegExp(r'[%_\\]'), '').trim();
    if (clean.length < 2) return setState(() => found = []);
    await attempt(context, () async {
      final rows = await sb.from('messages').select().or(pair).eq('kind', 'text').ilike('body', '%$clean%').order('created_at', ascending: false).limit(30);
      if (mounted) setState(() => found = rows);
    });
  }

  Future<void> pref(Json patch) => attempt(context, () => sb.from('chat_prefs').upsert({'user_id': myId, 'other_id': peerId, ...patch}, onConflict: 'user_id,other_id'));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('إعدادات المحادثة')),
        body: ListView(children: [
          const SizedBox(height: 8),
          Center(child: Avatar(widget.peer, size: 90)),
          Center(child: Padding(padding: const EdgeInsets.all(8), child: Text(widget.peer['username'] as String, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)))),
          Center(child: OutlinedButton(onPressed: () => openProfile(context, peerId), child: const Text('الملف الشخصي'))),
          if (schema3)
            SwitchListTile(
                secondary: const Icon(Icons.notifications_off_outlined),
                title: const Text('كتم المحادثة'),
                value: silent,
                onChanged: (v) async {
                  setState(() => silent = v);
                  await pref({'muted': v});
                }),
          ListTile(
            leading: const Icon(Icons.palette_outlined),
            title: const Text('لون المحادثة'),
            subtitle: Wrap(spacing: 10, children: [
              for (var i = 0; i < chatColors.length; i++)
                GestureDetector(
                  onTap: () async {
                    setState(() => color = i);
                    await (await SharedPreferences.getInstance()).setInt('chat_color_$peerId', i);
                  },
                  child: CircleAvatar(radius: 14, backgroundColor: chatColors[i], child: color == i ? const Icon(Icons.check, size: 16, color: Colors.white) : null),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(onSubmitted: search, textInputAction: TextInputAction.search, decoration: const InputDecoration(hintText: 'بحث في المحادثة', prefixIcon: Icon(Icons.search))),
          ),
          for (final m in found) ListTile(title: Text(m['body'] as String), subtitle: Text(when(m['created_at'] as String))),
          if (shared.isNotEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('الصور المشتركة', style: TextStyle(fontWeight: FontWeight.w800))),
          if (shared.isNotEmpty)
            GridView.count(crossAxisCount: 3, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), mainAxisSpacing: 2, crossAxisSpacing: 2, children: [
              for (final m in shared) Media({'media_path': m['media_path'], 'media_type': 'image'}, key: ValueKey(m['id']), bucket: 'chat'),
            ]),
          const Divider(),
          ListTile(
              leading: const Icon(Icons.delete_sweep_outlined),
              title: const Text('مسح المحادثة من عندي'),
              onTap: () async {
                if (!await confirm(context, 'تُمسح المحادثة من عندك فقط.', 'مسح') || !mounted) return;
                await pref({'cleared_at': DateTime.now().toUtc().toIso8601String()});
                chatCache.remove(peerId);
                if (context.mounted) Navigator.pop(context);
              }),
          ListTile(
              leading: const Icon(Icons.flag_outlined),
              title: const Text('إبلاغ'),
              onTap: () async {
                final ok = await attempt(context, () => sb.from('reports').insert({'reporter': myId, 'user_id': peerId, 'reason': 'spam'}));
                if (ok && context.mounted) toast(context, 'وصل بلاغك');
              }),
          ListTile(
              leading: const Icon(Icons.block, color: Colors.red),
              title: const Text('حظر'),
              onTap: () async {
                if (!await confirm(context, 'لن يرى أي منكما الآخر.', 'حظر') || !context.mounted) return;
                final ok = await attempt(context, () => sb.from('blocks').insert({'blocker': myId, 'blocked': peerId}));
                if (ok && context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
              }),
        ]),
      );
}

class SharePost extends StatefulWidget {
  const SharePost(this.post, {super.key});
  final Json post;

  @override
  State<SharePost> createState() => _SharePostState();
}

class _SharePostState extends State<SharePost> {
  late final people = followedProfiles();
  final sent = <String>{};

  @override
  Widget build(BuildContext context) => SizedBox(
        height: MediaQuery.of(context).size.height * .55,
        child: FutureBuilder<List<Json>>(
          future: people,
          builder: (context, s) {
            if (!s.hasData) return const Center(child: CircularProgressIndicator());
            if (s.data!.isEmpty) return const Center(child: Text('تابع أشخاصاً لتشارك معهم'));
            return ListView(children: [
              for (final p in s.data!)
                ListTile(
                  leading: Avatar(p),
                  title: Text(p['username'] as String),
                  trailing: FilledButton(
                    onPressed: sent.contains(p['id'])
                        ? null
                        : () async {
                            final ok = await attempt(context, () => sendMessage(p['id'] as String, kind: 'post', postId: widget.post['id'] as String));
                            if (ok && mounted) setState(() => sent.add(p['id'] as String));
                          },
                    child: Text(sent.contains(p['id']) ? 'أُرسل' : 'إرسال'),
                  ),
                ),
            ]);
          },
        ),
      );
}
