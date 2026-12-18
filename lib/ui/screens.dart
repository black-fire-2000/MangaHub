import 'dart:async';
import 'dart:convert';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/models.dart';
import '../core/settings.dart';
import '../data/db.dart';
import '../data/local_import.dart';
import '../data/stats_logic.dart';
import '../data/services.dart';
import '../main.dart' show dbProvider;
import '../sources/engine.dart';
import '../sources/html_source.dart' show kUserAgent, mergeCookieHeaders;
import '../sources/sources_store.dart';
import '../sources/source.dart';
import 'detail_ui.dart';
import 'features_ui.dart';
import 'lock_ui.dart';
import 'playlists_ui.dart';
import 'reader.dart';
import 'sources_ui.dart';
import 'widgets.dart';

void openDetail(BuildContext context, MangaItem item) {
  Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => DetailScreen(item: item)),
  );
}

String sourceName(List<SourceConfig> sources, String id) =>
    sourceConfigById(sources, id)?.name ?? id;

Widget mangaGrid(List<MangaItem> items, BuildContext context) {
  return GridView.builder(
    physics: const BouncingScrollPhysics(),
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 3,
      crossAxisSpacing: 12,
      mainAxisSpacing: 16,
      childAspectRatio: 0.52,
    ),
    itemCount: items.length,
    itemBuilder: (_, i) => StaggerIn(
      index: i,
      child: MangaCard(
        item: items[i],
        onTap: () => openDetail(context, items[i]),
      ),
    ),
  );
}

(String, Color) healthLabel(S s, AppSettings settings, SourceConfig c) {
  final raw = settings.sourceHealth[c.id]?.split('|').first;
  return switch (raw) {
    'ok' => (s.sourceOk, const Color(0xFF30D158)),
    'captcha' => (s.captchaNeeded, const Color(0xFFFF9F0A)),
    'down' => (s.sourceDown, const Color(0xFFFF453A)),
    _ => (s.ar ? 'لم يُفحص بعد' : 'Not checked yet', Colors.grey),
  };
}

// ───────────────────────── الاستكشاف: مصادر المستخدم ─────────────────────────
class ExploreScreen extends ConsumerWidget {
  const ExploreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final s = S(settings.arabic);
    final sources = ref.watch(userSourcesProvider);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: Row(
            children: [
              Expanded(
                child: Pressable(
                  onTap: () => showSourcesMenu(context, ref),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    decoration: BoxDecoration(
                      color: calmBlue,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          Icons.add_rounded,
                          color: Colors.white,
                          size: 21,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          s.ar ? 'إضافة مصدر' : 'Add source',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (sources.any(
          (c) =>
              c.enabled &&
              (settings.sourceHealth[c.id] ?? '').split('|').first != 'ok' &&
              (settings.sourceHealth[c.id] ?? '').isNotEmpty,
        ))
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.errorContainer
                    .withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      s.ar
                          ? 'مصادر متعثرة: ${sources.where((c) => c.enabled && (settings.sourceHealth[c.id] ?? '').split('|').first != 'ok' && (settings.sourceHealth[c.id] ?? '').isNotEmpty).map((c) => c.name).join('، ')} — قد يكون الرابط تغيّر أو أماكن السحب تحتاج تحديثًا.'
                          : 'Sources struggling — link may have changed or scraping rules need an update.',
                      style: const TextStyle(height: 1.5),
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      final degraded = await runSourceHealthCheck(
                        ref,
                        force: true,
                      );
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              degraded.isEmpty
                                  ? (s.ar
                                        ? 'كل المصادر سليمة الآن'
                                        : 'All sources healthy now')
                                  : (s.ar
                                        ? 'ما زالت متعثرة: ${degraded.join('، ')}'
                                        : 'Still struggling: ${degraded.join(', ')}'),
                            ),
                          ),
                        );
                      }
                    },
                    child: Text(s.ar ? 'فحص الآن' : 'Check now'),
                  ),
                ],
              ),
            ),
          ),
        Expanded(
          child: sources.isEmpty
              ? EmptyState(
                  icon: Icons.travel_explore_rounded,
                  text: s.ar
                      ? 'لا مصادر بعد. التطبيق لا يحتوي مصادر مدمجة — أضف مصدرك بيدك أو استورد ملف JSON من زر «إضافة مصدر».'
                      : 'No sources yet. The app bundles none — add yours manually or import a JSON file.',
                )
              : GridView.builder(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 120),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    childAspectRatio: 0.82,
                  ),
                  itemCount: sources.length,
                  itemBuilder: (context, i) {
                    final c = sources[i];
                    final (label, color) = c.enabled
                        ? healthLabel(s, settings, c)
                        : (s.ar ? 'معطّل' : 'Disabled', Colors.grey);
                    return StaggerIn(
                      index: i,
                      child: Glass(
                        radius: 24,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 14,
                        ),
                        child: Pressable(
                          onTap: c.enabled
                              ? () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        SourceBrowseScreen(config: c),
                                  ),
                                )
                              : () => showSourceActions(context, ref, c),
                          child: GestureDetector(
                            onLongPress: () => showSourceActions(
                              context,
                              ref,
                              c,
                              onReport: (src) async {
                                await reportSourceLocally(
                                  ref,
                                  src,
                                  'reported in app',
                                );
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        s.ar
                                            ? 'حُفظ البلاغ محليًا في لوحة التحكم'
                                            : 'Report saved locally',
                                      ),
                                    ),
                                  );
                                }
                              },
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Opacity(
                                  opacity: c.enabled ? 1 : 0.45,
                                  child: SourceIcon(config: c, size: 56),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  c.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 8,
                                      height: 8,
                                      decoration: BoxDecoration(
                                        color: color,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: color,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

// ───────────────────────── تصفح مصدر واحد ─────────────────────────
class SourceBrowseScreen extends ConsumerStatefulWidget {
  final SourceConfig config;
  final String? initialQuery;
  const SourceBrowseScreen({
    super.key,
    required this.config,
    this.initialQuery,
  });
  @override
  ConsumerState<SourceBrowseScreen> createState() => _SourceBrowseScreenState();
}

class _SourceBrowseScreenState extends ConsumerState<SourceBrowseScreen> {
  final _controller = TextEditingController();
  Timer? _debounce;
  Future<List<MangaItem>>? _future;
  String _query = '';
  // فلاتر بحث متقدمة (تُطبق على ما يوفره المصدر)
  String _filterGenre = '';
  int _filterStatus = 0; // 0 الكل، 1 مستمرة، 2 مكتملة
  int _filterYear = 0;
  int _filterMinChapters = 0;
  double _filterMinRating = 0;
  bool get _filtersActive =>
      _filterGenre.isNotEmpty ||
      _filterStatus != 0 ||
      _filterYear != 0 ||
      _filterMinChapters != 0 ||
      _filterMinRating != 0;

  List<MangaItem> _applyFilters(List<MangaItem> items) {
    if (!_filtersActive) return items;
    return items.where((it) {
      if (_filterGenre.isNotEmpty &&
          !it.genres.any(
            (g) => g.toLowerCase().contains(_filterGenre.toLowerCase()),
          ) &&
          !it.title.toLowerCase().contains(_filterGenre.toLowerCase())) {
        return false;
      }
      if (_filterStatus != 0) {
        final status = (it.status ?? '').toLowerCase();
        final ongoing =
            status.contains('مستمر') ||
            status.contains('ongoing') ||
            status.contains('publishing');
        final completed =
            status.contains('مكتمل') ||
            status.contains('completed') ||
            status.contains('finished');
        if (_filterStatus == 1 && !ongoing) return false;
        if (_filterStatus == 2 && !completed) return false;
      }
      if (_filterYear != 0 && it.year != _filterYear) return false;
      if (_filterMinChapters != 0) {
        final latest = parseChapterNumber(it.latestChapter ?? '');
        if (latest < _filterMinChapters) return false;
      }
      if (_filterMinRating != 0 &&
          (it.rating == null || it.rating! < _filterMinRating)) {
        return false;
      }
      return true;
    }).toList();
  }

  Future<void> _filtersDialog(S s) async {
    final genreController = TextEditingController(text: _filterGenre);
    final yearController = TextEditingController(
      text: _filterYear == 0 ? '' : '$_filterYear',
    );
    var status = _filterStatus;
    var minChapters = _filterMinChapters;
    var minRating = _filterMinRating;
    final applied = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(s.ar ? 'بحث متقدم' : 'Advanced search'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: genreController,
                  decoration: InputDecoration(
                    labelText: s.ar ? 'تصنيف' : 'Genre',
                    hintText: s.ar ? 'أكشن، خيال…' : 'Action, fantasy…',
                  ),
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<int>(
                  initialValue: status,
                  decoration: InputDecoration(
                    labelText: s.ar ? 'الحالة' : 'Status',
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 0,
                      child: Text(s.ar ? 'الكل' : 'All'),
                    ),
                    DropdownMenuItem(
                      value: 1,
                      child: Text(s.ar ? 'مستمرة' : 'Ongoing'),
                    ),
                    DropdownMenuItem(
                      value: 2,
                      child: Text(s.ar ? 'مكتملة' : 'Completed'),
                    ),
                  ],
                  onChanged: (v) => setLocal(() => status = v ?? 0),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: yearController,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: s.ar ? 'سنة الإصدار' : 'Release year',
                    hintText: '2024',
                  ),
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<int>(
                  initialValue: minChapters,
                  decoration: InputDecoration(
                    labelText: s.ar ? 'أقل عدد فصول' : 'Minimum chapters',
                  ),
                  items: [
                    for (final v in [0, 10, 50, 100, 300])
                      DropdownMenuItem(
                        value: v,
                        child: Text(
                          v == 0 ? (s.ar ? 'بلا حد' : 'No minimum') : '$v+',
                        ),
                      ),
                  ],
                  onChanged: (v) => setLocal(() => minChapters = v ?? 0),
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<double>(
                  initialValue: minRating,
                  decoration: InputDecoration(
                    labelText: s.ar ? 'أقل تقييم' : 'Minimum rating',
                  ),
                  items: [
                    for (final v in [0.0, 3.0, 4.0, 4.5])
                      DropdownMenuItem(
                        value: v,
                        child: Text(
                          v == 0 ? (s.ar ? 'بلا حد' : 'No minimum') : '$v+',
                        ),
                      ),
                  ],
                  onChanged: (v) => setLocal(() => minRating = v ?? 0),
                ),
                const SizedBox(height: 12),
                Text(
                  s.ar
                      ? 'تُطبق الفلاتر على البيانات التي يوفرها هذا المصدر في قوائمه؛ عمل بلا سنة/تقييم معروف يُستبعد عند تفعيل فلترهما.'
                      : 'Filters apply to data this source provides in its lists; titles without a known year/rating are excluded when those filters are on.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: Colors.grey.shade500,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                setState(() {
                  _filterGenre = '';
                  _filterStatus = 0;
                  _filterYear = 0;
                  _filterMinChapters = 0;
                  _filterMinRating = 0;
                });
                Navigator.pop(ctx, false);
              },
              child: Text(s.ar ? 'مسح الفلاتر' : 'Clear filters'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.ar ? 'تطبيق' : 'Apply'),
            ),
          ],
        ),
      ),
    );
    if (applied == true && mounted) {
      setState(() {
        _filterGenre = genreController.text.trim();
        _filterStatus = status;
        _filterYear = int.tryParse(yearController.text.trim()) ?? 0;
        _filterMinChapters = minChapters;
        _filterMinRating = minRating;
      });
      // بحث بالتصنيف داخل المصدر نفسه إن كُتب ولم يوجد بحث حالي.
      if (_filterGenre.isNotEmpty && _query.isEmpty) {
        _controller.text = _filterGenre;
        _search(_filterGenre);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.initialQuery != null && widget.initialQuery!.isNotEmpty) {
      _controller.text = widget.initialQuery!;
      _query = widget.initialQuery!;
      _future = ref
          .read(engineProvider)
          .searchIn(widget.config, widget.initialQuery!);
    } else {
      _loadLatest();
    }
  }

  void _loadLatest() {
    _future = ref.read(engineProvider).latestOf(widget.config);
  }

  void _search(String q) {
    final query = q.trim();
    setState(() {
      _query = query;
      _future = query.isEmpty
          ? ref.read(engineProvider).latestOf(widget.config)
          : ref.read(engineProvider).searchIn(widget.config, query);
    });
    if (query.isNotEmpty) {
      ref
          .read(settingsProvider.notifier)
          .addSearchHistory(widget.config.id, query);
    }
  }

  void _onChanged(String q) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 650), () {
      if (mounted) _search(q);
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final s = S(settings.arabic);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final history = settings.searchHistory[widget.config.id] ?? [];
    return Scaffold(
      body: GlowBackground(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.arrow_back_rounded),
                      onPressed: () => Navigator.pop(context),
                    ),
                    SourceIcon(config: widget.config, size: 40),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        widget.config.name,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        Icons.tune_rounded,
                        color: _filtersActive ? calmBlue : null,
                      ),
                      tooltip: s.ar ? 'بحث متقدم' : 'Advanced search',
                      onPressed: () => _filtersDialog(s),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                child: Glass(
                  radius: 999,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    controller: _controller,
                    onChanged: _onChanged,
                    onSubmitted: _search,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: s.searchHint,
                      border: InputBorder.none,
                      icon: Icon(Icons.search_rounded, color: calmBlue),
                    ),
                    style: TextStyle(
                      color: dark ? Colors.white : Colors.black87,
                      fontSize: 16,
                    ),
                  ),
                ),
              ),
              if (_query.isEmpty && history.isNotEmpty)
                SizedBox(
                  height: 42,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      for (final h in history)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(end: 8),
                          child: Pressable(
                            onTap: () {
                              _controller.text = h;
                              _search(h);
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: calmBlue.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.history_rounded,
                                    size: 15,
                                    color: calmBlue,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    h,
                                    style: TextStyle(
                                      color: calmBlue,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: FutureBuilder<List<MangaItem>>(
                  future: _future,
                  builder: (context, snap) {
                    if (snap.connectionState == ConnectionState.waiting) {
                      return Center(
                        child: CircularProgressIndicator(color: calmBlue),
                      );
                    }
                    if (snap.hasError) {
                      final e = snap.error;
                      final captcha = e is SourceFailure && e.captcha;
                      return Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          EmptyState(
                            icon: captcha
                                ? Icons.verified_user_outlined
                                : Icons.cloud_off_rounded,
                            text: captcha
                                ? '${s.captchaNeeded} (${widget.config.name})'
                                : s.sourceDown,
                          ),
                          if (captcha)
                            Pressable(
                              onTap: () async {
                                await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => CaptchaScreen(
                                      sourceId: widget.config.id,
                                    ),
                                  ),
                                );
                                setState(_loadLatest);
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 26,
                                  vertical: 13,
                                ),
                                decoration: BoxDecoration(
                                  color: calmBlue,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  s.verify,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            )
                          else
                            Pressable(
                              onTap: () => setState(_loadLatest),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 22,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: calmBlue,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  s.retry,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      );
                    }
                    final allItems = snap.data ?? [];
                    return StreamBuilder<List<MangaRow>>(
                      stream: ref.watch(dbProvider).watchHidden(),
                      builder: (context, hiddenSnap) {
                        final hiddenKeys = (hiddenSnap.data ?? [])
                            .map((r) => r.key)
                            .toSet();
                        final items = _applyFilters(
                          allItems
                              .where((it) => !hiddenKeys.contains(it.key))
                              .toList(),
                        );
                        if (items.isEmpty) {
                          return EmptyState(
                            icon: Icons.search_off_rounded,
                            text: s.noResults,
                          );
                        }
                        return RefreshIndicator(
                          color: calmBlue,
                          onRefresh: () async =>
                              setState(() => _search(_query)),
                          child: mangaGrid(items, context),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ───────────────────────── المكتبة ─────────────────────────
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});
  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  int _tab = 0; // 0 مفضلة، 1 منزّلة، 2 في الجهاز، 3 مخفية
  bool _hiddenUnlocked = false;
  int? _categoryId;
  String _localQuery = '';
  bool _importing = false;
  Future<List<MangaItem>>? _tasteFuture;
  String _tasteGenre = '';

  @override
  void initState() {
    super.initState();
    ref.read(dbProvider).ensureDefaultCategories();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final s = S(settings.arabic);
    final db = ref.watch(dbProvider);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Glass(
                  radius: 999,
                  padding: const EdgeInsets.all(4),
                  child: Row(
                    children: [
                      _segment(
                        s.favourites,
                        _tab == 0,
                        () => setState(() {
                          _tab = 0;
                          _hiddenUnlocked = false;
                        }),
                      ),
                      _segment(
                        s.downloaded,
                        _tab == 1,
                        () => setState(() {
                          _tab = 1;
                          _hiddenUnlocked = false;
                        }),
                      ),
                      _segment(
                        s.ar ? 'في الجهاز' : 'On device',
                        _tab == 2,
                        () => setState(() {
                          _tab = 2;
                          _hiddenUnlocked = false;
                        }),
                      ),
                      _segment(s.ar ? 'مخفية' : 'Hidden', _tab == 3, () async {
                        final ok = await authenticateUser(
                          context,
                          ref,
                          title: s.ar ? 'المكتبة المخفية' : 'Hidden library',
                        );
                        if (ok && mounted) {
                          setState(() {
                            _tab = 3;
                            _hiddenUnlocked = true;
                          });
                        }
                      }),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Glass(
                radius: 999,
                padding: const EdgeInsets.all(4),
                child: IconButton(
                  icon: Icon(Icons.playlist_play_rounded, color: calmBlue),
                  tooltip: s.ar ? 'قوائم القراءة' : 'Reading lists',
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const PlaylistsScreen()),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_tab == 0) _categoryBar(s, db),
        Expanded(
          child: switch (_tab) {
            0 => _favourites(s, db, settings),
            1 => _downloads(s, db),
            3 => _hidden(s, db),
            _ => _local(s, db),
          },
        ),
      ],
    );
  }

  Widget _segment(String label, bool active, VoidCallback onTap) {
    return Expanded(
      child: Pressable(
        onTap: onTap,
        child: GlassPill(
          active: active,
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Align(
            alignment: Alignment.center,
            child: Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 14,
                color: active ? Colors.white : null,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _categoryBar(S s, AppDb db) {
    return StreamBuilder<List<CategoryRow>>(
      stream: db.watchCategories(),
      builder: (context, snap) {
        final cats = snap.data ?? [];
        return SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              _catChip(
                s.all,
                _categoryId == null,
                () => setState(() => _categoryId = null),
              ),
              for (final c in cats)
                _catChip(
                  c.name,
                  _categoryId == c.id,
                  () => setState(() => _categoryId = c.id),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _catChip(String label, bool active, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: Pressable(
        onTap: onTap,
        child: GlassPill(
          active: active,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Align(
            alignment: Alignment.center,
            widthFactor: 1,
            child: Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 13.5,
                color: active ? Colors.white : calmBlue,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// توصيات محلية: أعمال بدأها ولم يكملها، ثم مفضلة لم يقرأها بعد.
  Widget _recommendations(S s, AppDb db, List<MangaRow> favourites) {
    return StreamBuilder<List<HistoryRow>>(
      stream: db.watchHistory(),
      builder: (context, snap) {
        final history = snap.data ?? [];
        final byKey = {for (final m in favourites) m.key: m};
        final inProgress = <MangaRow>[];
        for (final h in history) {
          final m = byKey[h.mangaKey];
          if (m != null && h.totalPages > 0 && h.lastPage < h.totalPages - 1) {
            inProgress.add(m);
          }
        }
        final readKeys = history.map((h) => h.mangaKey).toSet();
        final unread = favourites
            .where((m) => !readKeys.contains(m.key))
            .toList();
        final recs = [...inProgress, ...unread].take(10).toList();
        if (recs.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
              child: Text(
                s.recommendations,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            SizedBox(
              height: 168,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: recs.length,
                itemBuilder: (context, i) {
                  final r = recs[i];
                  final item = MangaItem(
                    sourceId: r.sourceId,
                    url: r.url,
                    title: r.title,
                    coverUrl: r.coverUrl,
                  );
                  return Padding(
                    padding: const EdgeInsetsDirectional.only(end: 12),
                    child: SizedBox(
                      width: 96,
                      child: MangaCard(
                        item: item,
                        onTap: () => openDetail(context, item),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 6),
          ],
        );
      },
    );
  }

  /// توصيات من ذوقه: بحث في مصادره عن أكثر تصنيف يقرأه.
  Future<List<MangaItem>> _fetchTaste(AppDb db) async {
    final rows = await db.select(db.mangaRows).get();
    List<String> genresOf(MangaRow r) {
      try {
        final decoded = jsonDecode(r.genres);
        if (decoded is List) {
          return decoded.map((e) => e.toString()).toList();
        }
      } catch (_) {}
      return const [];
    }

    final genre = topGenre(rows.where((r) => !r.hidden).toList(), genresOf);
    if (genre == null) return const [];
    _tasteGenre = genre.$1;
    final exclude = rows.map((r) => r.key).toSet();
    final engine = ref.read(engineProvider);
    final out = <MangaItem>[];
    final seen = <String>{};
    for (final config
        in ref.read(userSourcesProvider).where((c) => c.enabled).take(3)) {
      try {
        final results = await engine.searchIn(config, genre.$1);
        for (final item in results) {
          if (exclude.contains(item.key) || !seen.add(item.key)) continue;
          out.add(item);
          if (out.length >= 10) return out;
        }
      } catch (_) {
        // مصدر متعثر لا يوقف التوصيات.
      }
    }
    return out;
  }

  Widget _tasteRow(S s, AppDb db) {
    _tasteFuture ??= _fetchTaste(db);
    return FutureBuilder<List<MangaItem>>(
      future: _tasteFuture,
      builder: (context, snap) {
        final items = snap.data ?? [];
        if (items.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      s.ar
                          ? 'من ذوقك: $_tasteGenre'
                          : 'From your taste: $_tasteGenre',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                    tooltip: s.ar ? 'تحديث التوصيات' : 'Refresh',
                    onPressed: () =>
                        setState(() => _tasteFuture = _fetchTaste(db)),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 168,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: items.length,
                itemBuilder: (context, i) => Padding(
                  padding: const EdgeInsetsDirectional.only(end: 12),
                  child: SizedBox(
                    width: 96,
                    child: MangaCard(
                      item: items[i],
                      onTap: () => openDetail(context, items[i]),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
          ],
        );
      },
    );
  }

  Widget _sortFilterBar(S s, AppSettings settings) {
    final sortNames = s.ar
        ? ['الأحدث إضافة', 'أحدث تحديث', 'أقرب للانتهاء', 'العنوان']
        : ['Recently added', 'Latest update', 'Closest to finish', 'Title'];
    final filterNames = s.ar
        ? ['الكل', 'غير مقروء', 'قيد القراءة', 'أنهيته']
        : ['All', 'Unread', 'In progress', 'Finished'];
    Widget chip(IconData icon, String label, VoidCallback onTap) {
      return Pressable(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: calmBlue.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: calmBlue),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  color: calmBlue,
                  fontWeight: FontWeight.w700,
                  fontSize: 13.5,
                ),
              ),
            ],
          ),
        ),
      );
    }

    Future<void> pick(
      String title,
      List<String> names,
      int current,
      void Function(int) apply,
    ) async {
      final v = await showDialog<int>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < names.length; i++)
                ListTile(
                  leading: Icon(
                    i == current
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: calmBlue,
                  ),
                  title: Text(names[i]),
                  onTap: () => Navigator.pop(ctx, i),
                ),
            ],
          ),
        ),
      );
      if (v != null) apply(v);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
      child: Row(
        children: [
          chip(
            Icons.sort_rounded,
            sortNames[settings.librarySort.clamp(0, 3)],
            () => pick(
              s.ar ? 'ترتيب المكتبة' : 'Sort library',
              sortNames,
              settings.librarySort.clamp(0, 3),
              (v) {
                ref
                    .read(settingsProvider.notifier)
                    .update((st) => st.copyWith(librarySort: v));
              },
            ),
          ),
          const SizedBox(width: 8),
          chip(
            Icons.filter_alt_rounded,
            filterNames[settings.libraryFilter.clamp(0, 3)],
            () => pick(
              s.ar ? 'فلترة المكتبة' : 'Filter library',
              filterNames,
              settings.libraryFilter.clamp(0, 3),
              (v) {
                ref
                    .read(settingsProvider.notifier)
                    .update((st) => st.copyWith(libraryFilter: v));
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _favourites(S s, AppDb db, AppSettings settings) {
    return StreamBuilder<List<MangaRow>>(
      stream: db.watchFavourites(),
      builder: (context, snap) {
        final allFavourites = snap.data ?? [];
        return StreamBuilder<List<CategoryMangaRow>>(
          stream: db.watchCategoryLinks(),
          builder: (context, linkSnap) {
            return StreamBuilder<List<HistoryRow>>(
              stream: db.watchHistory(),
              builder: (context, histSnap) {
                var rows = List<MangaRow>.from(allFavourites);
                if (_categoryId != null) {
                  final keys = (linkSnap.data ?? [])
                      .where((l) => l.categoryId == _categoryId)
                      .map((l) => l.mangaKey)
                      .toSet();
                  rows = rows.where((r) => keys.contains(r.key)).toList();
                }
                if (allFavourites.isEmpty) {
                  return EmptyState(
                    icon: Icons.favorite_border_rounded,
                    text: s.emptyLibrary,
                  );
                }
                final history = {
                  for (final h in histSnap.data ?? []) h.mangaKey: h,
                };
                bool finished(MangaRow r) {
                  final h = history[r.key];
                  final known = settings.knownChapters[r.key] ?? 0;
                  return h != null &&
                      known > 0 &&
                      h.chapterNumber >= known &&
                      h.totalPages > 0 &&
                      h.lastPage >= h.totalPages - 1;
                }

                rows = switch (settings.libraryFilter) {
                  1 => rows.where((r) => !history.containsKey(r.key)).toList(),
                  2 =>
                    rows
                        .where(
                          (r) => history.containsKey(r.key) && !finished(r),
                        )
                        .toList(),
                  3 => rows.where(finished).toList(),
                  _ => rows,
                };
                double remaining(MangaRow r) {
                  final known = settings.knownChapters[r.key] ?? 0;
                  final current = history[r.key]?.chapterNumber ?? 0;
                  if (known == 0) return double.infinity;
                  return (known - current).clamp(0, 1 << 30).toDouble();
                }

                switch (settings.librarySort) {
                  case 1:
                    rows.sort(
                      (a, b) =>
                          b.lastKnownChapterAt.compareTo(a.lastKnownChapterAt),
                    );
                  case 2:
                    rows.sort((a, b) => remaining(a).compareTo(remaining(b)));
                  case 3:
                    rows.sort((a, b) => a.title.compareTo(b.title));
                  default:
                    rows.sort((a, b) => b.addedAt.compareTo(a.addedAt));
                }
                final items = rows
                    .map(
                      (r) => MangaItem(
                        sourceId: r.sourceId,
                        url: r.url,
                        title: r.title,
                        coverUrl: r.coverUrl,
                      ),
                    )
                    .toList();
                return Column(
                  children: [
                    _sortFilterBar(s, settings),
                    if (settings.recommendations && _categoryId == null) ...[
                      _recommendations(s, db, allFavourites),
                      if (!settings.batterySaver) _tasteRow(s, db),
                    ],
                    Expanded(
                      child: items.isEmpty
                          ? EmptyState(
                              icon: Icons.label_outline_rounded,
                              text: s.ar
                                  ? 'لا أعمال مطابقة لهذه الفلترة'
                                  : 'No titles match this filter',
                            )
                          : mangaGrid(items, context),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  /// المكتبة المخفية: لا تظهر إلا بعد فتح القفل والدخول لقسمها.
  Widget _hidden(S s, AppDb db) {
    if (!_hiddenUnlocked) {
      return EmptyState(
        icon: Icons.lock_rounded,
        text: s.ar ? 'مقفلة' : 'Locked',
      );
    }
    return StreamBuilder<List<MangaRow>>(
      stream: db.watchHidden(),
      builder: (context, snap) {
        final rows = snap.data ?? [];
        if (rows.isEmpty) {
          return EmptyState(
            icon: Icons.visibility_off_outlined,
            text: s.ar
                ? 'لا أعمال مخفية — أخفِ عملًا من قائمة صفحته'
                : 'No hidden titles — hide one from its page menu',
          );
        }
        return ListView.builder(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
          itemCount: rows.length,
          itemBuilder: (context, i) {
            final r = rows[i];
            final item = MangaItem(
              sourceId: r.sourceId,
              url: r.url,
              title: r.title,
              coverUrl: r.coverUrl,
            );
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Glass(
                radius: 18,
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox(
                        width: 44,
                        height: 62,
                        child: CoverImage(
                          url: r.coverUrl,
                          referer: r.url,
                          width: 44,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Pressable(
                        onTap: () => openDetail(context, item),
                        child: Text(
                          r.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.visibility_rounded, color: calmBlue),
                      tooltip: s.ar ? 'إظهار' : 'Unhide',
                      onPressed: () => db.setHidden(r.key, false),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _importArchives(S s, AppDb db) async {
    final files = await SystemBridge.pickArchiveFiles();
    if (files.isEmpty || !mounted) return;
    setState(() => _importing = true);
    final (ok, errors) = await LocalImport.importArchiveFiles(db, files);
    if (!mounted) return;
    setState(() => _importing = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          errors.isEmpty
              ? (s.ar ? 'استُورد $ok عمل' : 'Imported $ok titles')
              : errors.join('\n'),
        ),
      ),
    );
  }

  Future<void> _importFolder(S s, AppDb db) async {
    final uri = await SystemBridge.pickFolder();
    if (uri == null || !mounted) return;
    setState(() => _importing = true);
    final (ok, errors) = await LocalImport.importFolder(db, uri);
    if (!mounted) return;
    setState(() => _importing = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok > 0 && errors.isEmpty
              ? (s.ar ? 'استُورد المجلد' : 'Folder imported')
              : errors.join('\n'),
        ),
      ),
    );
  }

  /// قسم «في الجهاز»: المانجا المحلية المستوردة مع بحث واستيراد.
  Widget _local(S s, AppDb db) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
          child: Glass(
            radius: 999,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              onChanged: (v) => setState(() => _localQuery = v),
              decoration: InputDecoration(
                hintText: s.ar
                    ? 'ابحث في المانجا المحلية…'
                    : 'Search local manga…',
                border: InputBorder.none,
                icon: Icon(Icons.search_rounded, color: calmBlue),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Row(
            children: [
              Expanded(
                child: Pressable(
                  onTap: _importing ? null : () => _importArchives(s, db),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    decoration: BoxDecoration(
                      color: calmBlue,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      s.ar ? 'استيراد أرشيف CBZ/ZIP' : 'Import CBZ/ZIP',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Pressable(
                  onTap: _importing ? null : () => _importFolder(s, db),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    decoration: BoxDecoration(
                      color: calmBlue.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      s.ar ? 'استيراد مجلد' : 'Import folder',
                      style: TextStyle(
                        color: calmBlue,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_importing) LinearProgressIndicator(color: calmBlue),
        Expanded(
          child: StreamBuilder<List<MangaRow>>(
            stream: db.watchAllManga(),
            builder: (context, snap) {
              final q = _localQuery.trim().toLowerCase();
              final rows = (snap.data ?? [])
                  .where(
                    (r) =>
                        r.sourceId == LocalImport.sourceId &&
                        !r.hidden &&
                        (q.isEmpty || r.title.toLowerCase().contains(q)),
                  )
                  .toList();
              if (rows.isEmpty) {
                return EmptyState(
                  icon: Icons.folder_open_rounded,
                  text: q.isEmpty
                      ? (s.ar
                            ? 'لا مانجا محلية بعد — استورد أرشيفًا أو مجلدًا'
                            : 'No local manga yet — import an archive or folder')
                      : s.noResults,
                );
              }
              final items = rows
                  .map(
                    (r) => MangaItem(
                      sourceId: r.sourceId,
                      url: r.url,
                      title: r.title,
                      coverUrl: r.coverUrl,
                    ),
                  )
                  .toList();
              return mangaGrid(items, context);
            },
          ),
        ),
      ],
    );
  }

  Widget _downloads(S s, AppDb db) {
    return StreamBuilder<List<ChapterRow>>(
      stream: db.watchDownloaded(),
      builder: (context, snap) {
        final rows = snap.data ?? [];
        if (rows.isEmpty) {
          return EmptyState(
            icon: Icons.download_outlined,
            text: s.emptyDownloads,
          );
        }
        return StreamBuilder<List<MangaRow>>(
          stream: db.watchAllManga(),
          builder: (context, mangaSnap) {
            final byKey = {for (final m in mangaSnap.data ?? []) m.key: m};
            final visibleRows = rows
                .where((r) => !(byKey[r.mangaKey]?.hidden ?? false))
                .toList();
            if (visibleRows.isEmpty) {
              return EmptyState(
                icon: Icons.download_outlined,
                text: s.emptyDownloads,
              );
            }
            return ListView.builder(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
              itemCount: visibleRows.length,
              itemBuilder: (context, i) {
                final r = visibleRows[i];
                final m = byKey[r.mangaKey];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Glass(
                    radius: 18,
                    padding: const EdgeInsets.all(12),
                    child: Pressable(
                      onTap: () {
                        if (m == null) return;
                        final item = MangaItem(
                          sourceId: m.sourceId,
                          url: m.url,
                          title: m.title,
                          coverUrl: m.coverUrl,
                        );
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ReaderScreen(
                              args: ReaderArgs(
                                item,
                                [
                                  ChapterItem(
                                    url: r.url,
                                    title: r.title,
                                    number: r.number,
                                  ),
                                ],
                                0,
                                cbzPath: r.downloadPath,
                              ),
                            ),
                          ),
                        );
                      },
                      child: Row(
                        children: [
                          Icon(Icons.download_done_rounded, color: calmBlue),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  m?.title ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  r.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

// ───────────────────────── السجل ─────────────────────────
class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S(ref.watch(settingsProvider).arabic);
    final db = ref.watch(dbProvider);
    return StreamBuilder<List<HistoryRow>>(
      stream: db.watchHistory(),
      builder: (context, snap) {
        final rows = snap.data ?? [];
        if (rows.isEmpty) {
          return EmptyState(icon: Icons.history_rounded, text: s.emptyHistory);
        }
        return StreamBuilder<List<MangaRow>>(
          stream: db.watchAllManga(),
          builder: (context, mangaSnap) {
            final byKey = {for (final m in mangaSnap.data ?? []) m.key: m};
            final visibleRows = rows
                .where((h) => !(byKey[h.mangaKey]?.hidden ?? false))
                .toList();
            if (visibleRows.isEmpty) {
              return EmptyState(
                icon: Icons.history_rounded,
                text: s.emptyHistory,
              );
            }
            return ListView.builder(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
              itemCount: visibleRows.length,
              itemBuilder: (context, i) {
                final h = visibleRows[i];
                final m = byKey[h.mangaKey];
                if (m == null) return const SizedBox.shrink();
                final item = MangaItem(
                  sourceId: m.sourceId,
                  url: m.url,
                  title: m.title,
                  coverUrl: m.coverUrl,
                );
                final progress = h.totalPages > 0
                    ? (h.lastPage + 1) / h.totalPages
                    : 0.0;
                return StaggerIn(
                  index: i,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Glass(
                      radius: 20,
                      padding: const EdgeInsets.all(12),
                      child: Pressable(
                        onTap: () => openDetail(context, item),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: SizedBox(
                                width: 56,
                                height: 80,
                                child: CoverImage(
                                  url: m.coverUrl,
                                  referer: m.url,
                                  width: 56,
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    m.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 15,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${sourceName(ref.read(userSourcesProvider), m.sourceId)} • ${h.chapterTitle}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                  const SizedBox(height: 8),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(999),
                                    child: LinearProgressIndicator(
                                      value: progress.clamp(0, 1),
                                      minHeight: 5,
                                      backgroundColor: calmBlue.withValues(
                                        alpha: 0.15,
                                      ),
                                      valueColor: AlwaysStoppedAnimation(
                                        calmBlue,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${(progress * 100).round()}%',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: calmBlue,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

// ───────────────────────── إحصائيات (داخل الإعدادات) ─────────────────────────
class StatsScreen extends ConsumerWidget {
  const StatsScreen({super.key});

  static const _palette = [
    Color(0xFF0A84FF),
    Color(0xFF64D2FF),
    Color(0xFF30D158),
    Color(0xFFFFD60A),
    Color(0xFFFF9F0A),
    Color(0xFFFF453A),
    Color(0xFFBF5AF2),
    Color(0xFFFF375F),
    Color(0xFF5E5CE6),
    Color(0xFFAC8E68),
  ];

  String _fmt(int seconds, bool ar) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    if (h > 0) return ar ? '$h س $m د' : '${h}h ${m}m';
    if (m > 0) return ar ? '$m دقيقة' : '${m}m';
    return ar ? '$seconds ثانية' : '${seconds}s';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final s = S(settings.arabic);
    final db = ref.watch(dbProvider);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return StreamBuilder<List<MangaRow>>(
      stream: db.watchAllManga(),
      builder: (context, snap) {
        final rows =
            (snap.data ?? [])
                .where((r) => r.totalReadingSeconds > 0 && !r.hidden)
                .toList()
              ..sort(
                (a, b) =>
                    b.totalReadingSeconds.compareTo(a.totalReadingSeconds),
              );
        if (rows.isEmpty) {
          return ListView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
            children: [
              _deeperStats(context, ref, s, settings, db, rows),
              const SizedBox(height: 24),
              EmptyState(
                icon: Icons.pie_chart_outline_rounded,
                text: s.noStats,
              ),
            ],
          );
        }
        final total = rows.fold<int>(0, (a, r) => a + r.totalReadingSeconds);
        final top = rows.take(10).toList();
        return ListView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
          children: [
            FutureBuilder<int>(
              future: achievementLevel(db),
              builder: (context, lvl) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Glass(
                  radius: 22,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.emoji_events_rounded, color: calmBlue),
                      const SizedBox(width: 12),
                      Text(
                        s.ar
                            ? 'مستوى القراءة: ${lvl.data ?? 1}'
                            : 'Reading level: ${lvl.data ?? 1}',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            _deeperStats(context, ref, s, settings, db, rows),
            const SizedBox(height: 16),
            Glass(
              radius: 28,
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  SizedBox(
                    height: 230,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        PieChart(
                          PieChartData(
                            sectionsSpace: 3,
                            centerSpaceRadius: 68,
                            sections: [
                              for (var i = 0; i < top.length; i++)
                                PieChartSectionData(
                                  value: top[i].totalReadingSeconds.toDouble(),
                                  color: _palette[i % _palette.length],
                                  radius: 52,
                                  showTitle: false,
                                  borderSide: BorderSide(
                                    color: dark
                                        ? const Color(0xFF0B1220)
                                        : Colors.white,
                                    width: 2,
                                  ),
                                ),
                            ],
                          ),
                          duration: const Duration(milliseconds: 700),
                          curve: Curves.easeOutCubic,
                        ),
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _fmt(total, settings.arabic),
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              s.totalTime,
                              style: const TextStyle(fontSize: 13),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            for (var i = 0; i < top.length; i++)
              StaggerIn(
                index: i,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Glass(
                    radius: 18,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                            color: _palette[i % _palette.length],
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            top[i].title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 15,
                            ),
                          ),
                        ),
                        Text(
                          _fmt(top[i].totalReadingSeconds, settings.arabic),
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: calmBlue,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

extension _DeeperStats on StatsScreen {
  Widget _deeperStats(
    BuildContext context,
    WidgetRef ref,
    S s,
    AppSettings settings,
    AppDb db,
    List<MangaRow> rows,
  ) {
    List<String> genresOf(MangaRow r) {
      try {
        final decoded = jsonDecode(r.genres);
        if (decoded is List) {
          return decoded.map((e) => e.toString()).toList();
        }
      } catch (_) {}
      return const [];
    }

    final source = topSource(rows);
    final genre = topGenre(rows, genresOf);
    Widget card(IconData icon, String title, String value) {
      return Expanded(
        child: Glass(
          radius: 22,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: calmBlue, size: 24),
              const SizedBox(height: 8),
              Text(
                title,
                style: TextStyle(fontSize: 13, color: Colors.grey.shade500),
              ),
              const SizedBox(height: 3),
              Text(
                value,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return StreamBuilder<List<ReadingDayRow>>(
      stream: db.watchReadingDays(),
      builder: (context, daySnap) {
        final days = daySnap.data ?? [];
        final streak = readingStreak(days, DateTime.now());
        final weekChapters = chaptersThisWeek(days, DateTime.now());
        final goal = settings.weeklyGoalChapters;
        final sources = ref.watch(userSourcesProvider);
        return Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                card(
                  Icons.local_fire_department_rounded,
                  s.ar ? 'سلسلة أيام القراءة' : 'Reading streak',
                  s.ar ? '$streak يوم متتالٍ' : '$streak days in a row',
                ),
                const SizedBox(width: 12),
                card(
                  Icons.flag_rounded,
                  s.ar ? 'هدف هذا الأسبوع' : 'This week goal',
                  s.ar
                      ? '$weekChapters من $goal فصل'
                      : '$weekChapters of $goal chapters',
                ),
              ],
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: goal <= 0 ? 0 : (weekChapters / goal).clamp(0, 1),
                minHeight: 8,
                backgroundColor: calmBlue.withValues(alpha: 0.15),
                valueColor: AlwaysStoppedAnimation(calmBlue),
              ),
            ),
            const SizedBox(height: 6),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: () async {
                  final options = [5, 10, 20, 30, 50, 100];
                  final picked = await showDialog<int>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: Text(
                        s.ar ? 'هدف فصول أسبوعي' : 'Weekly chapter goal',
                      ),
                      content: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final o in options)
                            ListTile(
                              leading: Icon(
                                o == goal
                                    ? Icons.radio_button_checked_rounded
                                    : Icons.radio_button_unchecked_rounded,
                                color: calmBlue,
                              ),
                              title: Text(s.ar ? '$o فصل' : '$o chapters'),
                              onTap: () => Navigator.pop(ctx, o),
                            ),
                        ],
                      ),
                    ),
                  );
                  if (picked != null) {
                    ref
                        .read(settingsProvider.notifier)
                        .update(
                          (st) => st.copyWith(weeklyGoalChapters: picked),
                        );
                  }
                },
                child: Text(s.ar ? 'تغيير الهدف' : 'Change goal'),
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                card(
                  Icons.source_rounded,
                  s.ar ? 'أكثر مصدر قراءة' : 'Top source',
                  source == null ? '—' : sourceName(sources, source.$1),
                ),
                const SizedBox(width: 12),
                card(
                  Icons.category_rounded,
                  s.ar ? 'أكثر تصنيف قراءة' : 'Top genre',
                  genre?.$1 ?? '—',
                ),
              ],
            ),
            const SizedBox(height: 4),
          ],
        );
      },
    );
  }
}

// ───────────────────────── شاشة تحقق كابتشا ─────────────────────────
class CaptchaScreen extends ConsumerStatefulWidget {
  final String sourceId;
  const CaptchaScreen({super.key, required this.sourceId});
  @override
  ConsumerState<CaptchaScreen> createState() => _CaptchaScreenState();
}

class _CaptchaScreenState extends ConsumerState<CaptchaScreen> {
  late final WebViewController _controller;
  String _baseHost = '';
  String _baseUrl = '';
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    final config = ref
        .read(userSourcesProvider)
        .where((c) => c.id == widget.sourceId)
        .firstOrNull;
    _baseUrl = config?.baseUrl ?? '';
    _baseHost = Uri.tryParse(_baseUrl)?.host ?? '';
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      // نفس User-Agent طلبات Dio حرفيًا: كوكي cf_clearance مربوطة
      // بالـUA، واختلافه كان يبطل التحقق فور الرجوع.
      ..setUserAgent(kUserAgent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (url) {
            if (Uri.tryParse(url)?.host == _baseHost) {
              _harvestCookies();
            }
          },
        ),
      )
      ..loadRequest(Uri.parse(_baseUrl.isEmpty ? 'about:blank' : _baseUrl));
  }

  /// حصاد الكوكيز من CookieManager الأصلي (يشمل HttpOnly مثل
  /// cf_clearance الذي لا يراه document.cookie — سبب الحلقة)،
  /// مدموجًا مع كوكيز JS ومع المحفوظ سابقًا.
  Future<String> _harvestCookies() async {
    var js = '';
    try {
      final result = await _controller.runJavaScriptReturningResult(
        'document.cookie',
      );
      js = result.toString().replaceAll('"', '');
      if (js == 'null') js = '';
    } catch (_) {}
    final native = _baseUrl.isEmpty
        ? ''
        : await SystemBridge.cookiesForUrl('$_baseUrl/');
    final existing =
        ref.read(settingsProvider).sourceCookies[widget.sourceId] ?? '';
    final merged = mergeCookieHeaders(mergeCookieHeaders(existing, js), native);
    if (merged.isNotEmpty && merged != existing) {
      ref.read(settingsProvider.notifier).setCookie(widget.sourceId, merged);
    }
    return merged;
  }

  /// حفظ ثم إعادة فحص حقيقية بطلب فعلي للمصدر: الحالة تتغير
  /// فقط إن نجح الطلب، وإلا رسالة صادقة بدل حلقة صامتة.
  Future<void> _saveAndRecheck() async {
    if (_checking) return;
    final s = S(ref.read(settingsProvider).arabic);
    setState(() => _checking = true);
    final cookie = await _harvestCookies();
    final config = ref
        .read(userSourcesProvider)
        .where((c) => c.id == widget.sourceId)
        .firstOrNull;
    var ok = false;
    var stillCaptcha = false;
    if (config != null) {
      try {
        // محرك جديد بالإعدادات المحدثة (كوكي جديدة، بلا تهدئة قديمة).
        await ref.read(engineProvider).latestOf(config);
        ok = true;
      } catch (e) {
        stillCaptcha = e is SourceFailure && e.captcha;
      }
    }
    if (!mounted) return;
    setState(() => _checking = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? (s.ar
                    ? 'نجح التحقق — المصدر يعمل الآن'
                    : 'Verification succeeded — source works now')
              : stillCaptcha
              ? (s.ar
                    ? 'الموقع ما زال يطلب تحققًا${cookie.contains('cf_clearance') ? '' : ' ولم تصل كوكي التحقق'} — أكمل التحقق داخل الصفحة ثم احفظ'
                    : 'Site still asks for verification — finish it in the page, then save')
              : (s.ar
                    ? 'حُفظت الكوكيز لكن المصدر لا يرد الآن — جرّب فتحه بعد قليل'
                    : 'Cookies saved but the source is not responding'),
        ),
      ),
    );
    if (ok) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final s = S(ref.watch(settingsProvider).arabic);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${s.verify} — ${sourceName(ref.read(userSourcesProvider), widget.sourceId)}',
        ),
        actions: [
          TextButton(
            onPressed: _checking ? null : _saveAndRecheck,
            child: _checking
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2.2),
                  )
                : Text(s.save),
          ),
        ],
      ),
      body: WebViewWidget(controller: _controller),
    );
  }
}
