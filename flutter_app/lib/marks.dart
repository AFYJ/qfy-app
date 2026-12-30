import 'package:flutter/material.dart';
import 'data.dart';

/// منشوراتي المحفوظة والمعاد نشرها
final saved = ValueNotifier<Set<String>>({});
final reposted = ValueNotifier<Set<String>>({});

Future<void> loadMarks() async {
  for (final (table, set) in [('saves', saved), ('reposts', reposted)]) {
    set.value = {};
    try {
      final rows = await sb.from(table).select('post_id').eq('user_id', myId);
      set.value = {for (final r in rows) r['post_id'] as String};
    } catch (_) {}
  }
}

final _busy = <String>{};

/// زر يتغير فوراً ويعود إن فشل الحفظ
class MarkButton extends StatelessWidget {
  const MarkButton.save(this.post, {super.key, this.color, this.size = 24}) : repost = false;
  const MarkButton.repost(this.post, {super.key, this.color, this.size = 24}) : repost = true;
  final Json post;
  final bool repost;
  final Color? color;
  final double size;

  Future<void> toggle(BuildContext context) async {
    final set = repost ? reposted : saved;
    final table = repost ? 'reposts' : 'saves';
    final id = post['id'] as String;
    final on = !set.value.contains(id);
    if (!_busy.add('$table$id')) return;
    void show(bool v) => set.value = v ? {...set.value, id} : ({...set.value}..remove(id));
    show(on);
    final row = <String, Object>{'post_id': id, 'user_id': myId};
    final ok = await attempt(context, () => on ? sb.from(table).insert(row) : sb.from(table).delete().match(row));
    _busy.remove('$table$id');
    if (!ok) {
      show(!on);
    } else if (context.mounted) {
      toast(context, repost ? (on ? 'أُعيد نشره' : 'أُلغيت إعادة النشر') : (on ? 'حُفظ في ملفك' : 'أُزيل من المحفوظات'));
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Set<String>>(
        valueListenable: repost ? reposted : saved,
        builder: (context, set, _) {
          final on = set.contains(post['id']);
          return IconButton(
            tooltip: repost ? 'إعادة نشر' : 'حفظ',
            onPressed: () => toggle(context),
            icon: Icon(repost ? Icons.repeat : (on ? Icons.bookmark : Icons.bookmark_border),
                size: size, color: repost && on ? const Color(0xFF00A884) : color),
          );
        },
      );
}
