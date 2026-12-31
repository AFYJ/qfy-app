import 'dart:async';
import 'package:flutter/material.dart';
import 'data.dart';
import 'ui.dart';
import 'profile.dart';
import 'social.dart';
import 'widgets.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, this.initial = ''});
  final String initial;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  Timer? wait;
  late final input = TextEditingController(text: widget.initial);
  String query = '';
  bool done = false;
  List<Json> people = [], posts = [];

  @override
  void initState() {
    super.initState();
    search(widget.initial);
  }

  @override
  void dispose() {
    wait?.cancel();
    input.dispose();
    super.dispose();
  }

  Future<void> search(String text) async {
    query = text;
    done = false;
    final q = text.replaceAll(RegExp(r'[,()%*\\#@"]'), '').trim().toLowerCase();
    final hashtag = text.trim().startsWith('#');
    await attempt(context, () async {
      await loadHidden();
      var found = sb.from('posts').select(postColumns).inFilter('kind', ['post', 'reel']).eq('archived', false);
      if (hashtag && q.isNotEmpty) {
        found = found.contains('tags', [q]);
      } else if (q.isNotEmpty) {
        found = found.ilike('caption', '%$q%');
      }
      final p = await found.order('created_at', ascending: false).limit(30);
      final u = q.isEmpty || hashtag ? <Json>[] : await sb.from('profiles').select().or('username.ilike.%$q%,name.ilike.%$q%').limit(20);
      if (!mounted || query != text) return;
      setState(() {
        posts = [for (final x in p) if (!scheduled(x) && !unwanted(x)) x];
        people = u;
        done = true;
      });
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: TextField(
            controller: input,
            decoration: const InputDecoration(hintText: 'ابحث عن حساب أو #هاشتاك', prefixIcon: Icon(Icons.search)),
            onChanged: (v) {
              wait?.cancel();
              wait = Timer(const Duration(milliseconds: 350), () => search(v));
            },
          ),
        ),
        body: RefreshIndicator(
          onRefresh: () => search(query),
          child: CustomScrollView(physics: const AlwaysScrollableScrollPhysics(), slivers: [
            SliverList.list(children: [
              if (query.isEmpty) const Suggestions(),
              for (final u in people)
                ListTile(leading: Avatar(u), title: Text(u['username'] as String), subtitle: Text(u['name'] as String), trailing: FollowButton(u, key: ValueKey(u['id'])), onTap: () => openProfile(context, u['id'] as String)),
            ]),
            if (query.trim().isNotEmpty && people.isEmpty && posts.isEmpty && done)
              const SliverToBoxAdapter(child: Empty(Icons.search_off, 'لا توجد نتائج', hint: 'جرّب كلمة أخرى أو اسم المستخدم')),
            PostGrid(posts),
          ]),
        ),
      );
}
