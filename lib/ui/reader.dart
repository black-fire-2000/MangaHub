import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart' show Options, ResponseType;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../core/network_limits.dart';
import '../core/settings.dart';
import '../data/cbz_stream.dart';
import '../data/downloads.dart';
import '../data/reader_position.dart';
import '../data/local_import.dart';
import '../data/services.dart';
import '../data/smart_download.dart';

import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as img;

import '../main.dart' show dbProvider;
import '../sources/engine.dart';
import 'screens.dart' show CaptchaScreen;
import 'widgets.dart';

class ReaderArgs {
  final MangaItem item;
  final List<ChapterItem> chapters; // تنازلي
  final int chapterIndex;
  final int startPage;
  final String? cbzPath;
  const ReaderArgs(
    this.item,
    this.chapters,
    this.chapterIndex, {
    this.startPage = 0,
    this.cbzPath,
  });
}

class ReaderScreen extends ConsumerStatefulWidget {
  final ReaderArgs args;
  const ReaderScreen({super.key, required this.args});
  @override
  ConsumerState<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends ConsumerState<ReaderScreen>
    with WidgetsBindingObserver {
  late int _chapterIndex;
  List<String> _pages = [];
  ChapterPages? _localPages;
  double _currentOffset = 0; // إزاحة داخل الصفحة 0..1 (ويبتون)
  final Map<int, GlobalKey> _pageKeys = {};
  WebtoonPosition? _restoreTarget;
  final List<Timer> _restoreTimers = [];
  bool _restoreCancelled = false;
  bool _loading = true;
  String? _error;
  bool _barsVisible = false;
  int _currentPage = 0;
  ReaderMode _mode = ReaderMode.webtoon;
  ScrollController _scroll = ScrollController();
  PageController _page = PageController();
  Timer? _timer;
  Timer? _autoScrollTimer;
  int _sessionSeconds = 0;
  bool _foreground = true;
  int _battery = -1;
  bool _celebrating = false;
  int _celebrationLevel = 0;
  static const _volumeChannel = MethodChannel('mangahub/volume');
  final _cacheManager = MangaHubCacheManager();
  final Set<String> _preloading = {};
  int _loadGeneration = 0; // يمنع نتيجة فصل قديم من الكتابة فوق جديد
  bool _flushing = false;
  DateTime _lastProgressSave = DateTime.fromMillisecondsSinceEpoch(0);
  String? _widgetCoverKey;

  ChapterItem get _chapter => widget.args.chapters[_chapterIndex];
  int get _total => _localPages?.length ?? _pages.length;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _chapterIndex = widget.args.chapters.isEmpty
        ? 0
        : widget.args.chapterIndex.clamp(0, widget.args.chapters.length - 1);
    _currentPage = widget.args.startPage < 0 ? 0 : widget.args.startPage;
    final settings = ref.read(settingsProvider);
    _mode = settings.webtoonAlways ? ReaderMode.webtoon : settings.readerMode;
    _scroll = ScrollController();
    _page = PageController(initialPage: _currentPage);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _volumeChannel.invokeMethod('setEnabled', true);
    _volumeChannel.setMethodCallHandler((call) async {
      if (!ref.read(settingsProvider).volumeKeys) return;
      if (call.method == 'volumeDown') _nextPage();
      if (call.method == 'volumeUp') _prevPage();
    });
    if (settings.keepScreenOn) SystemBridge.keepScreenOn(true);
    if (settings.brightnessControl) {
      SystemBridge.setBrightness(settings.brightness);
    }
    if (_isNight(settings)) {
      SystemBridge.setBrightness(0.22);
    }
    if (settings.batteryTimeBar) {
      SystemBridge.batteryLevel().then((v) {
        if (mounted) setState(() => _battery = v);
      });
    }
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_foreground && !_loading) {
        _sessionSeconds++;
        if (_sessionSeconds % 60 == 0) _checkAchievement();
        final eyeRest = ref.read(settingsProvider).eyeRestMinutes;
        if (eyeRest > 0 &&
            _sessionSeconds > 0 &&
            _sessionSeconds % (eyeRest * 60) == 0) {
          _eyeRestReminder();
        }
        if (ref.read(settingsProvider).batteryTimeBar && mounted) {
          setState(() {}); // تحديث الساعة
        }
      }
    });
    _load();
    _startAutoScroll();
  }

  void _startAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      final settings = ref.read(settingsProvider);
      if (!settings.autoScroll || !_foreground || _loading) return;
      if (_mode == ReaderMode.webtoon) {
        if (!_scroll.hasClients) return;
        final step = settings.autoScrollSpeed * 1.6;
        final target = (_scroll.offset + step).clamp(
          0.0,
          _scroll.position.maxScrollExtent,
        );
        _scroll.jumpTo(target);
      }
    });
    // التمرير التلقائي في وضع الصفحات: تقدّم دوري حسب السرعة.
    Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      final settings = ref.read(settingsProvider);
      if (!settings.autoScroll || !_foreground || _loading) return;
      if (_mode == ReaderMode.webtoon) return;
      _autoPageTicks++;
      final interval = (11 - settings.autoScrollSpeed).round().clamp(1, 10);
      if (_autoPageTicks >= interval) {
        _autoPageTicks = 0;
        _nextPage();
      }
    });
  }

  int _autoPageTicks = 0;

  Future<void> _checkAchievement() async {
    final settings = ref.read(settingsProvider);
    if (!settings.achievements) return;
    await _flushTimeAndProgress();
    final level = await achievementLevel(ref.read(dbProvider));
    if (!mounted) return;
    if (level > settings.achievementLevelSeen &&
        settings.achievementLevelSeen > 0) {
      setState(() {
        _celebrating = true;
        _celebrationLevel = level;
      });
      if (settings.achievementSounds) SystemBridge.playTone();
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) setState(() => _celebrating = false);
      });
    }
    if (level != settings.achievementLevelSeen) {
      ref
          .read(settingsProvider.notifier)
          .update((st) => st.copyWith(achievementLevelSeen: level));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) _flushTimeAndProgress();
  }

  Future<void> _flushTimeAndProgress() async {
    if (_flushing) return;
    _flushing = true;
    try {
      await _flushInner();
    } finally {
      _flushing = false;
    }
  }

  Future<void> _flushInner() async {
    final db = ref.read(dbProvider);
    await db.upsertManga(
      key: widget.args.item.key,
      sourceId: widget.args.item.sourceId,
      url: widget.args.item.url,
      title: widget.args.item.title,
      coverUrl: widget.args.item.coverUrl,
      genres: widget.args.item.genres,
    );
    if (_sessionSeconds > 0) {
      final seconds = _sessionSeconds;
      _sessionSeconds = 0; // قبل الانتظار: لا عدّ مزدوج
      await db.addReadingSeconds(widget.args.item.key, seconds);
    }
    if (_total > 0) {
      await db.saveProgress(
        mangaKey: widget.args.item.key,
        chapterUrl: _chapter.url,
        chapterTitle: _chapter.title,
        chapterNumber: _chapter.number,
        lastPage: _currentPage,
        totalPages: _total,
        lastPageOffset: _mode == ReaderMode.webtoon ? _currentOffset : 0,
      );
      await _updateContinueWidget();
      final settings = ref.read(settingsProvider);
      final finished = _total > 0 && _currentPage >= _total - 1;
      if (finished && settings.smartDeleteRead) {
        await SmartDownload.deleteReadDownloads(db);
      }
      if (settings.smartDownload) {
        // لا ننتظر التنزيل؛ يعمل في الخلفية على الواي فاي فقط.
        SmartDownload.maybePrefetch(
          db: db,
          engine: ref.read(engineProvider),
          dio: ref.read(dioProvider),
          readSettings: () => ref.read(settingsProvider),
          item: widget.args.item,
          chaptersDesc: widget.args.chapters,
          currentIndex: _chapterIndex,
        );
      }
    }
  }

  /// ويدجت «أكمل القراءة»: العنوان والموضع والغلاف على الشاشة الرئيسية.
  Future<void> _updateContinueWidget() async {
    try {
      final row = await ref.read(dbProvider).mangaByKey(widget.args.item.key);
      if (row?.hidden ?? false) return; // المخفي لا يظهر في الويدجت
      final prefs = await SharedPreferences.getInstance();
      final item = widget.args.item;
      await prefs.setString('widget_title', item.title);
      await prefs.setString(
        'widget_position',
        ref.read(settingsProvider).arabic
            ? 'فصل ${_chapter.number.toStringAsFixed(0)} — صفحة ${_currentPage + 1} من $_total'
            : 'Chapter ${_chapter.number.toStringAsFixed(0)} — page ${_currentPage + 1} of $_total',
      );
      await prefs.setString('widget_manga_key', item.key);
      await prefs.setString('widget_chapter_url', _chapter.url);
      final cover = item.coverUrl;
      if (cover != null &&
          cover.startsWith('http') &&
          _widgetCoverKey != item.key) {
        _widgetCoverKey = item.key;
        final dir = await getApplicationDocumentsDirectory();
        final file = File(p.join(dir.path, 'widget_cover.jpg'));
        final res = await ref
            .read(dioProvider)
            .get<List<int>>(
              cover,
              options: Options(responseType: ResponseType.bytes),
            );
        // Options من dio عبر engine.dart
        if (res.data != null && res.data!.isNotEmpty) {
          await file.writeAsBytes(res.data!);
          await prefs.setString('widget_cover_path', file.path);
        }
      }
      await SystemBridge.updateContinueWidget();
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _autoScrollTimer?.cancel();
    for (final timer in _restoreTimers) {
      timer.cancel();
    }
    _localPages?.close();
    _volumeChannel.invokeMethod('setEnabled', false);
    _volumeChannel.setMethodCallHandler(null);
    _flushTimeAndProgress();
    SystemBridge.keepScreenOn(false);
    SystemBridge.setBrightness(-1);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _scroll.dispose();
    _page.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final settings = ref.read(settingsProvider);
      _localPages?.close();
      _localPages = null;
      _pageKeys.clear();
      if (widget.args.item.sourceId == LocalImport.sourceId) {
        _localPages = await LocalImport.openChapterPages(_chapter.url);
        _pages = [];
      } else if (widget.args.cbzPath != null &&
          _chapterIndex == widget.args.chapterIndex) {
        _localPages = await DownloadService.openCbz(widget.args.cbzPath!);
        _pages = [];
      } else {
        if (settings.wifiOnlyPages && !await SystemBridge.isWifi()) {
          throw const SourceFailure('wifi', 'wifi-only');
        }
        final engine = ref.read(engineProvider);
        _pages = await engine.pages(widget.args.item, _chapter);
      }
      if (!mounted || generation != _loadGeneration) return;
      if (_total > 0 && _currentPage >= _total) {
        _currentPage = _total - 1;
      }
      // إزاحة داخل الصفحة المحفوظة لهذا الفصل (v1.3.2).
      try {
        final row = await ref
            .read(dbProvider)
            .chapterRow(widget.args.item.key, _chapter.url);
        if (row != null && row.lastPage == _currentPage) {
          _currentOffset = row.lastPageOffset.clamp(0.0, 1.0);
        }
      } catch (_) {}
      if (!mounted || generation != _loadGeneration) return;
      setState(() => _loading = false);
      _restoreWebtoonPosition();
      _preloadAround(_currentPage);
      _saveProgressSoon();
      _maybeAutoDetectWebtoon();
    } catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _error = e is SourceFailure && e.captcha
            ? 'captcha'
            : (e is SourceFailure && e.message == 'wifi-only'
                  ? 'wifi'
                  : e.toString());
      });
    }
  }

  /// اكتشاف تلقائي: صفحة أولى طويلة جدًا تعني ويبتون.
  void _maybeAutoDetectWebtoon() {
    final settings = ref.read(settingsProvider);
    if (!settings.webtoonAutoDetect || settings.webtoonAlways) return;
    if (_mode == ReaderMode.webtoon) return;
    ImageProvider provider;
    if (_localPages != null && _localPages!.length > 0) {
      provider = MemoryImage(_localPages!.pageAt(0));
    } else if (_pages.isNotEmpty) {
      provider = CachedNetworkImageProvider(
        _pages.first,
        headers: ref
            .read(engineProvider)
            .imageHeaders(widget.args.item.sourceId),
        cacheManager: _cacheManager,
      );
    } else {
      return;
    }
    final stream = provider.resolve(const ImageConfiguration());
    late ImageStreamListener listener;
    listener = ImageStreamListener((info, _) {
      stream.removeListener(listener);
      final w = info.image.width;
      final h = info.image.height;
      if (mounted && w > 0 && h / w > 1.9) {
        setState(() => _mode = ReaderMode.webtoon);
      }
    }, onError: (_, _) => stream.removeListener(listener));
    stream.addListener(listener);
  }

  /// أبعاد الصفحات المبنية حاليًا بإحداثيات محتوى التمرير.
  ({Map<int, double> tops, Map<int, double> heights}) _pageExtents() {
    final tops = <int, double>{};
    final heights = <int, double>{};
    if (!_scroll.hasClients) return (tops: tops, heights: heights);
    final viewportTop = _scroll.position.pixels;
    final viewportBox = _scroll.position.context.storageContext
        .findRenderObject();
    final viewportGlobalTop = viewportBox is RenderBox
        ? viewportBox.localToGlobal(Offset.zero).dy
        : 0.0;
    for (final entry in _pageKeys.entries) {
      final ctx = entry.value.currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject();
      if (box is! RenderBox || !box.hasSize) continue;
      final topOnScreen = box.localToGlobal(Offset.zero).dy - viewportGlobalTop;
      tops[entry.key] = viewportTop + topOnScreen;
      heights[entry.key] = box.size.height;
    }
    return (tops: tops, heights: heights);
  }

  /// قياس الموضع الحالي بدقة: صفحة + إزاحة داخلها (v1.3.2)،
  /// بدل نسبة تقريبية من الفصل كله.
  void _measureWebtoonPosition() {
    if (!_scroll.hasClients || _total == 0) return;
    final extents = _pageExtents();
    final pos = positionFromExtents(
      tops: extents.tops,
      heights: extents.heights,
      scrollOffset: _scroll.offset,
    );
    if (pos == null) return;
    _currentOffset = pos.offsetInPage;
    if (pos.page != _currentPage) _onPageChanged(pos.page);
  }

  /// استعادة موضع الويبتون الكاملة (v1.3.2): قفزة تقريبية أولى
  /// ثم تصحيحات متكررة نحو الصفحة+الإزاحة المحفوظة كلما استقرت
  /// أبعاد الصور المحمّلة، حتى يستقر الموضع أو يمرّر المستخدم.
  void _restoreWebtoonPosition() {
    if (_mode != ReaderMode.webtoon || _total <= 1) return;
    if (_currentPage <= 0 && _currentOffset <= 0) return;
    _restoreTarget = WebtoonPosition(_currentPage, _currentOffset);
    _restoreCancelled = false;
    for (final timer in _restoreTimers) {
      timer.cancel();
    }
    _restoreTimers.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _restoreCancelled) return;
      final extent = _scroll.position.maxScrollExtent;
      if (extent > 0 && _total > 1) {
        _scroll.jumpTo(extent * (_currentPage / (_total - 1)));
      }
      _correctRestore();
    });
    // الصور فوق الموضع تُحمَّل تدريجيًا وتغيّر الارتفاعات؛
    // صحّح على دفعات قصيرة ما لم يتدخل المستخدم.
    for (final ms in [120, 350, 700, 1200, 2000, 3200]) {
      _restoreTimers.add(
        Timer(Duration(milliseconds: ms), () {
          if (mounted && !_restoreCancelled) _correctRestore();
        }),
      );
    }
  }

  void _correctRestore() {
    final target = _restoreTarget;
    if (target == null || !_scroll.hasClients) return;
    final ctx = _pageKeys[target.page]?.currentContext;
    final box = ctx?.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      final viewportBox = _scroll.position.context.storageContext
          .findRenderObject();
      final viewportGlobalTop = viewportBox is RenderBox
          ? viewportBox.localToGlobal(Offset.zero).dy
          : 0.0;
      final delta = restoreDelta(
        pageTopOnScreen: box.localToGlobal(Offset.zero).dy - viewportGlobalTop,
        pageHeight: box.size.height,
        offsetInPage: target.offsetInPage,
      );
      if (delta.abs() > 1) {
        final next = (_scroll.offset + delta).clamp(
          0.0,
          _scroll.position.maxScrollExtent,
        );
        _scroll.jumpTo(next.toDouble());
      }
      _currentPage = target.page;
      _currentOffset = target.offsetInPage;
    } else {
      // الصفحة المستهدفة غير مبنية بعد: اقترب بالنسبة التقديرية.
      final extent = _scroll.position.maxScrollExtent;
      if (extent > 0 && _total > 1) {
        _scroll.jumpTo(extent * (target.page / (_total - 1)));
      }
    }
  }

  void _saveProgressSoon() {
    // خنق الحفظ: لا كتابة قاعدة/ويدجت مع كل حركة تمرير.
    final now = DateTime.now();
    if (now.difference(_lastProgressSave) < const Duration(seconds: 2)) {
      return;
    }
    _lastProgressSave = now;
    Future.delayed(const Duration(milliseconds: 600), () {
      if (mounted && _total > 0) _flushTimeAndProgress();
    });
  }

  void _preloadAround(int index) {
    if (_pages.isEmpty) return;
    final headers = ref
        .read(engineProvider)
        .imageHeaders(widget.args.item.sourceId);
    for (var i = index + 1; i <= index + 3 && i < _pages.length; i++) {
      final url = _pages[i];
      if (_preloading.contains(url)) continue;
      _preloading.add(url);
      _cacheManager
          .downloadFile(url, authHeaders: headers)
          .then((_) {}, onError: (_) {})
          .whenComplete(() => _preloading.remove(url));
    }
  }

  void _onPageChanged(int index) {
    setState(() => _currentPage = index);
    _preloadAround(index);
    _saveProgressSoon();
  }

  void _nextPage() {
    if (_mode == ReaderMode.webtoon) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.offset + MediaQuery.of(context).size.height * 0.85,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
      );
    } else if (_currentPage < _total - 1) {
      if (!_page.hasClients) return;
      _page.nextPage(
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeOutCubic,
      );
    } else {
      _goChapter(-1);
    }
  }

  void _prevPage() {
    if (_mode == ReaderMode.webtoon) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.offset - MediaQuery.of(context).size.height * 0.85,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
      );
    } else if (_currentPage > 0) {
      if (!_page.hasClients) return;
      _page.previousPage(
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeOutCubic,
      );
    } else {
      _goChapter(1);
    }
  }

  void _goChapter(int delta) {
    final next = _chapterIndex + delta;
    if (next < 0 || next >= widget.args.chapters.length) return;
    _flushTimeAndProgress();
    setState(() {
      _chapterIndex = next;
      _currentPage = 0;
      _currentOffset = 0;
      _restoreTarget = null;
      _restoreCancelled = true;
    });
    if (_page.hasClients) _page.jumpToPage(0);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _load();
    _checkAchievement();
  }

  bool _isNight(AppSettings settings) {
    if (!settings.smartNight) return false;
    final h = DateTime.now().hour;
    final start = settings.nightStartHour;
    final end = settings.nightEndHour;
    return start <= end ? (h >= start && h < end) : (h >= start || h < end);
  }

  void _eyeRestReminder() {
    if (!mounted) return;
    final ar = ref.read(settingsProvider).arabic;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(Icons.visibility_rounded, color: calmBlue, size: 36),
        title: Text(ar ? 'راحة لعينيك' : 'Rest your eyes'),
        content: Text(
          ar ? 'قرأت فترة متواصلة. انظر بعيدًا 20 ثانية وارمش، ثم أكمل.' : 'You have been reading a while. Look far away for 20 seconds and blink, then continue.',
          style: const TextStyle(height: 1.6),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ar ? 'أكمل القراءة' : 'Continue reading'),
          ),
        ],
      ),
    );
  }

  /// تكبير فقاعة كلام: ضغطتان على موضعها فيُكبَّر حول نقطة الضغط.
  /// بلا ادعاء كشف نصي آلي — تكبير موضعي دقيق حول إصبعك.
  void _bubbleZoom(int index, Offset tap, Size box) {
    final settings = ref.read(settingsProvider);
    if (!settings.bubbleZoom) return;
    final ar = settings.arabic;
    const scale = 2.6;
    final matrix = Matrix4.identity()
      ..translateByDouble(
        box.width / 2 - tap.dx * scale,
        box.height / 2 - tap.dy * scale,
        0,
        1,
      )
      ..scaleByDouble(scale, scale, scale, 1);
    final controller = TransformationController(matrix);
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                transformationController: controller,
                minScale: 1,
                maxScale: 6,
                child: Center(child: _pageImage(index, settings, raw: true)),
              ),
            ),
            PositionedDirectional(
              top: 12,
              end: 12,
              child: IconButton(
                icon: const Icon(Icons.close_rounded, color: Colors.white),
                onPressed: () => Navigator.pop(ctx),
              ),
            ),
            Positioned(
              bottom: 18,
              left: 0,
              right: 0,
              child: Text(
                ar
                    ? 'حرّك بإصبعك وقرّب أكثر إن احتجت'
                    : 'Pan and pinch to zoom further',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
            ),
          ],
        ),
      ),
    );
  }

  BoxFit _fit(PageFit fit) => switch (fit) {
    PageFit.fitWidth => BoxFit.fitWidth,
    PageFit.fitScreen => BoxFit.contain,
    PageFit.fitHeight => BoxFit.fitHeight,
    PageFit.original => BoxFit.none,
  };

  Widget _pageImage(int index, AppSettings settings, {bool raw = false}) {
    final core = _pageImageCore(index, settings);
    if (raw || !settings.bubbleZoom) return core;
    return LayoutBuilder(
      builder: (context, constraints) {
        return GestureDetector(
          onDoubleTapDown: (details) => _bubbleZoom(
            index,
            details.localPosition,
            Size(
              constraints.maxWidth,
              constraints.maxHeight.isFinite
                  ? constraints.maxHeight
                  : MediaQuery.of(context).size.height,
            ),
          ),
          child: core,
        );
      },
    );
  }

  Widget _pageImageCore(int index, AppSettings settings) {
    final size = MediaQuery.of(context).size;
    final dpr = MediaQuery.of(context).devicePixelRatio;
    final fit = _mode == ReaderMode.webtoon
        ? BoxFit.fitWidth
        : _fit(settings.pageFit);
    final height = switch (settings.pageFit) {
      PageFit.fitScreen || PageFit.fitHeight => size.height,
      _ => null,
    };
    if (_localPages != null) {
      final bytes = _localPages!.pageAt(index);
      if (settings.splitLongPages && _mode == ReaderMode.webtoon) {
        return _SplitBytesImage(bytes: bytes, width: size.width);
      }
      return Image.memory(
        bytes,
        width: size.width,
        height: height,
        fit: fit,
        cacheWidth: (size.width * dpr).round(),
        gaplessPlayback: true,
      );
    }
    if (settings.splitLongPages && _mode == ReaderMode.webtoon) {
      return _SplitNetworkImage(
        url: _pages[index],
        headers: ref
            .read(engineProvider)
            .imageHeaders(widget.args.item.sourceId),
        cacheManager: _cacheManager,
        width: size.width,
      );
    }
    final headers = ref
        .read(engineProvider)
        .imageHeaders(widget.args.item.sourceId);
    return CachedNetworkImage(
      imageUrl: _pages[index],
      httpHeaders: headers,
      cacheManager: _cacheManager,
      memCacheWidth: (size.width * dpr).round(),
      width: size.width,
      height: height,
      fit: fit,
      placeholder: (_, _) => SizedBox(
        height: size.width * 1.4,
        child: Center(child: CircularProgressIndicator(color: calmBlue)),
      ),
      errorWidget: (_, _, _) => SizedBox(
        height: size.width * 1.2,
        child: Center(
          child: Pressable(
            onTap: () => setState(() {}),
            child: Icon(Icons.refresh_rounded, color: calmBlue, size: 36),
          ),
        ),
      ),
    );
  }

  Widget _body(AppSettings settings) {
    final s = S(settings.arabic);
    if (_loading) {
      return Center(child: CircularProgressIndicator(color: calmBlue));
    }
    if (_error != null) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          EmptyState(
            icon: _error == 'captcha'
                ? Icons.verified_user_outlined
                : Icons.cloud_off_rounded,
            text: _error == 'captcha'
                ? s.captchaNeeded
                : _error == 'wifi'
                ? (s.ar
                      ? 'تحميل الصفحات عبر واي فاي فقط مفعّل'
                      : 'Wi-Fi-only page loading is on')
                : _error!,
          ),
          if (_error == 'captcha') ...[
            Pressable(
              onTap: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        CaptchaScreen(sourceId: widget.args.item.sourceId),
                  ),
                );
                _load();
              },
              child: GlassPill(
                active: true,
                tint: calmBlue,
                padding: const EdgeInsets.symmetric(
                  horizontal: 26,
                  vertical: 13,
                ),
                child: Text(
                  s.verify,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          Pressable(
            onTap: _load,
            child: GlassPill(
              active: true,
              tint: calmBlue,
              padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 13),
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
    switch (_mode) {
      case ReaderMode.webtoon:
        return NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n is ScrollStartNotification && n.dragDetails != null) {
              // تمرير المستخدم يلغي تصحيحات الاستعادة فورًا.
              _restoreCancelled = true;
            }
            if (n is ScrollUpdateNotification && _total > 0) {
              _measureWebtoonPosition();
              _saveProgressSoon();
            }
            if (n is ScrollEndNotification && _total > 0) {
              _measureWebtoonPosition();
              _saveProgressSoon();
            }
            return false;
          },
          child: ListView.builder(
            controller: _scroll,
            physics: const BouncingScrollPhysics(),
            itemCount: _total,
            itemBuilder: (_, i) => KeyedSubtree(
              key: _pageKeys.putIfAbsent(i, GlobalKey.new),
              child: _pageImage(i, settings),
            ),
          ),
        );
      case ReaderMode.rtl:
      case ReaderMode.ltr:
        // إتجاه التمرير من الإعدادات يتحكم في اتجاه التقليب.
        final reverse = settings.scrollDirection == 1
            ? _mode == ReaderMode.ltr
            : _mode == ReaderMode.rtl;
        return PageView.builder(
          controller: _page,
          reverse: reverse,
          physics: const BouncingScrollPhysics(),
          itemCount: _total,
          onPageChanged: _onPageChanged,
          itemBuilder: (_, i) => settings.zoomMode
              ? InteractiveViewer(
                  maxScale: 4,
                  child: Center(child: _pageImage(i, settings)),
                )
              : Center(child: _pageImage(i, settings)),
        );
      case ReaderMode.pagedVertical:
        return PageView.builder(
          controller: _page,
          scrollDirection: Axis.vertical,
          physics: const BouncingScrollPhysics(),
          itemCount: _total,
          onPageChanged: _onPageChanged,
          itemBuilder: (_, i) => settings.zoomMode
              ? InteractiveViewer(
                  maxScale: 4,
                  child: Center(child: _pageImage(i, settings)),
                )
              : Center(child: _pageImage(i, settings)),
        );
    }
  }

  void _quickSettings() {
    final settings = ref.read(settingsProvider);
    final s = S(settings.arabic);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Glass(
            radius: 28,
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  s.quickSettings,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 16),
                for (final m in ReaderMode.values)
                  Pressable(
                    onTap: () {
                      setState(() => _mode = m);
                      ref
                          .read(settingsProvider.notifier)
                          .update((st) => st.copyWith(readerMode: m));
                      Navigator.pop(ctx);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(
                        children: [
                          Icon(
                            _mode == m
                                ? Icons.check_circle_rounded
                                : Icons.circle_outlined,
                            color: calmBlue,
                          ),
                          const SizedBox(width: 12),
                          Text(
                            s.modeName(m),
                            style: const TextStyle(fontSize: 16),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final s = S(settings.arabic);
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              onTap: settings.tapToOpenMenu
                  ? () => setState(() => _barsVisible = !_barsVisible)
                  : null,
              child: _body(settings),
            ),
          ),
          if (_isNight(settings))
            const Positioned.fill(
              child: IgnorePointer(child: ColoredBox(color: Color(0x2BFF8C1A))),
            ),
          // زر قائمة عائم (يختفي بصريًا عند تفعيل الإخفاء ويبقى قابلًا للنقر).
          PositionedDirectional(
            end: 14,
            bottom: 110,
            child: Opacity(
              opacity: settings.hideMenuButton ? 0 : 0.92,
              child: Pressable(
                onTap: () => setState(() => _barsVisible = !_barsVisible),
                child: Glass(
                  radius: 999,
                  padding: EdgeInsets.all(12),
                  child: Icon(Icons.menu_rounded, color: calmBlue, size: 22),
                ),
              ),
            ),
          ),
          if (settings.batteryTimeBar)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${two(now.hour)}:${two(now.minute)}',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 13,
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.battery_std_rounded,
                            color: Colors.white70,
                            size: 17,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _battery < 0 ? '—' : '$_battery%',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (_celebrating)
            Positioned.fill(
              child: IgnorePointer(
                child: Center(
                  child: Glass(
                    radius: 28,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 30,
                      vertical: 24,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.emoji_events_rounded,
                          color: calmBlue,
                          size: 52,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          s.ar
                              ? 'مستوى جديد: $_celebrationLevel'
                              : 'New level: $_celebrationLevel',
                          style: const TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          AnimatedPositioned(
            duration: const Duration(milliseconds: 380),
            curve: Curves.easeOutCubic,
            top: _barsVisible ? 0 : -140,
            left: 0,
            right: 0,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Glass(
                  radius: 24,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back_rounded),
                        onPressed: () => Navigator.pop(context),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.args.item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                              ),
                            ),
                            Text(
                              _chapter.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.tune_rounded),
                        onPressed: _quickSettings,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          AnimatedPositioned(
            duration: const Duration(milliseconds: 380),
            curve: Curves.easeOutCubic,
            bottom: _barsVisible ? 0 : -160,
            left: 0,
            right: 0,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Glass(
                  radius: 28,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Pressable(
                        onTap: () => _goChapter(1),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.skip_previous_rounded, color: calmBlue),
                            Text(
                              s.prevChapter,
                              style: const TextStyle(fontSize: 13),
                            ),
                          ],
                        ),
                      ),
                      if (settings.showPageNumber)
                        Text(
                          '${s.page} ${_total == 0 ? 0 : _currentPage + 1} / $_total',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      Pressable(
                        onTap: () => _goChapter(-1),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              s.nextChapter,
                              style: const TextStyle(fontSize: 13),
                            ),
                            Icon(Icons.skip_next_rounded, color: calmBlue),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// تقسيم صورة طويلة جدًا إلى شرائح عند العرض حتى لا تنهار الذاكرة.
List<Uint8List> _sliceForDisplay(Uint8List bytes) {
  try {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return [bytes];
    const maxSlice = 2400;
    if (decoded.height <= maxSlice) return [bytes];
    final out = <Uint8List>[];
    for (var y = 0; y < decoded.height; y += maxSlice) {
      final h = (decoded.height - y).clamp(0, maxSlice);
      final slice = img.copyCrop(
        decoded,
        x: 0,
        y: y,
        width: decoded.width,
        height: h,
      );
      out.add(Uint8List.fromList(img.encodeJpg(slice, quality: 90)));
    }
    return out;
  } catch (_) {
    return [bytes];
  }
}

class _SplitBytesImage extends StatefulWidget {
  final Uint8List bytes;
  final double width;
  const _SplitBytesImage({required this.bytes, required this.width});
  @override
  State<_SplitBytesImage> createState() => _SplitBytesImageState();
}

class _SplitBytesImageState extends State<_SplitBytesImage> {
  // المستقبل يُنشأ مرة واحدة، لا مع كل إعادة بناء.
  late final Future<List<Uint8List>> _future = compute(
    _sliceForDisplay,
    widget.bytes,
  );

  @override
  Widget build(BuildContext context) {
    final width = widget.width;
    return FutureBuilder<List<Uint8List>>(
      future: _future,
      builder: (context, snap) {
        final slices = snap.data;
        if (slices == null) {
          return SizedBox(
            height: width * 1.4,
            child: Center(child: CircularProgressIndicator(color: calmBlue)),
          );
        }
        return Column(
          children: [
            for (final slice in slices)
              Image.memory(
                slice,
                width: width,
                fit: BoxFit.fitWidth,
                gaplessPlayback: true,
              ),
          ],
        );
      },
    );
  }
}

class _SplitNetworkImage extends StatefulWidget {
  final String url;
  final Map<String, String> headers;
  final MangaHubCacheManager cacheManager;
  final double width;
  const _SplitNetworkImage({
    required this.url,
    required this.headers,
    required this.cacheManager,
    required this.width,
  });

  @override
  State<_SplitNetworkImage> createState() => _SplitNetworkImageState();
}

class _SplitNetworkImageState extends State<_SplitNetworkImage> {
  late Future<List<Uint8List>> _future = _load();

  Future<List<Uint8List>> _load() async {
    final file = await widget.cacheManager.getSingleFile(
      widget.url,
      headers: widget.headers,
    );
    final bytes = await file.readAsBytes();
    return compute(_sliceForDisplay, bytes);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Uint8List>>(
      future: _future,
      builder: (context, snap) {
        if (snap.hasError) {
          return SizedBox(
            height: widget.width * 1.2,
            child: Center(
              child: Pressable(
                onTap: () => setState(() => _future = _load()),
                child: Icon(Icons.refresh_rounded, color: calmBlue, size: 36),
              ),
            ),
          );
        }
        final slices = snap.data;
        if (slices == null) {
          return SizedBox(
            height: widget.width * 1.4,
            child: Center(child: CircularProgressIndicator(color: calmBlue)),
          );
        }
        return Column(
          children: [
            for (final slice in slices)
              Image.memory(
                slice,
                width: widget.width,
                fit: BoxFit.fitWidth,
                gaplessPlayback: true,
              ),
          ],
        );
      },
    );
  }
}
