import 'package:flutter/material.dart';
import 'data.dart';
import 'drafts.dart';
import 'studio.dart';
import 'media.dart';

const audiences = [('everyone', 'الجميع'), ('followers', 'المتابعون'), ('close', 'المقرّبون'), ('me', 'أنا فقط')];
const defaultPrefs = <String, dynamic>{'audience': 'everyone', 'comments': true, 'share': true, 'repost': true, 'hide_likes': false, 'list_id': null, 'quality': 'standard'};
const qualities = [('saver', 'توفير البيانات'), ('standard', 'قياسية'), ('high', 'عالية')];

Future<Json> loadPrefs() async {
  try {
    final row = await sb.from('publish_prefs').select('data').eq('user_id', myId).maybeSingle();
    final prefs = <String, dynamic>{...defaultPrefs, if (row != null) ...(row['data'] as Map).cast<String, dynamic>()};
    if (prefs['audience'] == 'list') {
      // قائمة حُذفت: لا نوسّع الجمهور من تلقائنا
      final found = await sb.from('audience_lists').select('id').eq('id', '${prefs['list_id']}').maybeSingle();
      if (found == null) prefs['audience'] = 'me';
    }
    return prefs;
  } catch (_) {
    return {...defaultPrefs};
  }
}

/// أعمدة المنشور المقابلة للتفضيلات
Json prefColumns(Json p) => {
      'audience': p['audience'] == 'everyone' ? '' : p['audience'],
      'list_id': p['audience'] == 'list' ? p['list_id'] : null,
      'comments_off': p['comments'] != true,
      'allow_share': p['share'] == true,
      'allow_repost': p['repost'] == true,
      'hide_likes': p['hide_likes'] == true,
    };

/// الخيارات نفسها في الإعدادات الافتراضية وشاشة النشر وتعديل المنشور
class PrefControls extends StatefulWidget {
  const PrefControls(this.prefs, {super.key, required this.onChanged, this.quality = false});
  final Json prefs;
  final void Function(Json patch) onChanged;
  final bool quality;

  @override
  State<PrefControls> createState() => _PrefControlsState();
}

class _PrefControlsState extends State<PrefControls> {
  List<Json> lists = [];

  @override
  void initState() {
    super.initState();
    sb.from('audience_lists').select().order('created_at', ascending: true).then((r) {
      if (mounted) setState(() => lists = r);
    }).catchError((Object _) {});
  }

  Widget toggle(String key, String title, String hint, IconData icon) => SwitchListTile(
        secondary: Icon(icon),
        title: Text(title),
        subtitle: Text(hint),
        value: widget.prefs[key] == true,
        onChanged: (v) => widget.onChanged({key: v}),
      );

  @override
  Widget build(BuildContext context) {
    final prefs = widget.prefs;
    return Column(children: [
      const ListTile(leading: Icon(Icons.visibility_outlined), title: Text('من يرى المنشور'), subtitle: Text('لا يتجاوز خصوصية حسابك')),
      Wrap(spacing: 6, alignment: WrapAlignment.center, children: [
        for (final a in audiences) ChoiceChip(label: Text(a.$2), selected: prefs['audience'] == a.$1, onSelected: (_) => widget.onChanged({'audience': a.$1})),
        for (final l in lists)
          ChoiceChip(
              label: Text(l['name'] as String),
              selected: prefs['audience'] == 'list' && prefs['list_id'] == l['id'],
              onSelected: (_) => widget.onChanged({'audience': 'list', 'list_id': l['id']})),
      ]),
      toggle('comments', 'السماح بالتعليقات', 'يتبع أيضاً إعداد من يعلّق في حسابك', Icons.mode_comment_outlined),
      toggle('share', 'السماح بالإرسال', 'إرسال المنشور في الرسائل', Icons.send_outlined),
      toggle('repost', 'السماح بإعادة النشر', 'للمنشورات العامة فقط', Icons.repeat),
      toggle('hide_likes', 'إخفاء عدد الإعجابات', 'تبقى الأعداد ظاهرة لك', Icons.favorite_border),
      if (widget.quality) ...[
        const ListTile(leading: Icon(Icons.high_quality_outlined), title: Text('جودة الصور'), subtitle: Text('الفيديو يُرفع كما صُوّر')),
        Wrap(spacing: 6, children: [
          for (final q in qualities) ChoiceChip(label: Text(q.$2), selected: prefs['quality'] == q.$1, onSelected: (_) => widget.onChanged({'quality': q.$1})),
        ]),
      ],
    ]);
  }
}

/// الإعدادات الافتراضية، محفوظة مع الحساب. لا تغيّر ما نُشر سابقاً
class PublishSettings extends StatefulWidget {
  const PublishSettings({super.key});

  @override
  State<PublishSettings> createState() => _PublishSettingsState();
}

class _PublishSettingsState extends State<PublishSettings> {
  Json? prefs;
  List<Json> archived = [];
  bool saving = false;

  @override
  void initState() {
    super.initState();
    loadPrefs().then((p) {
      if (mounted) setState(() => prefs = p);
    });
    loadArchived();
  }

  Future<void> loadArchived() async {
    try {
      final rows = await sb.from('posts').select(postColumns).eq('author', myId).eq('archived', true).neq('kind', 'story').order('created_at', ascending: false);
      if (mounted) setState(() => archived = rows);
    } catch (_) {}
  }

  Future<void> save(Json next) async {
    if (saving) return;
    final old = prefs;
    setState(() {
      prefs = next;
      saving = true;
    });
    final ok = await attempt(context, () => sb.from('publish_prefs').upsert({'user_id': myId, 'data': next, 'updated_at': DateTime.now().toUtc().toIso8601String()}));
    if (mounted) {
      setState(() {
        saving = false;
        if (!ok) prefs = old;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('إعدادات النشر')),
        body: prefs == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(children: [
                SizedBox(height: 4, child: saving ? const LinearProgressIndicator() : null),
                const Padding(padding: EdgeInsets.all(16), child: Text('تُطبَّق على منشوراتك ومقاطعك الجديدة، ويمكنك تغييرها لكل منشور.')),
                PrefControls(prefs!, quality: true, onChanged: (patch) => save({...prefs!, ...patch})),
                const Divider(),
                for (final page in const [
                  (Icons.group_outlined, 'قوائم الجمهور', AudienceLists()),
                  (Icons.forum_outlined, 'التعليقات والإشارات', InteractionSettings()),
                  (Icons.schedule, 'المنشورات المجدولة', ScheduledPosts()),
                  (Icons.drafts_outlined, 'المسودات', Drafts()),
                ])
                  ListTile(
                      leading: Icon(page.$1),
                      title: Text(page.$2),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page.$3))),
                TextButton(
                  onPressed: () async {
                    final yes = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        content: const Text('إعادة إعدادات النشر إلى الوضع الافتراضي؟'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
                          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('إعادة الضبط')),
                        ],
                      ),
                    );
                    if (yes == true) await save({...defaultPrefs});
                  },
                  child: const Text('إعادة الضبط'),
                ),
                const Divider(),
                ListTile(leading: const Icon(Icons.archive_outlined), title: const Text('المنشورات المؤرشفة'), subtitle: Text('${archived.length}')),
                for (final p in archived)
                  ListTile(
                    leading: SizedBox(width: 56, height: 56, child: PostThumb(p)),
                    title: Text((p['caption'] as String).isEmpty ? 'بدون وصف' : p['caption'] as String, maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: TextButton(
                      onPressed: () async {
                        if (await attempt(context, () => sb.from('posts').update({'archived': false}).eq('id', p['id'] as String))) await loadArchived();
                      },
                      child: const Text('استعادة'),
                    ),
                  ),
              ]),
      );
}

/// تعديل منشور بعد نشره
class ManagePost extends StatefulWidget {
  const ManagePost(this.post, {super.key});
  final Json post;

  @override
  State<ManagePost> createState() => _ManagePostState();
}

class _ManagePostState extends State<ManagePost> {
  late final caption = TextEditingController(text: widget.post['caption'] as String);
  late final location = TextEditingController(text: (widget.post['location'] ?? '') as String);
  late Json prefs = {
    'audience': (widget.post['audience'] ?? '') == '' ? 'everyone' : widget.post['audience'],
    'comments': widget.post['comments_off'] != true,
    'share': widget.post['allow_share'] != false,
    'repost': widget.post['allow_repost'] != false,
    'hide_likes': widget.post['hide_likes'] == true,
    'list_id': widget.post['list_id'],
  };
  late bool ai = widget.post['ai_label'] == true;
  bool busy = false;

  @override
  void dispose() {
    caption.dispose();
    location.dispose();
    super.dispose();
  }

  Future<void> save([Json extra = const {}]) async {
    setState(() => busy = true);
    final patch = <String, dynamic>{
      ...prefColumns(prefs),
      'caption': caption.text.trim(),
      'tags': tagsOf(caption.text),
      'location': location.text.trim(),
      'ai_label': ai,
      ...extra,
    };
    final ok = await attempt(context, () => sb.from('posts').update(patch).eq('id', widget.post['id'] as String));
    if (!mounted) return;
    if (ok) {
      widget.post.addAll(patch);
      Navigator.pop(context, true);
    } else {
      setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pinned = widget.post['pinned'] == true;
    return Scaffold(
      appBar: AppBar(title: const Text('إعدادات المنشور'), actions: [TextButton(onPressed: busy ? null : save, child: const Text('حفظ'))]),
      body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        if (busy) const LinearProgressIndicator(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(children: [
            TextField(controller: caption, maxLength: 2200, minLines: 1, maxLines: 5, decoration: const InputDecoration(labelText: 'الوصف')),
            TextField(controller: location, maxLength: 80, decoration: const InputDecoration(labelText: 'الموقع (اختياري)')),
          ]),
        ),
        PrefControls(prefs, onChanged: (patch) => setState(() => prefs = {...prefs, ...patch})),
        SwitchListTile(secondary: const Icon(Icons.auto_awesome), title: const Text('أُنشئ أو عُدّل بالذكاء الاصطناعي'), value: ai, onChanged: (v) => setState(() => ai = v)),
        ListTile(leading: const Icon(Icons.bar_chart), title: const Text('الإحصائيات'), onTap: () => showStats(context, widget.post)),
        ListTile(leading: const Icon(Icons.push_pin_outlined), title: Text(pinned ? 'إلغاء التثبيت' : 'تثبيت في الملف الشخصي'), onTap: busy ? null : () => save({'pinned': !pinned})),
        ListTile(leading: const Icon(Icons.archive_outlined), title: const Text('أرشفة'), subtitle: const Text('يختفي عن الجميع ويمكنك استعادته'), onTap: busy ? null : () => save({'archived': true})),
      ]),
    );
  }
}
