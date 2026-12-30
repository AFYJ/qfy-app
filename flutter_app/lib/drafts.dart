import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'data.dart';
import 'ui.dart';
import 'editor.dart';
import 'studio.dart';

/// المسودات على هذا الهاتف، لكل حساب وحده
Future<Directory> _root() async => Directory('${(await getApplicationDocumentsDirectory()).path}/drafts/$myId').create(recursive: true);

Future<void> saveDraft(Json draft) async {
  final dir = await Directory('${(await _root()).path}/${draft['id']}').create(recursive: true);
  Future<String> keep(String path) async {
    if (path.startsWith(dir.path)) return path;
    final ext = path.contains('.') ? path.split('.').last : 'jpg';
    return (await File(path).copy('${dir.path}/${newId()}.$ext')).path;
  }

  draft['file'] = await keep(draft['file'] as String);
  draft['extras'] = [for (final p in draft['extras'] as List) await keep(p as String)];
  if (draft['cover'] != null) draft['cover'] = await keep(draft['cover'] as String);
  draft['updated'] = DateTime.now().toIso8601String();
  await File('${dir.path}/draft.json').writeAsString(jsonEncode(draft));
}

Future<void> deleteDraft(String id) async {
  final dir = Directory('${(await _root()).path}/$id');
  if (await dir.exists()) await dir.delete(recursive: true);
}

Future<List<Json>> loadDrafts() async {
  final out = <Json>[];
  await for (final d in (await _root()).list()) {
    try {
      final json = (jsonDecode(await File('${d.path}/draft.json').readAsString()) as Map).cast<String, dynamic>();
      if (await File(json['file'] as String).exists()) out.add(json);
    } catch (_) {}
  }
  out.sort((a, b) => (b['updated'] as String).compareTo(a['updated'] as String));
  return out;
}

class Drafts extends StatefulWidget {
  const Drafts({super.key});

  @override
  State<Drafts> createState() => _DraftsState();
}

class _DraftsState extends State<Drafts> {
  List<Json>? drafts;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final list = await loadDrafts();
    if (mounted) setState(() => drafts = list);
  }

  Future<void> open(Json d) async {
    await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => Editor(File(d['file'] as String), video: d['video'] == true, kind: d['kind'] as String, draft: d)));
    await load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('المسودات')),
        body: drafts == null
            ? const Skeleton.list()
            : drafts!.isEmpty
                ? const Empty(Icons.drafts_outlined, 'لا توجد مسودات', hint: 'احفظ منشوراً قبل نشره فيظهر هنا')
                : ListView(children: [
                    const Padding(padding: EdgeInsets.all(16), child: Text('المسودات محفوظة على هذا الهاتف فقط.')),
                    for (final d in drafts!)
                      ListTile(
                        leading: SizedBox(
                            width: 56,
                            height: 56,
                            child: d['video'] == true ? const Icon(Icons.videocam) : Image.file(File(d['file'] as String), fit: BoxFit.cover, cacheWidth: 160)),
                        title: Text((d['caption'] as String).isEmpty ? 'بدون وصف' : d['caption'] as String, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text('آخر تعديل ${timeLabel(DateTime.parse(d['updated'] as String))}'),
                        onTap: () => open(d),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () async {
                            await deleteDraft(d['id'] as String);
                            await load();
                          },
                        ),
                      ),
                  ]),
      );
}
