import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../core/settings.dart';
import '../data/db.dart';
import '../data/services.dart';
import '../main.dart' show dbProvider;
import 'screens.dart' show openDetail;
import 'settings_screens.dart' show SettingsPage;
import 'widgets.dart';

/// قوائم قراءة خاصة: إنشاء وتسمية وحذف، مشاركة كملف JSON واستيرادها.
class PlaylistsScreen extends ConsumerWidget {
  const PlaylistsScreen({super.key});

  Future<void> _nameDialog(BuildContext context, WidgetRef ref, S s,
      {PlaylistRow? existing}) async {
    final controller = TextEditingController(text: existing?.name ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null
            ? (s.ar ? 'قائمة قراءة جديدة' : 'New reading list')
            : (s.ar ? 'تعديل القائمة' : 'Edit list')),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(
              hintText: s.ar ? 'اسم القائمة' : 'List name'),
        ),
        actions: [
          if (existing != null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, '__delete__'),
              child: Text(s.delete,
                  style: const TextStyle(color: Colors.redAccent)),
            ),
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: Text(s.cancel)),
          TextButton(
              onPressed: () => Navigator.pop(ctx, controller.text.trim()),
              child: Text(s.save)),
        ],
      ),
    );
    if (result == null) return;
    final db = ref.read(dbProvider);
    if (result == '__delete__' && existing != null) {
      await db.deletePlaylist(existing.id);
    } else if (result.isNotEmpty) {
      if (existing == null) {
        await db.createPlaylist(result);
      } else {
        await db.renamePlaylist(existing.id, result);
      }
    }
  }

  Future<void> _import(BuildContext context, WidgetRef ref, S s) async {
    final text = await SystemBridge.pickTextFile();
    if (text == null || !context.mounted) return;
    try {
      final data = jsonDecode(text);
      if (data is! Map || data['app'] != 'mangahub-playlist') {
        throw const FormatException('not a playlist');
      }
      // تحقق كامل قبل الإنشاء: ملف فاسد لا يترك قائمة نصف مستوردة.
      final rawItems = (data['items'] as List?) ?? [];
      final parsed = <Map<String, dynamic>>[
        for (final raw in rawItems)
          if (raw is Map) Map<String, dynamic>.from(raw)
      ];
      final db = ref.read(dbProvider);
      final id = await db.createPlaylist(
          (data['name'] ?? (s.ar ? 'قائمة مستوردة' : 'Imported list'))
              .toString());
      var count = 0;
      for (final j in parsed) {
        final sourceId = (j['sourceId'] ?? '').toString();
        final url = (j['url'] ?? '').toString();
        if (sourceId.isEmpty || url.isEmpty) continue;
        await db.addToPlaylist(id,
            mangaKey: '$sourceId|$url',
            sourceId: sourceId,
            url: url,
            title: (j['title'] ?? '').toString(),
            coverUrl: j['coverUrl'] as String?);
        count++;
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(s.ar
                ? 'استُوردت القائمة: $count عمل'
                : 'List imported: $count titles')));
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(s.ar
                ? 'الملف ليس قائمة قراءة من مانجا هاب'
                : 'Not a Manga Hub reading-list file')));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S(ref.watch(settingsProvider).arabic);
    final db = ref.watch(dbProvider);
    return SettingsPage(
      title: s.ar ? 'قوائم القراءة' : 'Reading lists',
      action: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(
          icon: const Icon(Icons.file_download_rounded),
          tooltip: s.ar ? 'استيراد قائمة' : 'Import list',
          onPressed: () => _import(context, ref, s),
        ),
        IconButton(
          icon: const Icon(Icons.add_rounded, size: 28),
          onPressed: () => _nameDialog(context, ref, s),
        ),
      ]),
      children: [
        StreamBuilder<List<PlaylistRow>>(
          stream: db.watchPlaylists(),
          builder: (context, snap) {
            final lists = snap.data ?? [];
            if (lists.isEmpty) {
              return EmptyState(
                  icon: Icons.playlist_play_rounded,
                  text: s.ar
                      ? 'لا قوائم بعد — أنشئ قائمة وأضف أعمالًا من صفحاتها، أو استورد قائمة شاركها صديق'
                      : 'No lists yet — create one and add titles from their pages, or import a shared list');
            }
            return Column(children: [
              for (final pl in lists)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Glass(
                    radius: 20,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 18, vertical: 8),
                    child: Row(children: [
                      Icon(Icons.playlist_play_rounded, color: calmBlue),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Pressable(
                          onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) =>
                                      PlaylistDetailScreen(playlist: pl))),
                          child: Padding(
                            padding:
                                const EdgeInsets.symmetric(vertical: 10),
                            child: Text(pl.name,
                                style: const TextStyle(
                                    fontSize: 16.5,
                                    fontWeight: FontWeight.w700)),
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.share_rounded),
                        tooltip: s.ar ? 'مشاركة كملف' : 'Share as file',
                        onPressed: () => sharePlaylist(context, ref, pl),
                      ),
                      IconButton(
                        icon: const Icon(Icons.edit_outlined),
                        onPressed: () =>
                            _nameDialog(context, ref, s, existing: pl),
                      ),
                    ]),
                  ),
                ),
            ]);
          },
        ),
      ],
    );
  }
}

Future<void> sharePlaylist(
    BuildContext context, WidgetRef ref, PlaylistRow playlist) async {
  final db = ref.read(dbProvider);
  final items = await (db.select(db.playlistItemRows)
        ..where((t) => t.playlistId.equals(playlist.id)))
      .get();
  final json = const JsonEncoder.withIndent('  ').convert({
    'app': 'mangahub-playlist',
    'version': 1,
    'name': playlist.name,
    'items': [
      for (final it in items)
        {
          'sourceId': it.sourceId,
          'url': it.url,
          'title': it.title,
          'coverUrl': it.coverUrl,
        }
    ],
  });
  final safe = playlist.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  await SystemBridge.createTextFile('mangahub-list-$safe.json', json);
}

class PlaylistDetailScreen extends ConsumerWidget {
  final PlaylistRow playlist;
  const PlaylistDetailScreen({super.key, required this.playlist});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S(ref.watch(settingsProvider).arabic);
    final db = ref.watch(dbProvider);
    return SettingsPage(
      title: playlist.name,
      action: IconButton(
        icon: const Icon(Icons.share_rounded),
        tooltip: s.ar ? 'مشاركة كملف' : 'Share as file',
        onPressed: () => sharePlaylist(context, ref, playlist),
      ),
      children: [
        StreamBuilder<List<MangaRow>>(
          stream: db.watchHidden(),
          builder: (context, hiddenSnap) {
            final hiddenKeys =
                (hiddenSnap.data ?? []).map((r) => r.key).toSet();
            return StreamBuilder<List<PlaylistItemRow>>(
          stream: db.watchPlaylistItems(playlist.id),
          builder: (context, snap) {
            // الأعمال المخفية لا تظهر في القوائم أيضًا.
            final items = (snap.data ?? [])
                .where((it) => !hiddenKeys.contains(it.mangaKey))
                .toList();
            if (items.isEmpty) {
              return EmptyState(
                  icon: Icons.playlist_add_rounded,
                  text: s.ar
                      ? 'القائمة فاضية — أضف عملًا من قائمة صفحته'
                      : 'Empty list — add a title from its page menu');
            }
            return Column(children: [
              for (final it in items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Glass(
                    radius: 18,
                    padding: const EdgeInsets.all(12),
                    child: Row(children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(
                            width: 44,
                            height: 62,
                            child: CoverImage(
                                url: it.coverUrl,
                                referer: it.url,
                                width: 44)),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Pressable(
                          onTap: () => openDetail(
                              context,
                              MangaItem(
                                  sourceId: it.sourceId,
                                  url: it.url,
                                  title: it.title,
                                  coverUrl: it.coverUrl)),
                          child: Text(it.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15)),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.remove_circle_outline_rounded,
                            color: Colors.redAccent),
                        onPressed: () =>
                            db.removeFromPlaylist(playlist.id, it.mangaKey),
                      ),
                    ]),
                  ),
                ),
            ]);
          },
            );
          },
        ),
      ],
    );
  }
}

/// اختيار قائمة لإضافة عمل إليها (من صفحة العمل).
Future<void> showAddToPlaylist(
    BuildContext context, WidgetRef ref, MangaItem item) async {
  final s = S(ref.read(settingsProvider).arabic);
  final db = ref.read(dbProvider);
  final lists = await db.select(db.playlistRows).get();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Glass(
        radius: 28,
        padding: const EdgeInsets.all(20),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(s.ar ? 'أضف إلى قائمة قراءة' : 'Add to reading list',
              style:
                  const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 16),
          if (lists.isEmpty)
            Text(
                s.ar
                    ? 'لا قوائم بعد — أنشئ أول قائمة من المكتبة ← قوائم القراءة'
                    : 'No lists yet — create one from Library, Reading lists',
                style: const TextStyle(height: 1.6)),
          for (final pl in lists)
            Pressable(
              onTap: () async {
                await db.addToPlaylist(pl.id,
                    mangaKey: item.key,
                    sourceId: item.sourceId,
                    url: item.url,
                    title: item.title,
                    coverUrl: item.coverUrl);
                if (ctx.mounted) Navigator.pop(ctx);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(s.ar
                          ? 'أُضيف إلى «${pl.name}»'
                          : 'Added to "${pl.name}"')));
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(children: [
                  Icon(Icons.playlist_play_rounded, color: calmBlue),
                  const SizedBox(width: 14),
                  Text(pl.name, style: const TextStyle(fontSize: 16)),
                ]),
              ),
            ),
        ]),
      ),
    ),
  );
}
