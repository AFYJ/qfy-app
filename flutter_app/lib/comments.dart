import 'package:flutter/material.dart';
import 'data.dart';
import 'ui.dart';
import 'widgets.dart';

/// التعليقات والردود، مع إدارتها لصاحب المنشور
class Comments extends StatefulWidget {
  const Comments(this.post, {super.key});
  final Json post;

  @override
  State<Comments> createState() => _CommentsState();
}

class _CommentsState extends State<Comments> {
  final body = TextEditingController();
  final open = <String>{}, liked = <String>{};
  int want = 20;
  bool more = false;
  List<Json>? list;
  Json? replyTo;
  bool showHidden = false, sending = false;

  bool get owner => widget.post['author'] == myId;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    body.dispose();
    super.dispose();
  }

  static const columns = '*, profile:profiles!comments_author_fkey(*)';

  /// المثبتة ثم الأحدث، على دفعات، ومعها ردودها
  Future<void> load() async {
    try {
      final top = await sb
          .from('comments')
          .select(columns)
          .eq('post_id', widget.post['id'])
          .isFilter('parent', null)
          .order('pinned', ascending: false)
          .order('created_at', ascending: false)
          .limit(want);
      final ids = [for (final c in top) c['id'] as String];
      final replies = ids.isEmpty ? <Json>[] : await sb.from('comments').select(columns).inFilter('parent', ids).order('created_at', ascending: true);
      // من حظرني لا يظهر ملفه، فلا نعرض تعليقه
      final all = [for (final c in [...top, ...replies]) if (c['profile'] != null) c];
      final mine = all.isEmpty
          ? <Json>[]
          : await sb.from('comment_likes').select('comment_id').eq('user_id', myId).inFilter('comment_id', [for (final c in all) c['id'] as String]);
      if (!mounted) return;
      setState(() {
        list = all;
        more = top.length == want;
        liked
          ..clear()
          ..addAll([for (final r in mine) r['comment_id'] as String]);
      });
    } catch (e) {
      if (mounted) {
        setState(() => list ??= []);
        toast(context, errorText(e));
      }
    }
  }

  final liking = <String>{};

  Future<void> like(Json c) async {
    final id = c['id'] as String;
    if (!liking.add(id)) return;
    final on = !liked.contains(id);
    void show(bool v) => setState(() {
          v ? liked.add(id) : liked.remove(id);
          c['like_count'] = ((c['like_count'] as int?) ?? 0) + (v ? 1 : -1);
        });
    show(on);
    final row = <String, Object>{'comment_id': id, 'user_id': myId};
    final ok = await attempt(context, () => on ? sb.from('comment_likes').insert(row) : sb.from('comment_likes').delete().match(row));
    if (!ok && mounted) show(!on);
    liking.remove(id);
  }

  Future<void> send() async {
    final text = body.text.trim();
    if (text.isEmpty || sending) return;
    sending = true;
    // الردود مستوى واحد تحت التعليق الأصلي
    final parent = replyTo?['parent'] ?? replyTo?['id'];
    final ok = await attempt(context, () => sb.from('comments').insert({'post_id': widget.post['id'], 'author': myId, 'body': text, if (parent != null) 'parent': parent}));
    sending = false;
    if (ok) widget.post['comment_count'] = (widget.post['comment_count'] as int) + 1;
    if (ok && mounted) {
      body.clear();
      if (parent != null) open.add(parent as String);
      replyTo = null;
      await load();
    }
  }

  Future<void> options(Json c) async {
    final mine = c['author'] == myId;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        Widget item(String v, String title, IconData icon) => ListTile(leading: Icon(icon), title: Text(title), onTap: () => Navigator.pop(context, v));
        return SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (owner && c['parent'] == null) item('pin', c['pinned'] == true ? 'إلغاء التثبيت' : 'تثبيت', Icons.push_pin_outlined),
            if (owner && !mine) item('hide', c['hidden'] == true ? 'إظهار التعليق' : 'إخفاء التعليق', Icons.visibility_off_outlined),
            if (owner && !mine) item('restrict', 'تقييد هذا الحساب من التعليق', Icons.block),
            if (owner || mine) item('delete', 'حذف', Icons.delete_outline),
            if (!mine) item('report', 'إبلاغ', Icons.flag_outlined),
          ]),
        );
      },
    );
    if (choice == null || !mounted) return;
    Future<void> moderate(bool hide, bool pin) => sb.rpc<void>('moderate_comment', params: {'cid': c['id'], 'hide': hide, 'pin': pin});
    final ok = await attempt(context, () async {
      switch (choice) {
        case 'pin':
          await moderate(false, c['pinned'] != true);
        case 'hide':
          await moderate(c['hidden'] != true, false);
        case 'restrict':
          await sb.from('comment_restricted').upsert({'owner': myId, 'user_id': c['author']});
          await moderate(true, false);
        case 'delete':
          await sb.from('comments').delete().eq('id', c['id'] as String);
          final gone = 1 + (list ?? <Json>[]).where((r) => r['parent'] == c['id']).length;
          final left = (widget.post['comment_count'] as int) - gone;
          widget.post['comment_count'] = left < 0 ? 0 : left;
        case 'report':
          await sb.from('reports').insert({'reporter': myId, 'post_id': widget.post['id'], 'reason': 'تعليق: ${c['body']}'.characters.take(200).toString()});
      }
    });
    if (!ok || !mounted) return;
    if (choice == 'report') toast(context, 'وصل بلاغك');
    if (choice == 'restrict') toast(context, 'تعليقاته القادمة لن يراها غيرك وغيره');
    await load();
  }

  Widget tile(Json c, {bool reply = false}) {
    final who = c['profile'] as Json;
    return ListTile(
      contentPadding: EdgeInsetsDirectional.only(start: reply ? 56 : 16, end: 8),
      leading: Avatar(who, size: reply ? 26 : 34),
      title: Row(children: [
        Flexible(child: Text(who['username'] as String, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis)),
        if (c['pinned'] == true) const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Icon(Icons.push_pin, size: 13)),
        if (c['hidden'] == true) const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Text('مخفي', style: TextStyle(fontSize: 11, color: Colors.grey))),
      ]),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        RichCaption(c['body'] as String, lines: 8, style: TextStyle(color: c['hidden'] == true ? Colors.grey : null)),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(children: [
            Text(timeAgo(c['created_at'] as String), style: const TextStyle(fontSize: 12, color: Colors.grey)),
            if (((c['like_count'] as int?) ?? 0) > 0) Text('  ·  ${c['like_count']} إعجاب', style: const TextStyle(fontSize: 12, color: Colors.grey)),
            const SizedBox(width: 14),
            InkWell(onTap: () => setState(() => replyTo = c), child: const Text('رد', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.grey))),
          ]),
        ),
      ]),
      trailing: IconButton(
        tooltip: 'إعجاب',
        onPressed: () => like(c),
        icon: Icon(liked.contains(c['id']) ? Icons.favorite : Icons.favorite_border, size: 18, color: liked.contains(c['id']) ? const Color(0xFFFF2D55) : null),
      ),
      onLongPress: () => options(c),
    );
  }

  List<Widget> rows() {
    final all = list!;
    final visible = [for (final c in all) if (c['hidden'] != true || showHidden || c['author'] == myId) c];
    final top = [for (final c in visible) if (c['parent'] == null) c];
    top.sort((a, b) => (b['pinned'] == true ? 1 : 0) - (a['pinned'] == true ? 1 : 0));
    final out = <Widget>[];
    for (final c in top) {
      final id = c['id'] as String;
      final replies = [for (final r in visible) if (r['parent'] == id) r];
      out.add(tile(c));
      if (replies.isNotEmpty) {
        out.add(Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: () => setState(() => open.contains(id) ? open.remove(id) : open.add(id)),
            child: Padding(padding: const EdgeInsetsDirectional.only(start: 48), child: Text(open.contains(id) ? 'إخفاء الردود' : 'عرض الردود (${replies.length})', style: const TextStyle(fontSize: 12))),
          ),
        ));
        if (open.contains(id)) out.addAll([for (final r in replies) tile(r, reply: true)]);
      }
    }
    if (more) {
      out.add(TextButton(
          onPressed: () {
            want += 20;
            load();
          },
          child: const Text('عرض المزيد من التعليقات')));
    }
    final hidden = all.where((c) => c['hidden'] == true && c['author'] != myId).length;
    if (owner && hidden > 0) {
      out.add(TextButton(onPressed: () => setState(() => showHidden = !showHidden), child: Text(showHidden ? 'إخفاء المحجوبة' : 'مراجعة التعليقات المخفية ($hidden)')));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SizedBox(
          height: MediaQuery.of(context).size.height * .7,
          child: Column(children: [
            Expanded(
              child: list == null
                  ? const Center(child: CircularProgressIndicator())
                  : list!.isEmpty
                      ? const Empty(Icons.mode_comment_outlined, 'لا توجد تعليقات', hint: 'كن أول من يعلّق')
                      : ListView(children: rows()),
            ),
            if (replyTo != null)
              ListTile(
                dense: true,
                title: Text('رد على ${(replyTo!['profile'] as Json)['username']}'),
                trailing: IconButton(onPressed: () => setState(() => replyTo = null), icon: const Icon(Icons.close)),
              ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(children: [
                Expanded(child: TextField(controller: body, maxLength: 500, decoration: const InputDecoration(hintText: 'أضف تعليقاً', counterText: ''))),
                IconButton(onPressed: send, icon: const Icon(Icons.send)),
              ]),
            ),
          ]),
        ),
      );
}
