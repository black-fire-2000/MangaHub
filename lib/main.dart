import 'package:cupertino_ui/cupertino_ui.dart' as cup;
import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalMaterialLocalizations, GlobalCupertinoLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/settings.dart';
import 'sources/github_sources.dart';
import 'data/db.dart';
import 'sources/sources_store.dart';
import 'data/services.dart';
import 'core/models.dart';
import 'sources/engine.dart';
import 'data/smart_download.dart';
import 'ui/continue_reading.dart';
import 'ui/features_ui.dart';
import 'ui/lock_ui.dart';
import 'ui/reader.dart';
import 'ui/detail_ui.dart';
import 'ui/screens.dart';
import 'ui/settings_screens.dart';
import 'features/ads/ads_service.dart';
import 'ui/widgets.dart';

final dbProvider = Provider<AppDb>((ref) => AppDb());

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (details) {
    ErrorLog.log('flutter: ${details.exceptionAsString()}');
    FlutterError.presentError(details);
  };
  runApp(const ProviderScope(child: MangaHubApp()));
}

class MangaHubApp extends ConsumerStatefulWidget {
  const MangaHubApp({super.key});

  @override
  ConsumerState<MangaHubApp> createState() => _MangaHubAppState();
}

class _MangaHubAppState extends ConsumerState<MangaHubApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// لغة الجهاز تغيّرت: وضع «تلقائي» يتبعها فورًا (RTL/LTR معًا).
  @override
  void didChangeLocales(List<Locale>? locales) {
    ref.read(settingsProvider.notifier).refreshSystemLanguage();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    applyAccent(settings.accentIndex);
    // FLAG_SECURE اختياري (مطفي افتراضيًا) — يُطبق فور تغيّره.
    if (settings.loaded) {
      SystemBridge.setSecureScreen(settings.secureScreen);
    }
    const fontFamilies = ['PlexArabic', 'Cairo', 'Tajawal', 'Amiri'];
    final fontFamily =
        fontFamilies[settings.fontIndex.clamp(0, fontFamilies.length - 1)];
    ThemeData theme(Brightness b) {
      final dark = b == Brightness.dark;
      return ThemeData(
        brightness: b,
        useMaterial3: true,
        fontFamily: fontFamily,
        fontFamilyFallback: const ['Inter'],
        colorScheme: ColorScheme.fromSeed(seedColor: calmBlue, brightness: b)
            .copyWith(
              primary: dark ? calmBlue : calmBlueLight,
              surface: dark ? const Color(0xFF0B1220) : const Color(0xFFF2F2F7),
            ),
        scaffoldBackgroundColor: dark
            ? const Color(0xFF05070C)
            : const Color(0xFFF2F2F7),
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        // عائلة زجاجية موحدة (v1.3.7): كل الأزرار والشرائح كبسولات
        // بنفس الشكل والحد اللامع والصبغة الشفافة.
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: (dark ? calmBlue : calmBlueLight).withValues(
              alpha: 0.88,
            ),
            foregroundColor: Colors.white,
            shape: StadiumBorder(
              side: BorderSide(
                color: Colors.white.withValues(alpha: dark ? 0.42 : 0.85),
                width: 0.8,
              ),
            ),
            elevation: 0,
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            foregroundColor: dark ? calmBlue : calmBlueLight,
            backgroundColor: calmBlue.withValues(alpha: dark ? 0.14 : 0.10),
            shape: StadiumBorder(
              side: BorderSide(
                color: Colors.white.withValues(alpha: dark ? 0.30 : 0.70),
                width: 0.7,
              ),
            ),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: dark ? calmBlue : calmBlueLight,
            backgroundColor: Colors.white.withValues(alpha: dark ? 0.08 : 0.55),
            shape: StadiumBorder(
              side: BorderSide(
                color: Colors.white.withValues(alpha: dark ? 0.38 : 0.85),
                width: 0.8,
              ),
            ),
          ),
        ),
        iconButtonTheme: IconButtonThemeData(
          style: IconButton.styleFrom(
            backgroundColor: Colors.white.withValues(alpha: dark ? 0.10 : 0.60),
            shape: CircleBorder(
              side: BorderSide(
                color: Colors.white.withValues(alpha: dark ? 0.35 : 0.80),
                width: 0.8,
              ),
            ),
          ),
        ),
        chipTheme: ChipThemeData(
          backgroundColor: calmBlue.withValues(alpha: dark ? 0.14 : 0.10),
          selectedColor: calmBlue.withValues(alpha: 0.88),
          side: BorderSide(
            color: Colors.white.withValues(alpha: dark ? 0.35 : 0.80),
            width: 0.8,
          ),
          shape: const StadiumBorder(),
          showCheckmark: false,
        ),
        floatingActionButtonTheme: FloatingActionButtonThemeData(
          backgroundColor: calmBlue.withValues(alpha: 0.90),
          foregroundColor: Colors.white,
          shape: StadiumBorder(
            side: BorderSide(
              color: Colors.white.withValues(alpha: dark ? 0.42 : 0.85),
              width: 0.8,
            ),
          ),
          elevation: 4,
        ),
      );
    }

    return MaterialApp(
      title: 'MangaHub',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      themeMode: switch (settings.themeMode) {
        AppThemeMode.dark => ThemeMode.dark,
        AppThemeMode.light => ThemeMode.light,
        AppThemeMode.system => ThemeMode.system,
      },
      locale: Locale(settings.arabic ? 'ar' : 'en'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        cup.GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(
            textScaler: TextScaler.linear(settings.uiScale),
            disableAnimations: settings.batterySaver || mq.disableAnimations,
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const LockGate(child: Shell()),
    );
  }
}

class Shell extends ConsumerStatefulWidget {
  const Shell({super.key});
  @override
  ConsumerState<Shell> createState() => _ShellState();
}

class _ShellState extends ConsumerState<Shell> with WidgetsBindingObserver {
  int? _index; // يبدأ من «إفتح عند البدأ» بعد تحميل الإعدادات
  bool _startupDone = false;
  bool _langAsked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future.delayed(const Duration(milliseconds: 900), _startupTasks);
    // إعلانات خفيفة: إعداداتها من GitHub، والبانر في الرئيسية فقط.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AdsService.instance.start(ref.read(dioProvider));
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// عند العودة للتطبيق: فحص فصول المفضلة والنسخ التلقائي إن حان وقتهما.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !_startupDone) return;
    if (ref.read(settingsProvider).batterySaver) return;
    () async {
      await runNewChaptersCheck(ref);
      if (!mounted) return;
      if (ref.read(settingsProvider).autoBackup) await runAutoBackup(ref);
    }();
  }

  /// مهام عند الفتح: فحص فصول جديدة، إشعار توصيات، نسخ تلقائي.
  Future<void> _startupTasks() async {
    if (_startupDone || !mounted) return;
    _startupDone = true;
    // تنظيف أي إشعار «مصادر تحتاج انتباهك» قائم من نسخة أقدم.
    await SystemBridge.cancelSourceAlerts();
    final settings = ref.read(settingsProvider);
    await ref.read(dbProvider).ensureDefaultCategories();
    if (!mounted) return;
    // فتح الويدجت/الاختصار أولًا: لا ينتظر فحوص الشبكة الطويلة.
    await _openFromWidget();
    if (!mounted || settings.batterySaver) return;
    await runNewChaptersCheck(ref);
    if (!mounted) return;
    await _recommendationNotification();
    if (!mounted) return;
    if (settings.autoBackup) await runAutoBackup(ref);
    if (!mounted) return;
    if (settings.smartDeleteRead) {
      await SmartDownload.deleteReadDownloads(ref.read(dbProvider));
      if (!mounted) return;
    }
    await _refreshSourcesFromGithub();
    if (!mounted) return;
    // فحص صحة المصادر عند الفتح (واي فاي + تهدئة 6 ساعات).
    await runSourceHealthCheck(ref);
  }

  /// الضغط على ويدجت «أكمل القراءة» يفتح القارئ مباشرة عند الموضع.
  Future<void> _openFromWidget() async {
    final target = await SystemBridge.widgetTarget();
    if (target == null || !mounted) return;
    final db = ref.read(dbProvider);
    final row = await db.mangaByKey(target['mangaKey'] ?? '');
    final history = await db.historyFor(target['mangaKey'] ?? '');
    if (row == null || !mounted) return;
    if (row.hidden && !await authenticateUser(context, ref)) return;
    if (!mounted) return;
    final item = MangaItem(
      sourceId: row.sourceId,
      url: row.url,
      title: row.title,
      coverUrl: row.coverUrl,
    );
    try {
      final details = await ref.read(engineProvider).details(item);
      if (!mounted || details.chapters.isEmpty) return;
      var index = details.chapters.indexWhere(
        (c) => c.url == (target['chapterUrl'] ?? ''),
      );
      if (index < 0 && history != null) {
        index = details.chapters.indexWhere(
          (c) => c.number == history.chapterNumber,
        );
      }
      if (index < 0) index = 0;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ReaderScreen(
            args: ReaderArgs(
              item,
              details.chapters,
              index,
              startPage: history?.lastPage ?? 0,
            ),
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => DetailScreen(item: item)),
      );
    }
  }

  /// تحديث المصادر من ملف JSON في GitHub: فحص تلقائي مرة كل
  /// 24 ساعة، يحدّث مصادر المستخدم الموجودة فقط (لا إضافة صامتة
  /// لجديد)، وعند أي فشل لا يتغير شيء.
  Future<void> _refreshSourcesFromGithub() async {
    try {
      if (!await GithubSourcesService.autoCheckDue()) return;
      final catalog = await GithubSourcesService.fetchCatalog(
        ref.read(dioProvider),
      );
      if (!mounted) return;
      final mine = ref.read(userSourcesProvider);
      final result = mergeCatalog(mine, catalog.sources, addNew: false);
      if (!result.summary.isEmpty) {
        ref.read(userSourcesProvider.notifier).replaceAll(result.merged);
        final ar = ref.read(settingsProvider).arabic;
        await SystemBridge.notify(
          ar ? 'تحديث مصادر MangaHub' : 'MangaHub sources updated',
          ar ? result.summary.summaryAr() : result.summary.summaryEn(),
        );
      }
    } catch (_) {}
  }

  Future<void> _recommendationNotification() async {
    final settings = ref.read(settingsProvider);
    if (!settings.recommendations || !settings.recommendationNotifications) {
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    const day = 24 * 60 * 60 * 1000;
    if (now - settings.lastRecommendationNotify < day) return;
    final db = ref.read(dbProvider);
    final favourites =
        (await (db.select(
              db.mangaRows,
            )..where((t) => t.favourite.equals(true))).get())
            .where((m) => !m.hidden)
            .toList();
    if (favourites.isEmpty) return;
    final history = await db.select(db.historyRows).get();
    final readKeys = history.map((h) => h.mangaKey).toSet();
    final unread = favourites.where((m) => !readKeys.contains(m.key)).toList();
    if (unread.isEmpty) return;
    final ar = settings.arabic;
    await SystemBridge.notify(
      ar ? 'توصيات من مكتبتك' : 'Recommendations from your library',
      ar
          ? 'عندك ${unread.length} عمل في المفضلة لسه ما قرأتوش، أولهم: ${unread.first.title}'
          : 'You have ${unread.length} unread favourites, starting with: ${unread.first.title}',
    );
    ref
        .read(settingsProvider.notifier)
        .update((st) => st.copyWith(lastRecommendationNotify: now));
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final s = S(settings.arabic);
    if (settings.loaded && !settings.sourceLanguagesChosen && !_langAsked) {
      _langAsked = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) pickSourceLanguages(context, ref);
      });
    }
    _index ??= settings.startTab.clamp(0, 2);
    final index = _index!;
    final titles = [s.library, s.explore, s.history, s.settings];
    final icons = [
      Icons.collections_bookmark_rounded,
      Icons.explore_rounded,
      Icons.history_rounded,
      Icons.settings_rounded,
    ];
    const pages = [
      LibraryScreen(),
      ExploreScreen(),
      HistoryScreen(),
      SettingsScreen(),
    ];
    return Scaffold(
      body: Stack(
        children: [
          GlowBackground(
            child: SafeArea(
              bottom: false,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 380),
                            switchInCurve: Curves.easeOutCubic,
                            transitionBuilder: (child, anim) => FadeTransition(
                              opacity: anim,
                              child: SlideTransition(
                                position: Tween(
                                  begin: const Offset(0, 0.25),
                                  end: Offset.zero,
                                ).animate(anim),
                                child: child,
                              ),
                            ),
                            child: Text(
                              titles[index],
                              key: ValueKey(index),
                              style: const TextStyle(
                                fontSize: 30,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 420),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, anim) => FadeTransition(
                        opacity: anim,
                        child: SlideTransition(
                          position: Tween(
                            begin: const Offset(0.04, 0),
                            end: Offset.zero,
                          ).animate(anim),
                          child: child,
                        ),
                      ),
                      child: KeyedSubtree(
                        key: ValueKey(index),
                        child: pages[index],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          // زر «متابعة» العائم: ضغطة لآخر موضع، مطولة لآخر ثلاثة.
          const Positioned(
            left: 16,
            bottom: 14,
            child: ContinueFloatingButton(),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const AdsBanner(),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
            child: GlassBottomBar(
            index: index,
            icons: icons,
            titles: titles,
              onTap: (i) => setState(() => _index = i),
            ),
          ),
        ]),
      ),
    );
  }
}
