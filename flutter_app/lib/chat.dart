import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'call.dart';
import 'data.dart';
import 'media.dart';
import 'social.dart';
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

class Inbox extends StatefulWidget {
  const Inbox({super.key});

  @override
  State<Inbox> createState() => _InboxState();
}

class _InboxState extends State<Inbox> {
  List<({Json peer, Json last, int unread, bool pinned, bool archived})>? chats;
  bool archived = false;
  late final List<RealtimeChannel> channels;

  @override
  void initState() {
    super.initState();
    channels = [watch('messages', 'recipient', load), watch('messages', 'sender', load)];
    load();
  }

  @override
  void dispose() {
    for (final c in channels) {
      sb.removeChannel(c);
    }
    super.dispose();
  }

  Future<void> load() async {
    if (!mounted) return;
    await attempt(context, () async {
      final rows = await sb.from('messages').select().or('sender.eq.$myId,recipient.eq.$myId').order('created_at', ascending: false).limit(400);
      final prefs = await sb.from('chat_prefs').select().eq('user_id', myId);
      final hides = await sb.from('message_hides').select('message_id').eq('user_id', myId);
      final hidden = {for (final h in hides) h['message_id']};
      final pref = {for (final p in prefs) p['other_id']: p};
      final last = <String, Json>{};
      final unread = <String, int>{};
      for (final m in rows) {
        final other = (m['sender'] == myId ? m['recipient'] : m['sender']) as String;
        final cleared = pref[other]?['cleared_at'] as String?;
        if (hidden.contains(m['id'])) continue;
        if (cleared != null && !DateTime.parse(m['created_at'] as String).isAfter(DateTime.parse(cleared))) continue;
        last.putIfAbsent(other, () => m);
        if (m['recipient'] == myId && m['read_at'] == null) unread[other] = (unread[other] ?? 0) + 1;
      }
      final people = last.isEmpty ? <Json>[] : await sb.from('profiles').select().inFilter('id', last.keys.toList());
      final list = [
        for (final p in people)
          (peer: p, last: last[p['id']]!, unread: unread[p['id']] ?? 0, pinned: pref[p['id']]?['pinned'] == true, archived: pref[p['id']]?['archived'] == true),
      ]..sort((a, b) => a.pinned != b.pinned
          ? (a.pinned ? -1 : 1)
          : (b.last['created_at'] as String).compareTo(a.last['created_at'] as String));
      if (mounted) setState(() => chats = list);
    });
  }

  Future<void> start() async {
    final peer = await showModalBottomSheet<Json>(
      context: context,
      showDragHandle: true,
      builder: (_) => FutureBuilder<List<Json>>(
        future: followedProfiles(),
        builder: (context, s) {
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          if (s.data!.isEmpty) return const Center(child: Text('تابع أشخاصاً لتراسلهم، أو افتح ملف أي شخص واضغط "رسالة"'));
          return ListView(children: [
            for (final p in s.data!)
              ListTile(leading: Avatar(p), title: Text(p['username'] as String), onTap: () => Navigator.pop(context, p)),
          ]);
        },
      ),
    );
    if (peer != null && mounted) openChat(context, peer);
  }

  Future<void> options(Json peer, bool pinned, bool isArchived) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.push_pin_outlined), title: Text(pinned ? 'إلغاء التثبيت' : 'تثبيت'), onTap: () => Navigator.pop(context, 'pin')),
          ListTile(leading: const Icon(Icons.archive_outlined), title: Text(isArchived ? 'إلغاء الأرشفة' : 'أرشفة'), onTap: () => Navigator.pop(context, 'archive')),
          ListTile(leading: const Icon(Icons.delete_outline), title: const Text('مسح المحادثة من عندي'), onTap: () => Navigator.pop(context, 'clear')),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    await attempt(context, () => sb.from('chat_prefs').upsert({
          'user_id': myId,
          'other_id': peer['id'],
          if (choice == 'pin') 'pinned': !pinned,
          if (choice == 'archive') 'archived': !isArchived,
          if (choice == 'clear') 'cleared_at': DateTime.now().toUtc().toIso8601String(),
        }, onConflict: 'user_id,other_id'));
    await load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(archived ? 'المؤرشفة' : 'الرسائل'), actions: [
          IconButton(onPressed: () => setState(() => archived = !archived), icon: Icon(archived ? Icons.inbox : Icons.archive_outlined)),
        ]),
        floatingActionButton: FloatingActionButton(onPressed: start, child: const Icon(Icons.edit_outlined)),
        body: chats == null
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: load,
                child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
                  if (!archived) const Notes(),
                  if (!chats!.any((c) => c.archived == archived)) const Padding(padding: EdgeInsets.all(48), child: Text('لا توجد رسائل بعد', textAlign: TextAlign.center)),
                  for (final c in chats!.where((c) => c.archived == archived))
                    ListTile(
                      leading: Avatar(c.peer, size: 52),
                      title: Text(c.peer['username'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text(messagePreview(c.last),
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: c.unread > 0 ? FontWeight.w800 : null)),
                      trailing: c.unread > 0 ? Badge(label: Text('${c.unread}')) : (c.pinned ? const Icon(Icons.push_pin, size: 16) : null),
                      onTap: () async {
                        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ChatScreen(c.peer)));
                        await load();
                      },
                      onLongPress: () => options(c.peer, c.pinned, c.archived),
                    ),
                ]),
              ),
      );
}

class ChatScreen extends StatefulWidget {
  const ChatScreen(this.peer, {super.key});
  final Json peer;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final text = TextEditingController();
  List<Json>? messages;
  Json? replyTo;
  bool sending = false, recording = false;
  late final List<RealtimeChannel> channels;

  String get peerId => widget.peer['id'] as String;

  @override
  void initState() {
    super.initState();
    channels = [watch('messages', 'recipient', load), watch('messages', 'sender', load)];
    load();
  }

  @override
  void dispose() {
    for (final c in channels) {
      sb.removeChannel(c);
    }
    text.dispose();
    if (recording) stopVoice();
    super.dispose();
  }

  Future<void> load() async {
    if (!mounted) return;
    await attempt(context, () async {
      final rows = await sb
          .from('messages')
          .select()
          .or('and(sender.eq.$myId,recipient.eq.$peerId),and(sender.eq.$peerId,recipient.eq.$myId)')
          .order('created_at', ascending: false)
          .limit(200);
      final hides = await sb.from('message_hides').select('message_id').eq('user_id', myId);
      final pref = await sb.from('chat_prefs').select().eq('user_id', myId).eq('other_id', peerId).maybeSingle();
      final hidden = {for (final h in hides) h['message_id']};
      final cleared = pref?['cleared_at'] == null ? null : DateTime.parse(pref!['cleared_at'] as String);
      final list = [
        for (final m in rows)
          if (!hidden.contains(m['id']) && (cleared == null || DateTime.parse(m['created_at'] as String).isAfter(cleared))) m,
      ];
      if (!mounted) return;
      setState(() => messages = list);
      if (list.any((m) => m['recipient'] == myId && m['read_at'] == null)) {
        await sb.rpc<void>('mark_read', params: {'other': peerId});
      }
    });
  }

  Future<bool> send({String kind = 'text', String body = '', File? file, bool once = false}) async {
    setState(() => sending = true);
    final ok = await attempt(context, () => sendMessage(peerId, kind: kind, body: body, file: file, replyTo: replyTo?['id'] as String?, once: once));
    if (!mounted) return ok;
    setState(() {
      sending = false;
      if (ok) replyTo = null;
    });
    if (ok) await load();
    return ok;
  }

  Future<void> sendText() async {
    final body = text.text.trim();
    if (body.isEmpty || sending) return;
    text.clear();
    if (!await send(body: body) && mounted) text.text = body;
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

  Future<void> finishRecording(bool keep) async {
    setState(() => recording = false);
    final path = await stopVoice();
    if (!keep || path == null || !mounted) return;
    await send(kind: 'audio', file: File(path));
  }

  Future<void> attach() async {
    final choice = await showModalBottomSheet<(ImageSource, bool, bool)>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final o in const [
            ('التقاط صورة', Icons.photo_camera, (ImageSource.camera, false, false)),
            ('صورة من المعرض', Icons.image, (ImageSource.gallery, false, false)),
            ('فيديو من المعرض', Icons.video_library, (ImageSource.gallery, true, false)),
            ('صورة مؤقتة (تُفتح مرة واحدة)', Icons.timer_outlined, (ImageSource.camera, false, true)),
          ])
            ListTile(leading: Icon(o.$2), title: Text(o.$1), onTap: () => Navigator.pop(context, o.$3)),
        ]),
      ),
    );
    if (choice == null) return;
    final picker = ImagePicker();
    final file = choice.$2
        ? await picker.pickVideo(source: choice.$1, maxDuration: const Duration(seconds: 60))
        : await picker.pickImage(source: choice.$1, maxWidth: 1440, maxHeight: 1920, imageQuality: 85);
    if (file == null || !mounted) return;
    if (await File(file.path).length() > 25 * 1024 * 1024) {
      if (mounted) toast(context, 'الملف أكبر من 25 ميغابايت');
      return;
    }
    await send(kind: choice.$2 ? 'video' : 'image', file: File(file.path), once: choice.$3);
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

  Future<void> options(Json m) async {
    final mine = m['sender'] == myId;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.reply), title: const Text('رد'), onTap: () => Navigator.pop(context, 'reply')),
          if (m['kind'] == 'text') ListTile(leading: const Icon(Icons.copy), title: const Text('نسخ'), onTap: () => Navigator.pop(context, 'copy')),
          ListTile(leading: const Icon(Icons.visibility_off_outlined), title: const Text('حذف من عندي'), onTap: () => Navigator.pop(context, 'hide')),
          if (mine) ListTile(leading: const Icon(Icons.delete_outline, color: Colors.red), title: const Text('حذف عند الطرفين'), onTap: () => Navigator.pop(context, 'unsend')),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'reply') return setState(() => replyTo = m);
    if (choice == 'copy') return Clipboard.setData(ClipboardData(text: m['body'] as String));
    await attempt(context, () async {
      if (choice == 'hide') {
        await sb.from('message_hides').upsert({'user_id': myId, 'message_id': m['id']}, onConflict: 'user_id,message_id', ignoreDuplicates: true);
      } else {
        final path = m['media_path'] as String;
        if (path.isNotEmpty) await sb.storage.from('chat').remove([path]);
        await sb.from('messages').delete().eq('id', m['id'] as String);
      }
    });
    await load();
  }

  /// صورة أو فيديو بملء الشاشة. المؤقتة تُعلَّم مفتوحة أولاً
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
    await load();
  }

  Future<void> openShared(String id) => attempt(context, () async {
        final p = await sb.from('posts').select(postColumns).eq('id', id).maybeSingle();
        if (!mounted) return;
        if (p == null) return toast(context, 'المنشور غير متاح');
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (context) => Scaffold(
            appBar: AppBar(title: const Text('المنشور')),
            body: ListView(children: [PostCard(p, onChanged: () => Navigator.pop(context))]),
          ),
        ));
      });

  Widget content(Json m, Color color) {
    final kind = m['kind'] as String;
    final once = m['once'] == true;
    final body = m['body'] as String;
    if (kind == 'sticker') return Text(body, style: const TextStyle(fontSize: 52));
    if (kind == 'image' && !once) {
      return GestureDetector(
        onTap: () => openMedia(m),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(width: 200, height: 250, child: IgnorePointer(child: Media({'media_path': m['media_path'], 'media_type': 'image'}, bucket: 'chat'))),
        ),
      );
    }
    if (kind == 'audio') return VoiceMessage(m['media_path'] as String, color: color);
    if (kind == 'image' || kind == 'video' || kind == 'post') {
      final opened = once && m['opened_at'] != null;
      return InkWell(
        onTap: () => kind == 'post' ? (m['post_id'] == null ? null : openShared(m['post_id'] as String)) : openMedia(m),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(opened ? Icons.check_circle_outline : Icons.play_circle_outline, color: color),
          const SizedBox(width: 8),
          Text(once ? (opened ? 'فُتحت' : 'وسائط مؤقتة') : messagePreview(m), style: TextStyle(color: color)),
        ]),
      );
    }
    return Text(kind == 'call' ? '📞 $body' : body, style: TextStyle(color: color, fontSize: 16));
  }

  Widget bubble(Json m) {
    final mine = m['sender'] == myId;
    final scheme = Theme.of(context).colorScheme;
    final plain = m['kind'] == 'sticker' || (m['kind'] == 'image' && m['once'] != true);
    final color = mine && !plain ? Colors.white : scheme.onSurface;
    Json? quoted;
    if (m['reply_to'] != null) {
      for (final x in messages!) {
        if (x['id'] == m['reply_to']) quoted = x;
      }
    }
    return Align(
      alignment: mine ? AlignmentDirectional.centerStart : AlignmentDirectional.centerEnd,
      child: GestureDetector(
        onLongPress: () => options(m),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          padding: plain ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * .76),
          decoration: plain ? null : BoxDecoration(color: mine ? const Color(0xFF0A5BFF) : scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(20)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            if (quoted != null)
              Text('↩ ${messagePreview(quoted)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: color.withAlpha(170), fontSize: 12)),
            content(m, color),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = messages;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: InkWell(
          onTap: () => openProfile(context, peerId),
          child: Row(children: [
            Avatar(widget.peer, size: 34),
            const SizedBox(width: 10),
            Flexible(child: Text(widget.peer['username'] as String, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17))),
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
                ? const Center(child: CircularProgressIndicator())
                : ListView.builder(
                    reverse: true,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: list.length,
                    itemBuilder: (_, i) => Column(children: [
                      bubble(list[i]),
                      if (i == 0 && list[i]['sender'] == myId && list[i]['read_at'] != null)
                        const Align(alignment: AlignmentDirectional.centerStart, child: Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: Text('شوهدت', style: TextStyle(fontSize: 11)))),
                    ]),
                  ),
          ),
          if (sending) const LinearProgressIndicator(minHeight: 2),
          if (replyTo != null)
            ListTile(
              dense: true,
              leading: const Icon(Icons.reply),
              title: Text(messagePreview(replyTo!), maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: IconButton(onPressed: () => setState(() => replyTo = null), icon: const Icon(Icons.close)),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
            child: recording
                ? Row(children: [
                    IconButton(onPressed: () => finishRecording(false), icon: const Icon(Icons.delete_outline)),
                    const Icon(Icons.mic, color: Colors.red),
                    const Expanded(child: Padding(padding: EdgeInsets.all(12), child: Text('جارٍ التسجيل… (حتى 3 دقائق)'))),
                    IconButton.filled(onPressed: () => finishRecording(true), icon: const Icon(Icons.send_rounded)),
                  ])
                : Row(children: [
              IconButton(onPressed: sending ? null : attach, icon: const Icon(Icons.add_photo_alternate_outlined)),
              IconButton(onPressed: sending ? null : stickers, icon: const Icon(Icons.emoji_emotions_outlined)),
              Expanded(
                child: TextField(
                  controller: text,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: 1000,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => sendText(),
                  decoration: InputDecoration(
                    hintText: 'اكتب رسالة',
                    counterText: '',
                    filled: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(26), borderSide: BorderSide.none),
                  ),
                ),
              ),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: text,
                builder: (_, value, __) => value.text.trim().isEmpty
                    ? IconButton(tooltip: 'رسالة صوتية', onPressed: sending ? null : record, icon: const Icon(Icons.mic_none, color: Color(0xFF0A5BFF)))
                    : IconButton(onPressed: sendText, icon: const Icon(Icons.send_rounded, color: Color(0xFF0A5BFF))),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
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
