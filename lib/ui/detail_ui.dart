import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../core/settings.dart';
import '../data/db.dart';
import '../data/chapter_analysis.dart';
import '../data/cbz_stream.dart';
import '../data/downloads.dart';
import '../data/pdf_export.dart';

import 'package:path/path.dart' as p;
import 'package:image/image.dart' as img;

import '../data/local_import.dart';
import '../data/services.dart';

import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart' show dbProvider;
import '../sources/engine.dart';
import '../sources/source.dart';
import '../sources/sources_store.dart';
import 'cover_palette.dart';
import 'features_ui.dart';
import 'similar_search.dart';
import 'playlists_ui.dart';
import 'reader.dart';
import 'screens.dart' show CaptchaScreen, SourceBrowseScreen, openDetail;
import 'widgets.dart';

/// صفحة العمل بهوية MangaHub: غلاف قابل للتكبير، بطاقة معلومات،
/// وصف وتصنيفات وذات صلة، فصول كاملة ببحث وترتيب وتحديد،
/// شريط قراءة سفلي وحفظ/تنزيل وقائمة خيارات.
class DetailScreen extends ConsumerStatefulWidget {
  final MangaItem item;
  const DetailScreen({super.key, required this.item});
  @override
  ConsumerState<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends ConsumerState<DetailScreen> {
  MangaDetails? _details;
  String? _error;
  String? _editedTitle;
  bool _descExpanded = false;
  bool _ascending = false;
  bool _grid = false;
  String _chapterQuery = '';
  final Set<String> _selected = {};
  final Map<String, double> _downloadProgress = {};
  static int _activeDownloads = 0;
  CoverPalette? _palette;
  String? _paletteCover;

  /// لون التمييز الحالي: من الغلاف إن استُخرج، وإلا الهوية الزرقاء.
  Color get _accent => _palette?.accent ?? calmBlue;
  Color get _onAccent => _palette?.onAccent ?? Colors.white;

  void _loadPalette() {
    final cover = _item.coverUrl;
    if (cover == _paletteCover) return;
    _paletteCover = cover;
    final dark = Theme.of(context).brightness == Brightness.dark;
    coverPaletteFor(cover, dark).then((palette) {
      if (mounted && _paletteCover == cover) {
        setState(() => _palette = palette);
      }
    });
  }

  bool get _isLocal => widget.item.sourceId == LocalImport.sourceId;
  MangaItem get _item {
    final base = _details?.item ?? widget.item;
    return _editedTitle == null ? base : base.copyWith(title: _editedTitle);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadPalette();
    });
    _load();
  }

  Future<void> _load() async {
    try {
      final MangaDetails d;
      if (_isLocal) {
        final chapters = await LocalImport.chaptersOf(widget.item.url);
        d = MangaDetails(
          widget.item.copyWith(
              status: ref.read(settingsProvider).arabic
                  ? 'في الجهاز'
                  : 'On device',
              language:
                  ref.read(settingsProvider).arabic ? 'محلي' : 'Local'),
          chapters,
        );
      } else {
        // مهلة قصوى: لا تحميل لا نهائي أبدًا — أعمال بآلاف الفصول
        // المرقّمة قد تستغرق دقيقة، وما زاد فهو تعثّر يُعلَن صراحة.
        d = await ref
            .read(engineProvider)
            .details(widget.item)
            .timeout(const Duration(seconds: 90));
      }
      if (!mounted) return;
      setState(() => _details = d);
      _loadPalette();
      final knownBefore =
          ref.read(settingsProvider).knownChapters[d.item.key] ?? 0;
      ref
          .read(settingsProvider.notifier)
          .setKnownChapters(d.item.key, d.chapters.length);
      if (d.chapters.length > knownBefore && knownBefore > 0) {
        await ref.read(dbProvider).touchKnownChapters(d.item.key);
      }
      // تسجيل التصنيفات لإحصائيات «أكثر تصنيف قراءة».
      final existing = await ref.read(dbProvider).mangaByKey(d.item.key);
      if (existing != null && d.item.genres.isNotEmpty) {
        await ref
            .read(dbProvider)
            .upsertManga(
              key: d.item.key,
              sourceId: d.item.sourceId,
              url: d.item.url,
              title: d.item.title,
              coverUrl: d.item.coverUrl,
              genres: d.item.genres,
            );
      }
    } catch (e) {
      if (!mounted) return;
      setState(
        () => _error = e is SourceFailure && e.captcha
            ? 'captcha'
            : e is TimeoutException
            ? (ref.read(settingsProvider).arabic
                ? 'انتهت مهلة جلب الفصول من المصدر — تحقق من الاتصال وحاول مجددًا'
                : 'Timed out fetching chapters — check your connection and retry')
            : (ref.read(settingsProvider).arabic
                ? 'تعذّر جلب الفصول من المصدر: $e'
                : 'Could not fetch chapters from the source: $e'),
      );
    }
  }

  List<ChapterItem> get _visibleChapters {
    final all = _details?.chapters ?? const <ChapterItem>[];
    var list = _ascending ? all.reversed.toList() : List.of(all);
    final q = _chapterQuery.trim();
    if (q.isNotEmpty) {
      final n = double.tryParse(q);
      list = list
          .where(
            (c) =>
                c.title.toLowerCase().contains(q.toLowerCase()) ||
                (n != null && c.number == n),
          )
          .toList();
    }
    return list;
  }

  Future<void> _toggleFavourite(bool fav) async {
    final db = ref.read(dbProvider);
    final item = _item;
    await db.upsertManga(
      key: item.key,
      sourceId: item.sourceId,
      url: item.url,
      title: item.title,
      coverUrl: item.coverUrl,
      favourite: !fav,
    );
    if (!fav) await db.ensureDefaultCategories();
  }

  Future<bool> _download(ChapterItem chapter) async {
    if (_isLocal) return false;
    if (_downloadProgress.containsKey(chapter.url)) return false;
    final settings = ref.read(settingsProvider);
    final s = S(settings.arabic);
    if (settings.downloadWifiOnly && !await SystemBridge.isWifi()) {
      _snack(
        s.ar ? 'التحميل عبر واي فاي فقط مفعّل' : 'Wi-Fi-only downloads are on',
      );
      return false;
    }
    while (_activeDownloads >= settings.maxDownloads.clamp(1, 8)) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (!mounted) return false;
    }
    final engine = ref.read(engineProvider);
    final db = ref.read(dbProvider);
    final item = _item;
    _activeDownloads++;
    setState(() => _downloadProgress[chapter.url] = 0);
    try {
      final pages = await engine.pages(item, chapter);
      final service = DownloadService(
        ref.read(dioProvider),
        storageLocation: settings.storageLocation,
        downloadFolderUri: settings.downloadFolderUri,
        quality: settings.downloadQuality,
      );
      final path = await service.downloadChapter(
        mangaTitle: item.title,
        chapterTitle: chapter.title,
        chapterNumber: chapter.number,
        pageUrls: pages,
        headers: engine.imageHeaders(item.sourceId),
        onProgress: (p) {
          if (mounted) setState(() => _downloadProgress[chapter.url] = p);
        },
      );
      await db.upsertManga(
        key: item.key,
        sourceId: item.sourceId,
        url: item.url,
        title: item.title,
        coverUrl: item.coverUrl,
      );
      await db.setDownloadPath(
        item.key,
        chapter.url,
        chapter.title,
        chapter.number,
        path,
      );
      return true;
    } catch (e) {
      ErrorLog.log('download ${item.title}: $e');
      _snack(s.ar ? 'تعذر تنزيل فصل' : 'A chapter failed to download');
      return false;
    } finally {
      _activeDownloads--;
      if (mounted) setState(() => _downloadProgress.remove(chapter.url));
    }
  }

  void _snack(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  void _openReader(ChapterItem chapter, {int startPage = 0}) {
    final chapters = _details!.chapters;
    final index = chapters.indexWhere((c) => c.url == chapter.url);
    if (index < 0) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ReaderScreen(
          args: ReaderArgs(_item, chapters, index, startPage: startPage),
        ),
      ),
    );
  }

  Future<void> _read() async {
    final chapters = _details?.chapters ?? const [];
    if (chapters.isEmpty) return;
    final history = await ref.read(dbProvider).historyFor(_item.key);
    if (!mounted) return;
    if (history != null) {
      final match =
          chapters.where((c) => c.url == history.chapterUrl).firstOrNull ??
          chapters.where((c) => c.number == history.chapterNumber).firstOrNull;
      if (match != null) {
        _openReader(match, startPage: history.lastPage);
        return;
      }
    }
    _openReader(chapters.last); // البدء من أول فصل
  }

  void _zoomCover() {
    final cover = _item.coverUrl;
    if (cover == null || cover.isEmpty) return;
    showDialog<void>(
      context: context,
      builder: (context) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: Stack(
          children: [
            Center(
              child: InteractiveViewer(
                minScale: 0.8,
                maxScale: 5,
                child: cover.startsWith('http')
                    ? CoverImage(url: cover, referer: _item.url)
                    : Image.file(File(cover), fit: BoxFit.contain),
              ),
            ),
            PositionedDirectional(
              top: 12,
              end: 12,
              child: IconButton(
                icon: const Icon(Icons.close_rounded, color: Colors.white),
                onPressed: () => Navigator.pop(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _saveDialog() async {
    final s = S(ref.read(settingsProvider).arabic);
    final chapters = _details!.chapters;
    var mode = _selected.isNotEmpty ? 2 : 0; // 0 الكل، 1 أول N، 2 المحدد
    var count = 5;
    var wifiOnly = ref.read(settingsProvider).downloadWifiOnly;
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(s.ar ? 'حفظ المانجا' : 'Save manga'),
          content: RadioGroup<int>(
            groupValue: mode,
            onChanged: (v) => setLocal(() => mode = v!),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _item.title,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                RadioListTile<int>(
                  value: 0,
                  title: Text(s.ar ? 'المانجا كلها' : 'Whole manga'),
                  subtitle: Text(
                    s.ar
                        ? '${chapters.length} فصل'
                        : '${chapters.length} chapters',
                  ),
                ),
                RadioListTile<int>(
                  value: 1,
                  title: Row(
                    children: [
                      Text(s.ar ? 'أول' : 'First'),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 64,
                        child: TextFormField(
                          initialValue: '$count',
                          keyboardType: TextInputType.number,
                          textAlign: TextAlign.center,
                          onChanged: (v) =>
                              count = int.tryParse(v)?.clamp(1, 99999) ?? 5,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(s.ar ? 'فصول' : 'chapters'),
                    ],
                  ),
                ),
                RadioListTile<int>(
                  value: 2,
                  enabled: _selected.isNotEmpty,
                  title: Text(
                    s.ar
                        ? 'الفصول المحددة (${_selected.length})'
                        : 'Selected chapters (${_selected.length})',
                  ),
                  subtitle: Text(
                    s.ar
                        ? 'حدّد الفصول بالنقر المطول على عناصر قائمة الفصول'
                        : 'Long-press chapters in the list to select',
                  ),
                ),
                ExpansionTile(
                  title: Text(s.ar ? 'المزيد من الخيارات' : 'More options'),
                  children: [
                    SwitchListTile(
                      value: wifiOnly,
                      onChanged: (v) => setLocal(() => wifiOnly = v),
                      title: Text(
                        s.ar
                            ? 'التنزيل عبر واي فاي فقط'
                            : 'Download over Wi-Fi only',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(s.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(s.ar ? 'بدء التنزيل' : 'Start download'),
            ),
          ],
        ),
      ),
    );
    if (go != true || !mounted) return;
    ref
        .read(settingsProvider.notifier)
        .update((st) => st.copyWith(downloadWifiOnly: wifiOnly));
    final ascending = chapters.reversed.toList();
    final targets = switch (mode) {
      0 => ascending,
      1 => ascending.take(count).toList(),
      _ => chapters.where((c) => _selected.contains(c.url)).toList(),
    };
    _snack(
      s.ar
          ? 'بدأ تنزيل ${targets.length} فصل'
          : 'Downloading ${targets.length} chapters',
    );
    // توازٍ فعلي بحد maxDownloads (داخل _download) لا تتابع كامل.
    final results = await Future.wait(targets.map(_download));
    if (!mounted) return;
    final ok = results.where((r) => r).length;
    _snack(
      ok == targets.length
          ? (s.ar ? 'اكتمل التنزيل' : 'Download complete')
          : (s.ar
                ? 'اكتمل $ok من ${targets.length} فصل — الباقي تعذّر'
                : 'Downloaded $ok of ${targets.length} chapters'),
    );
  }

  Future<void> _editTitle() async {
    final s = S(ref.read(settingsProvider).arabic);
    final controller = TextEditingController(text: _item.title);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(s.ar ? 'تعديل بيانات العمل' : 'Edit title'),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(s.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(s.save),
          ),
        ],
      ),
    );
    if (ok != true || controller.text.trim().isEmpty) return;
    final item = _item;
    await ref
        .read(dbProvider)
        .upsertManga(
          key: item.key,
          sourceId: item.sourceId,
          url: item.url,
          title: controller.text.trim(),
          coverUrl: item.coverUrl,
        );
    if (mounted) setState(() => _editedTitle = controller.text.trim());
  }

  void _searchInSource(String query) {
    final config = sourceConfigById(
      ref.read(userSourcesProvider),
      _item.sourceId,
    );
    if (config == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SourceBrowseScreen(config: config, initialQuery: query),
      ),
    );
  }

  Future<void> _menu(String action) async {
    final s = S(ref.read(settingsProvider).arabic);
    switch (action) {
      case 'edit':
        await _editTitle();
      case 'similar':
        // بحث باسم العمل في كل المصادر المفعّلة، لا مصدره وحده.
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => SimilarSearchScreen(item: _item)),
        );
      case 'alternatives':
      case 'replace':
        if (!_isLocal) await showTransferSheet(context, ref, _item);
      case 'browser':
        if (!_isLocal) await SystemBridge.openUrl(_item.url);
      case 'shortcut':
        final ok = await SystemBridge.createShortcut(_item.key, _item.title);
        _snack(
          ok
              ? (s.ar ? 'أُنشئ الاختصار' : 'Shortcut created')
              : (s.ar
                    ? 'اللانشر لا يدعم إنشاء اختصار'
                    : 'Launcher does not support pinned shortcuts'),
        );
      case 'share':
        await SystemBridge.shareText(
          _isLocal ? _item.title : '${_item.title}\n${_item.url}',
          subject: _item.title,
        );
      case 'save':
        if (!_isLocal && _details != null) await _saveDialog();
      case 'hide':
        await _toggleHidden(s);
      case 'playlist':
        await showAddToPlaylist(context, ref, _item);
      case 'rating':
        await _personalRatingDialog(s);
      case 'export':
        await _exportDialog(s);
    }
  }

  Future<void> _personalRatingDialog(S s) async {
    final db = ref.read(dbProvider);
    final item = _item;
    await db.upsertManga(
      key: item.key,
      sourceId: item.sourceId,
      url: item.url,
      title: item.title,
      coverUrl: item.coverUrl,
      genres: item.genres,
    );
    final row = await db.mangaByKey(item.key);
    if (!mounted) return;
    var rating = row?.personalRating ?? 0;
    final controller = TextEditingController(text: row?.personalReview ?? '');
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(s.ar ? 'تقييمي ومراجعتي' : 'My rating & review'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 1; i <= 5; i++)
                    IconButton(
                      icon: Icon(
                        rating >= i
                            ? Icons.star_rounded
                            : Icons.star_border_rounded,
                        color: _accent,
                        size: 34,
                      ),
                      onPressed: () => setLocal(() => rating = i.toDouble()),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                maxLines: 4,
                decoration: InputDecoration(
                  hintText: s.ar
                      ? 'اكتب مراجعتك الخاصة…'
                      : 'Write your private review…',
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.save),
            ),
          ],
        ),
      ),
    );
    if (saved == true) {
      await db.setPersonalRating(item.key, rating, controller.text.trim());
      _snack(s.ar ? 'حُفظ تقييمك' : 'Your rating saved');
      if (mounted) setState(() {});
    }
  }

  /// تصدير فصول منزّلة (أو محددة) ملف PDF أو CBZ واحدًا.
  Future<void> _exportDialog(S s) async {
    final db = ref.read(dbProvider);
    final item = _item;
    final chapters = _details?.chapters ?? const <ChapterItem>[];
    final downloaded = <ChapterItem>[];
    final paths = <String, String>{};
    for (final ch in chapters) {
      final row = await db.chapterRow(item.key, ch.url);
      if (row?.downloadPath != null) {
        downloaded.add(ch);
        paths[ch.url] = row!.downloadPath!;
      }
    }
    if (!mounted) return;
    if (downloaded.isEmpty) {
      _snack(
        s.ar
            ? 'نزّل فصلًا واحدًا على الأقل أولًا ثم صدّره'
            : 'Download at least one chapter first, then export',
      );
      return;
    }
    final scope = _selected.isNotEmpty
        ? downloaded.where((c) => _selected.contains(c.url)).toList()
        : downloaded;
    final format = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.ar ? 'تصدير العمل' : 'Export title'),
        content: Text(
          s.ar
              ? 'سيُصدَّر ${scope.length} فصل منزّل في ملف واحد.'
              : '${scope.length} downloaded chapters will be exported as one file.',
          style: const TextStyle(height: 1.6),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cbz'),
            child: const Text('CBZ'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'pdf'),
            child: const Text('PDF'),
          ),
        ],
      ),
    );
    if (format == null || !mounted) return;
    _snack(s.ar ? 'جارٍ تجهيز الملف…' : 'Preparing file…');
    try {
      // الفصول بترتيب القراءة تصاعديًا.
      final ordered = scope.reversed.toList();
      final safeTitle = item.title
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
          .trim();
      final bool ok;
      if (format == 'cbz') {
        // تصدير متدفق (v1.3.2): صفحة صفحة من كل فصل إلى ملف
        // مؤقت ثم ترميز بثًّا ونسخ بثًّا عبر منتقي النظام —
        // لا تُجمَع كل الصفحات في الذاكرة.
        final tempBase = await Directory.systemTemp.createTemp(
          'mangahub-export-',
        );
        final writer = await CbzWriter.create(tempBase);
        try {
          for (final ch in ordered) {
            final pages = await DownloadService.openCbz(paths[ch.url]!);
            try {
              for (var i = 0; i < pages.length; i++) {
                await writer.addPage(pages.pageAt(i));
              }
            } finally {
              pages.close();
            }
          }
          final out = File(p.join(tempBase.path, '$safeTitle.cbz'));
          await writer.finish(out);
          ok = await SystemBridge.createFileFromPath(
            '$safeTitle.cbz',
            out.path,
            'application/x-cbz',
          );
        } finally {
          await writer.abort();
          try {
            await tempBase.delete(recursive: true);
          } catch (_) {}
        }
      } else {
        // PDF: يُبنى من صفحات JPEG؛ تُقرأ فصلًا فصلًا وصفحة صفحة،
        // لكن ملف PDF النهائي يُجمَّع في الذاكرة (حدّ صريح).
        final pdfPages = <(Uint8List, int, int)>[];
        for (final ch in ordered) {
          final pages = await DownloadService.openCbz(paths[ch.url]!);
          try {
            for (var i = 0; i < pages.length; i++) {
              final page = pages.pageAt(i);
              final decoded = img.decodeImage(page);
              if (decoded == null) continue;
              final jpg =
                  decoded.format == img.Format.uint8 &&
                      page.length > 2 &&
                      page[0] == 0xFF &&
                      page[1] == 0xD8
                  ? page
                  : Uint8List.fromList(img.encodeJpg(decoded, quality: 88));
              pdfPages.add((jpg, decoded.width, decoded.height));
            }
          } finally {
            pages.close();
          }
        }
        final bytes = buildPdf(pdfPages);
        ok = await SystemBridge.createBinaryFile(
          '$safeTitle.pdf',
          bytes,
          'application/pdf',
        );
      }
      _snack(
        ok
            ? (s.ar ? 'تم التصدير' : 'Exported')
            : (s.ar ? 'أُلغي التصدير' : 'Export cancelled'),
      );
    } catch (e) {
      ErrorLog.log('export ${item.title}: $e');
      _snack(s.ar ? 'تعذّر التصدير' : 'Export failed');
    }
  }

  Future<void> _toggleHidden(S s) async {
    final db = ref.read(dbProvider);
    final item = _item;
    await db.upsertManga(
      key: item.key,
      sourceId: item.sourceId,
      url: item.url,
      title: item.title,
      coverUrl: item.coverUrl,
      genres: item.genres,
    );
    final row = await db.mangaByKey(item.key);
    final nowHidden = !(row?.hidden ?? false);
    await db.setHidden(item.key, nowHidden);
    if (nowHidden) {
      // إزالة العمل من ويدجت «أكمل القراءة» إن كان هو المعروض.
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString('widget_manga_key') == item.key) {
        await prefs.remove('widget_title');
        await prefs.remove('widget_position');
        await prefs.remove('widget_manga_key');
        await prefs.remove('widget_chapter_url');
        await prefs.remove('widget_cover_path');
        await SystemBridge.updateContinueWidget();
      }
    }
    _snack(
      nowHidden
          ? (s.ar
                ? 'أُخفي العمل — تجده في المكتبة ← مخفية بعد فتح القفل'
                : 'Hidden — find it in Library, Hidden, after unlocking')
          : (s.ar ? 'أُظهر العمل' : 'Title unhidden'),
    );
    if (nowHidden && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final s = S(settings.arabic);
    final db = ref.watch(dbProvider);
    final item = _item;
    final config = sourceConfigById(
      ref.watch(userSourcesProvider),
      item.sourceId,
    );
    final chapters = _details?.chapters ?? const <ChapterItem>[];
    final visible = _visibleChapters;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final palette = _palette ?? CoverPalette.fallback(dark);
    // تياران واحدان للصفحة كلها بدل تيار لكل صف فصل (أداء).
    return StreamBuilder<List<MangaRow>>(
      stream: db.watchAllManga(),
      builder: (context, mangaSnap) {
        final fav = (mangaSnap.data ?? []).any(
          (r) => r.key == item.key && r.favourite,
        );
        return StreamBuilder<List<ChapterRow>>(
          stream: db.watchDownloaded(),
          builder: (context, dlSnap) {
            final downloadedKeys = {
              for (final r in dlSnap.data ?? const <ChapterRow>[])
                if (r.mangaKey == item.key) r.url,
            };
            return Scaffold(
              body: AnimatedContainer(
                duration: const Duration(milliseconds: 650),
                curve: Curves.easeOutCubic,
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(-0.7, -1.0),
                    radius: 1.7,
                    colors: [palette.backgroundTop, palette.backgroundBottom],
                  ),
                ),
                child: SafeArea(
                  bottom: false,
                  child: _error != null
                      ? _errorBody(s, item)
                      : CustomScrollView(
                          physics: const BouncingScrollPhysics(),
                          slivers: [
                            SliverToBoxAdapter(child: _topBar(s, config)),
                            SliverToBoxAdapter(
                              child: _header(s, db, item, fav),
                            ),
                            SliverToBoxAdapter(
                              child: _continueCard(s, db, item),
                            ),
                            SliverToBoxAdapter(
                              child: _infoCard(s, config, item),
                            ),
                            if (item.description != null &&
                                item.description!.isNotEmpty)
                              SliverToBoxAdapter(child: _description(s, item)),
                            if (item.genres.isNotEmpty)
                              SliverToBoxAdapter(child: _genres(item)),
                            if ((_details?.related ?? const []).isNotEmpty)
                              SliverToBoxAdapter(child: _related(s)),
                            SliverToBoxAdapter(
                              child: _chaptersHeader(s, chapters),
                            ),
                            if (_details == null)
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.all(40),
                                  child: Center(
                                    child: CircularProgressIndicator(
                                      color: _accent,
                                    ),
                                  ),
                                ),
                              )
                            else if (_grid)
                              SliverPadding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  4,
                                  16,
                                  8,
                                ),
                                sliver: SliverGrid.builder(
                                  gridDelegate:
                                      const SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: 4,
                                        crossAxisSpacing: 10,
                                        mainAxisSpacing: 10,
                                        childAspectRatio: 1.5,
                                      ),
                                  itemCount: visible.length,
                                  itemBuilder: (context, i) =>
                                      _chapterTile(visible[i]),
                                ),
                              )
                            else
                              SliverList.builder(
                                itemCount: visible.length,
                                itemBuilder: (context, i) => _chapterRow(
                                  s,
                                  item,
                                  visible[i],
                                  downloadedKeys.contains(visible[i].url),
                                ),
                              ),
                            const SliverToBoxAdapter(
                              child: SizedBox(height: 110),
                            ),
                          ],
                        ),
                ),
              ),
              bottomNavigationBar: _details == null || _error != null
                  ? null
                  : _bottomBar(s, item, fav),
            );
          },
        );
      },
    );
  }

  /// بطاقة «الإكمال من حيث توقفت» البارزة: الفصل والصفحة ونسبة
  /// التقدم، وضغطة تنقل مباشرة لموضع التوقف. تظهر فقط عند وجود
  /// تقدم قراءة فعلي لهذا العمل.
  Widget _continueCard(S s, AppDb db, MangaItem item) {
    if (_details == null) return const SizedBox.shrink();
    return StreamBuilder<List<HistoryRow>>(
      stream: db.watchHistory(),
      builder: (context, snap) {
        final history = (snap.data ?? [])
            .where((h) => h.mangaKey == item.key)
            .firstOrNull;
        if (history == null) return const SizedBox.shrink();
        final chapters = _details!.chapters;
        final match =
            chapters.where((c) => c.url == history.chapterUrl).firstOrNull ??
            chapters
                .where((c) => c.number == history.chapterNumber)
                .firstOrNull;
        final chapterLabel = history.chapterNumber % 1 == 0
            ? history.chapterNumber.toStringAsFixed(0)
            : history.chapterNumber.toString();
        final pageProgress = history.totalPages > 0
            ? ((history.lastPage + 1) / history.totalPages).clamp(0.0, 1.0)
            : null;
        // نسبة عامة: موضع الفصل الحالي من كل الفصول.
        final overall = chapters.isEmpty || match == null
            ? null
            : ((chapters.length -
                          chapters.indexWhere((c) => c.url == match.url)) /
                      chapters.length)
                  .clamp(0.0, 1.0);
        final percent = pageProgress ?? overall;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
          child: Pressable(
            onTap: match == null
                ? _read
                : () => _openReader(match, startPage: history.lastPage),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: AlignmentDirectional.centerStart,
                  end: AlignmentDirectional.centerEnd,
                  colors: [_accent, _accent.withValues(alpha: 0.72)],
                ),
                borderRadius: BorderRadius.circular(22),
                boxShadow: [
                  BoxShadow(
                    color: _accent.withValues(alpha: 0.35),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: _onAccent.withValues(alpha: 0.16),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.play_arrow_rounded,
                      color: _onAccent,
                      size: 30,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.ar
                              ? 'الإكمال من حيث توقفت'
                              : 'Continue where you left off',
                          style: TextStyle(
                            color: _onAccent,
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          s.ar
                              ? 'فصل $chapterLabel — صفحة ${history.lastPage + 1}${history.totalPages > 0 ? ' من ${history.totalPages}' : ''}${percent != null ? ' • ${(percent * 100).round()}٪' : ''}'
                              : 'Chapter $chapterLabel — page ${history.lastPage + 1}${history.totalPages > 0 ? ' of ${history.totalPages}' : ''}${percent != null ? ' • ${(percent * 100).round()}%' : ''}',
                          style: TextStyle(
                            color: _onAccent.withValues(alpha: 0.85),
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (percent != null) ...[
                          const SizedBox(height: 9),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: LinearProgressIndicator(
                              value: percent,
                              minHeight: 6,
                              backgroundColor: _onAccent.withValues(
                                alpha: 0.25,
                              ),
                              valueColor: AlwaysStoppedAnimation(_onAccent),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Icon(
                    Icons.arrow_forward_ios_rounded,
                    color: _onAccent.withValues(alpha: 0.8),
                    size: 18,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _errorBody(S s, MangaItem item) {
    return Column(
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(context),
          ),
        ),
        Expanded(
          child: EmptyState(
            icon: _error == 'captcha'
                ? Icons.verified_user_outlined
                : Icons.cloud_off_rounded,
            text: _error == 'captcha'
                ? '${s.captchaNeeded} (${item.sourceId})'
                : _error!,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 32),
          child: Pressable(
            onTap: () async {
              if (_error == 'captcha') {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => CaptchaScreen(sourceId: item.sourceId),
                  ),
                );
              }
              setState(() => _error = null);
              _load();
            },
            child: GlassPill(
              active: true,
              tint: _accent,
              padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 13),
              child: Text(
                _error == 'captcha'
                    ? s.verify
                    : (s.ar ? 'إعادة المحاولة' : 'Retry'),
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _topBar(S s, SourceConfig? config) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(context),
          ),
          const Spacer(),
          if (!_isLocal)
            IconButton(
              icon: const Icon(Icons.download_rounded),
              tooltip: s.ar ? 'حفظ المانجا' : 'Save manga',
              onPressed: _details == null ? null : _saveDialog,
            ),
          IconButton(
            icon: const Icon(Icons.share_rounded),
            tooltip: s.ar ? 'مشاركة' : 'Share',
            onPressed: () => _menu('share'),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded),
            onSelected: _menu,
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'edit',
                child: Text(s.ar ? 'تعديل' : 'Edit'),
              ),
              if (!_isLocal) ...[
                PopupMenuItem(
                  value: 'similar',
                  child: Text(s.ar ? 'ابحث عن متشابه' : 'Find similar'),
                ),
                PopupMenuItem(
                  value: 'alternatives',
                  child: Text(s.ar ? 'بدائل' : 'Alternatives'),
                ),
                PopupMenuItem(
                  value: 'browser',
                  child: Text(s.ar ? 'الفتح في المتصفح' : 'Open in browser'),
                ),
                PopupMenuItem(
                  value: 'replace',
                  child: Text(s.ar ? 'استبدال المصدر' : 'Replace source'),
                ),
              ],
              PopupMenuItem(
                value: 'shortcut',
                child: Text(s.ar ? 'إنشاء اختصار…' : 'Create shortcut…'),
              ),
              PopupMenuItem(
                value: 'hide',
                child: Text(s.ar ? 'إخفاء/إظهار العمل' : 'Hide/unhide title'),
              ),
              PopupMenuItem(
                value: 'playlist',
                child: Text(
                  s.ar ? 'أضف إلى قائمة قراءة' : 'Add to reading list',
                ),
              ),
              PopupMenuItem(
                value: 'rating',
                child: Text(s.ar ? 'تقييمي ومراجعتي' : 'My rating & review'),
              ),
              if (!_isLocal)
                PopupMenuItem(
                  value: 'export',
                  child: Text(s.ar ? 'تصدير PDF / CBZ' : 'Export PDF / CBZ'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _header(S s, AppDb db, MangaItem item, bool fav) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Pressable(
            onTap: _zoomCover,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: SizedBox(
                width: 128,
                height: 184,
                child: CoverImage(
                  url: item.coverUrl,
                  referer: item.url,
                  width: 128,
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  style: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 12),
                Pressable(
                  onTap: () => _toggleFavourite(fav),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: fav ? _accent : _accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          fav
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          size: 18,
                          color: fav ? _onAccent : _accent,
                        ),
                        const SizedBox(width: 7),
                        Text(
                          fav ? s.removeFav : s.addFav,
                          style: TextStyle(
                            color: fav ? _onAccent : _accent,
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                _categoryChips(s, db, item),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _categoryChips(S s, AppDb db, MangaItem item) {
    return StreamBuilder<List<CategoryRow>>(
      stream: db.watchCategories(),
      builder: (context, catSnap) {
        final cats = catSnap.data ?? [];
        if (cats.isEmpty) return const SizedBox.shrink();
        return StreamBuilder<List<CategoryMangaRow>>(
          stream: db.watchCategoryLinks(),
          builder: (context, linkSnap) {
            final links = linkSnap.data ?? [];
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in cats)
                  Builder(
                    builder: (context) {
                      final inside = links.any(
                        (l) => l.categoryId == c.id && l.mangaKey == item.key,
                      );
                      return Pressable(
                        onTap: () async {
                          await db.upsertManga(
                            key: item.key,
                            sourceId: item.sourceId,
                            url: item.url,
                            title: item.title,
                            coverUrl: item.coverUrl,
                            favourite: true,
                          );
                          await db.setMangaInCategory(c.id, item.key, !inside);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: inside
                                ? _accent
                                : _accent.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                inside
                                    ? Icons.check_rounded
                                    : Icons.add_rounded,
                                size: 15,
                                color: inside ? _onAccent : _accent,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                c.name,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: inside ? _onAccent : _accent,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _infoCard(S s, SourceConfig? config, MangaItem item) {
    final chapters = _details?.chapters ?? const <ChapterItem>[];
    final latest = chapters.isEmpty ? null : chapters.first;
    Widget row(String label, Widget value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 92,
            child: Text(
              label,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 13.5,
              ),
            ),
          ),
          Expanded(child: value),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
      child: Glass(
        radius: 20,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Column(
          children: [
            row(
              s.ar ? 'المصدر' : 'Source',
              Row(
                children: [
                  if (config != null) ...[
                    SourceIcon(config: config, size: 26),
                    const SizedBox(width: 8),
                  ],
                  Text(
                    _isLocal
                        ? (s.ar ? 'في الجهاز' : 'On device')
                        : (config?.name ?? item.sourceId),
                  ),
                ],
              ),
            ),
            if (item.language != null)
              row(s.ar ? 'الترجمة' : 'Language', Text(item.language!)),
            if (item.rating != null)
              row(
                s.ar ? 'التقييم' : 'Rating',
                Row(
                  children: [
                    for (var i = 1; i <= 5; i++)
                      Icon(
                        item.rating! >= i
                            ? Icons.star_rounded
                            : (item.rating! >= i - 0.5
                                  ? Icons.star_half_rounded
                                  : Icons.star_border_rounded),
                        size: 19,
                        color: _accent,
                      ),
                    const SizedBox(width: 6),
                    Text(item.rating!.toStringAsFixed(1)),
                  ],
                ),
              ),
            if (item.status != null)
              row(s.ar ? 'الحالة' : 'Status', Text(item.status!)),
            row(
              s.chapters,
              Text(
                _details == null
                    ? '…'
                    : '${chapters.length}${latest?.dateText != null ? ' — ${latest!.dateText}' : ''}',
              ),
            ),
            FutureBuilder<MangaRow?>(
              future: ref.read(dbProvider).mangaByKey(item.key),
              builder: (context, snap) {
                final rowData = snap.data;
                if (rowData == null ||
                    (rowData.personalRating == 0 &&
                        rowData.personalReview.isEmpty)) {
                  return const SizedBox.shrink();
                }
                return row(
                  s.ar ? 'تقييمي' : 'My rating',
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (rowData.personalRating > 0)
                        Row(
                          children: [
                            for (var i = 1; i <= 5; i++)
                              Icon(
                                rowData.personalRating >= i
                                    ? Icons.star_rounded
                                    : Icons.star_border_rounded,
                                size: 19,
                                color: _accent,
                              ),
                          ],
                        ),
                      if (rowData.personalReview.isNotEmpty)
                        Text(
                          rowData.personalReview,
                          style: const TextStyle(height: 1.5),
                        ),
                    ],
                  ),
                );
              },
            ),
            if (chapters.isNotEmpty)
              FutureBuilder<(HistoryRow?, int)>(
                future: () async {
                  final db = ref.read(dbProvider);
                  final history = await db.historyFor(item.key);
                  final days = await db.select(db.readingDayRows).get();
                  final cutoff = DateTime.now().subtract(
                    const Duration(days: 14),
                  );
                  var recent = 0;
                  for (final d in days) {
                    final parsed = DateTime.tryParse(d.day);
                    if (parsed != null && !parsed.isBefore(cutoff)) {
                      recent += d.chaptersRead;
                    }
                  }
                  return (history, recent);
                }(),
                builder: (context, snap) {
                  final data = snap.data;
                  if (data == null) return const SizedBox.shrink();
                  final estimate = estimateFinish(
                    totalChapters: chapters.length,
                    currentChapter: data.$1?.chapterNumber ?? 0,
                    chaptersReadRecent: data.$2,
                  );
                  if (estimate == null) return const SizedBox.shrink();
                  final text = estimate.remainingChapters == 0
                      ? (s.ar
                            ? 'أنهيت كل الفصول الحالية'
                            : 'You finished all current chapters')
                      : (s.ar
                            ? 'باقي ${estimate.remainingChapters} فصل — بسرعتك (${estimate.chaptersPerDay.toStringAsFixed(1)}/يوم) تنهيه في نحو ${estimate.days.ceil()} يوم'
                            : '${estimate.remainingChapters} chapters left — at your pace (${estimate.chaptersPerDay.toStringAsFixed(1)}/day) about ${estimate.days.ceil()} days');
                  return row(
                    s.ar ? 'وقت الإنهاء' : 'Time to finish',
                    Text(text),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _description(S s, MangaItem item) {
    final desc = item.description!;
    final long = desc.length > 220;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            s.ar ? 'وصف' : 'Description',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            desc,
            maxLines: _descExpanded || !long ? null : 4,
            overflow: _descExpanded || !long
                ? TextOverflow.visible
                : TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14.5, height: 1.6),
          ),
          if (long)
            TextButton(
              onPressed: () => setState(() => _descExpanded = !_descExpanded),
              child: Text(
                _descExpanded
                    ? (s.ar ? 'أقل' : 'Less')
                    : (s.ar ? 'المزيد' : 'More'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _genres(MangaItem item) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final g in item.genres)
            Pressable(
              onTap: _isLocal ? null : () => _searchInSource(g),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  border: Border.all(color: _accent.withValues(alpha: 0.5)),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  g,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _related(S s) {
    final related = _details!.related;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 0, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  s.ar ? 'المانجا ذات الصلة' : 'Related manga',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => Scaffold(
                      appBar: AppBar(
                        title: Text(
                          s.ar ? 'المانجا ذات الصلة' : 'Related manga',
                        ),
                      ),
                      body: GridView.builder(
                        padding: const EdgeInsets.all(16),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 3,
                              crossAxisSpacing: 12,
                              mainAxisSpacing: 16,
                              childAspectRatio: 0.52,
                            ),
                        itemCount: related.length,
                        itemBuilder: (context, i) => MangaCard(
                          item: related[i],
                          onTap: () => openDetail(context, related[i]),
                        ),
                      ),
                    ),
                  ),
                ),
                child: Text(s.ar ? 'اظهر الكل' : 'Show all'),
              ),
            ],
          ),
          SizedBox(
            height: 190,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: related.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, i) => SizedBox(
                width: 104,
                child: MangaCard(
                  item: related[i],
                  onTap: () => openDetail(context, related[i]),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chaptersHeader(S s, List<ChapterItem> chapters) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 12, 6),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${s.chapters} (${chapters.length})',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (_selected.isNotEmpty)
                TextButton(
                  onPressed: () => setState(_selected.clear),
                  child: Text(
                    s.ar
                        ? 'إلغاء التحديد (${_selected.length})'
                        : 'Clear (${_selected.length})',
                  ),
                ),
              IconButton(
                icon: Icon(
                  _ascending
                      ? Icons.arrow_upward_rounded
                      : Icons.arrow_downward_rounded,
                ),
                tooltip: s.ar ? 'ترتيب الفصول' : 'Chapter order',
                onPressed: () => setState(() => _ascending = !_ascending),
              ),
              IconButton(
                icon: Icon(
                  _grid ? Icons.view_list_rounded : Icons.grid_view_rounded,
                ),
                tooltip: s.ar ? 'عرض شبكي/قائمة' : 'Grid/list',
                onPressed: () => setState(() => _grid = !_grid),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 8, top: 4),
            child: Glass(
              radius: 999,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                onChanged: (v) => setState(() => _chapterQuery = v),
                keyboardType: TextInputType.text,
                decoration: InputDecoration(
                  hintText: s.ar
                      ? 'ابحث أو اقفز لرقم فصل…'
                      : 'Search or jump to chapter…',
                  border: InputBorder.none,
                  icon: Icon(Icons.search_rounded, color: _accent),
                ),
              ),
            ),
          ),
          Builder(
            builder: (context) {
              final analysis = analyzeChapters(chapters);
              if (!analysis.hasIssues) return const SizedBox.shrink();
              final parts = <String>[
                if (analysis.missing.isNotEmpty)
                  s.ar
                      ? 'فصول ناقصة: ${analysis.missing.take(20).join('، ')}${analysis.missing.length > 20 ? '…' : ''}'
                      : 'Missing: ${analysis.missing.take(20).join(', ')}${analysis.missing.length > 20 ? '…' : ''}',
                if (analysis.duplicates.isNotEmpty)
                  s.ar
                      ? 'فصول مكررة: ${analysis.duplicates.map((n) => n % 1 == 0 ? n.toStringAsFixed(0) : n).join('، ')}'
                      : 'Duplicates: ${analysis.duplicates.join(', ')}',
              ];
              return Padding(
                padding: const EdgeInsetsDirectional.only(end: 8, top: 10),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFF9F0A).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.warning_amber_rounded,
                        color: Color(0xFFFF9F0A),
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          parts.join(' — '),
                          style: const TextStyle(fontSize: 13.5, height: 1.5),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _chapterTile(ChapterItem ch) {
    final selected = _selected.contains(ch.url);
    return Pressable(
      onTap: () => _selected.isEmpty
          ? _openReader(ch)
          : setState(
              () => selected ? _selected.remove(ch.url) : _selected.add(ch.url),
            ),
      onLongPress: () => setState(
        () => selected ? _selected.remove(ch.url) : _selected.add(ch.url),
      ),
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? _accent : _accent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          ch.number % 1 == 0
              ? ch.number.toStringAsFixed(0)
              : ch.number.toString(),
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: selected ? _onAccent : _accent,
          ),
        ),
      ),
    );
  }

  Widget _chapterRow(S s, MangaItem item, ChapterItem ch, bool done) {
    final selected = _selected.contains(ch.url);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Glass(
        radius: 18,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: [
            if (selected)
              Padding(
                padding: EdgeInsetsDirectional.only(end: 10),
                child: Icon(Icons.check_circle_rounded, color: _accent),
              ),
            Expanded(
              child: Pressable(
                onTap: () => _selected.isEmpty
                    ? _openReader(ch)
                    : setState(() => _selected.remove(ch.url)),
                onLongPress: () => setState(
                  () => selected
                      ? _selected.remove(ch.url)
                      : _selected.add(ch.url),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ch.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (ch.dateText != null && ch.dateText!.isNotEmpty)
                        Text(
                          ch.dateText!,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.grey,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (!_isLocal)
              Builder(
                builder: (context) {
                  final prog = _downloadProgress[ch.url];
                  if (prog != null) {
                    return SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        value: prog,
                        strokeWidth: 2.4,
                        color: _accent,
                      ),
                    );
                  }
                  return IconButton(
                    icon: Icon(
                      done
                          ? Icons.download_done_rounded
                          : Icons.download_rounded,
                      color: _accent,
                      size: 21,
                    ),
                    tooltip: s.download,
                    onPressed: done ? null : () => _download(ch),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _bottomBar(S s, MangaItem item, bool fav) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Glass(
          radius: 28,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              IconButton(
                icon: Icon(
                  _grid ? Icons.view_list_rounded : Icons.grid_view_rounded,
                ),
                tooltip: s.ar ? 'عرض شبكي/قائمة' : 'Grid/list',
                onPressed: () => setState(() => _grid = !_grid),
              ),
              IconButton(
                icon: Icon(
                  fav ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
                ),
                color: _accent,
                tooltip: s.favourites,
                onPressed: () => _toggleFavourite(fav),
              ),
              const Spacer(),
              Pressable(
                onTap: _read,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 34,
                    vertical: 13,
                  ),
                  decoration: BoxDecoration(
                    color: _accent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    s.ar ? 'إقرأ' : 'Read',
                    style: TextStyle(
                      color: _onAccent,
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                    ),
                  ),
                ),
              ),
              PopupMenuButton<String>(
                icon: const Icon(Icons.keyboard_arrow_down_rounded),
                onSelected: (v) {
                  final chapters = _details!.chapters;
                  if (chapters.isEmpty) return;
                  if (v == 'first') _openReader(chapters.last);
                  if (v == 'latest') _openReader(chapters.first);
                  if (v == 'continue') _read();
                },
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: 'continue',
                    child: Text(s.ar ? 'أكمل من موضعي' : 'Continue'),
                  ),
                  PopupMenuItem(
                    value: 'first',
                    child: Text(s.ar ? 'من أول فصل' : 'From first chapter'),
                  ),
                  PopupMenuItem(
                    value: 'latest',
                    child: Text(s.ar ? 'أحدث فصل' : 'Latest chapter'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
