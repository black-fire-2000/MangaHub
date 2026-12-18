import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../core/settings.dart';
import '../data/db.dart';
import '../data/local_import.dart';
import '../main.dart' show dbProvider;
import '../sources/engine.dart';
import 'detail_ui.dart';
import 'lock_ui.dart';
import 'reader.dart';
import 'widgets.dart';

/// مدخل «متابعة»: عمل + آخر موضع قراءة فيه.
class ContinueEntry {
  final MangaRow manga;
  final HistoryRow history;
  const ContinueEntry(this.manga, this.history);

  MangaItem get item => MangaItem(
    sourceId: manga.sourceId,
    url: manga.url,
    title: manga.title,
    coverUrl: manga.coverUrl,
  );

  /// نسبة تقدم الصفحة داخل الفصل 0..1 (null إن لم يُعرف المجموع).
  double? get pageProgress => history.totalPages > 0
      ? ((history.lastPage + 1) / history.totalPages).clamp(0.0, 1.0)
      : null;

  String positionLabel(bool ar) {
    final chapter = history.chapterNumber % 1 == 0
        ? history.chapterNumber.toStringAsFixed(0)
        : history.chapterNumber.toString();
    final page = history.lastPage + 1;
    if (ar) {
      return history.totalPages > 0
          ? 'فصل $chapter — صفحة $page من ${history.totalPages}'
          : 'فصل $chapter — صفحة $page';
    }
    return history.totalPages > 0
        ? 'Chapter $chapter — page $page of ${history.totalPages}'
        : 'Chapter $chapter — page $page';
  }
}

/// اختيار مداخل المتابعة من السجل: الأحدث أولًا، بلا أعمال مخفية
/// وبلا أعمال حُذفت من المكتبة — دالة نقية قابلة للاختبار.
List<ContinueEntry> pickContinueEntries(
  List<HistoryRow> history,
  Map<String, MangaRow> mangaByKey, {
  int limit = 3,
}) {
  final sorted = [...history]
    ..sort((a, b) => b.lastReadAt.compareTo(a.lastReadAt));
  final out = <ContinueEntry>[];
  final seen = <String>{};
  for (final h in sorted) {
    if (!seen.add(h.mangaKey)) continue;
    final manga = mangaByKey[h.mangaKey];
    if (manga == null || manga.hidden) continue;
    out.add(ContinueEntry(manga, h));
    if (out.length >= limit) break;
  }
  return out;
}

/// فتح القارئ مباشرة عند موضع التوقف (فصل + صفحة).
/// عند تعذر جلب الفصول يفتح صفحة العمل بدل ترك المستخدم بلا شيء.
Future<void> openContinueEntry(
  BuildContext context,
  WidgetRef ref,
  ContinueEntry entry,
) async {
  final ar = ref.read(settingsProvider).arabic;
  final item = entry.item;
  if (entry.manga.hidden && !await authenticateUser(context, ref)) {
    return;
  }
  if (!context.mounted) return;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => Center(
      child: Glass(
        radius: 24,
        padding: const EdgeInsets.all(22),
        child: CircularProgressIndicator(color: calmBlue),
      ),
    ),
  );
  try {
    final List<ChapterItem> chapters;
    if (item.sourceId == LocalImport.sourceId) {
      chapters = await LocalImport.chaptersOf(item.url);
    } else {
      chapters = (await ref.read(engineProvider).details(item)).chapters;
    }
    if (!context.mounted) return;
    Navigator.pop(context); // إغلاق مؤشر التحميل
    if (chapters.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ar
                ? 'لا فصول متاحة الآن لهذا العمل'
                : 'No chapters available for this title right now',
          ),
        ),
      );
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => DetailScreen(item: item)),
      );
      return;
    }
    var index = chapters.indexWhere((c) => c.url == entry.history.chapterUrl);
    if (index < 0) {
      index = chapters.indexWhere(
        (c) => c.number == entry.history.chapterNumber,
      );
    }
    if (index < 0) {
      // أقرب فصل لرقم التوقف إن تغيّرت روابط المصدر.
      var best = 0;
      var bestDiff = double.infinity;
      for (var i = 0; i < chapters.length; i++) {
        final diff = (chapters[i].number - entry.history.chapterNumber).abs();
        if (diff < bestDiff) {
          bestDiff = diff;
          best = i;
        }
      }
      index = best;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ReaderScreen(
          args: ReaderArgs(
            item,
            chapters,
            index,
            startPage: entry.history.lastPage,
          ),
        ),
      ),
    );
  } catch (e) {
    if (!context.mounted) return;
    Navigator.pop(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ar
              ? 'تعذّر فتح موضع التوقف — فتحنا صفحة العمل'
              : 'Could not open your position — opened the title page',
        ),
      ),
    );
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => DetailScreen(item: item)),
    );
  }
}

/// زر «متابعة» العائم في الشاشات الرئيسية (كما لقطة أحمد: كبسولة
/// خضراء داكنة أسفل الشاشة). ضغطة = آخر موضع توقف مباشرة،
/// ضغطة مطولة = آخر ثلاثة أعمال. يختفي إن لا سجل أو الكل مخفي.
class ContinueFloatingButton extends ConsumerWidget {
  const ContinueFloatingButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final db = ref.watch(dbProvider);
    final ar = ref.watch(settingsProvider).arabic;
    return StreamBuilder<List<HistoryRow>>(
      stream: db.watchHistory(),
      builder: (context, historySnap) {
        final history = historySnap.data ?? const <HistoryRow>[];
        if (history.isEmpty) return const SizedBox.shrink();
        return StreamBuilder<List<MangaRow>>(
          stream: db.watchAllManga(),
          builder: (context, mangaSnap) {
            final byKey = {
              for (final m in mangaSnap.data ?? const <MangaRow>[]) m.key: m,
            };
            final entries = pickContinueEntries(history, byKey);
            if (entries.isEmpty) return const SizedBox.shrink();
            return _button(context, ref, ar, entries);
          },
        );
      },
    );
  }

  Widget _button(
    BuildContext context,
    WidgetRef ref,
    bool ar,
    List<ContinueEntry> entries,
  ) {
    const bg = Color(0xFF0B5C36);
    const fg = Color(0xFFA9E8C3);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 460),
      curve: Curves.easeOutBack,
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, 18 * (1 - t)),
          child: child,
        ),
      ),
      child: Pressable(
        onTap: () => openContinueEntry(context, ref, entries.first),
        onLongPress: () => _showRecent(context, ref, ar, entries),
        child: GlassPill(
          active: true,
          tint: bg,
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 15),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.menu_book_rounded, color: fg, size: 24),
              const SizedBox(width: 10),
              Text(
                ar ? 'متابعة' : 'Continue',
                style: const TextStyle(
                  color: fg,
                  fontSize: 16.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showRecent(
    BuildContext context,
    WidgetRef ref,
    bool ar,
    List<ContinueEntry> entries,
  ) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: Glass(
          radius: 28,
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.menu_book_rounded,
                    color: Color(0xFF2FA866),
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    ar ? 'أكمل من حيث توقفت' : 'Continue where you left off',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              for (final entry in entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Pressable(
                    onTap: () {
                      Navigator.pop(ctx);
                      openContinueEntry(context, ref, entry);
                    },
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: SizedBox(
                            width: 52,
                            height: 74,
                            child: CoverImage(
                              url: entry.manga.coverUrl,
                              referer: entry.manga.url,
                              width: 52,
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                entry.manga.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  height: 1.3,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                entry.positionLabel(ar),
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Theme.of(context).colorScheme.onSurface
                                      .withValues(alpha: 0.65),
                                ),
                              ),
                              if (entry.pageProgress != null) ...[
                                const SizedBox(height: 7),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(999),
                                  child: LinearProgressIndicator(
                                    value: entry.pageProgress,
                                    minHeight: 5,
                                    backgroundColor: const Color(0xFF2FA866)
                                        .withValues(alpha: 0.18),
                                    valueColor: const AlwaysStoppedAnimation(
                                      Color(0xFF2FA866),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Icon(
                          Icons.play_circle_fill_rounded,
                          color: Color(0xFF2FA866),
                          size: 30,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
