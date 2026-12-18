import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum ReaderMode { webtoon, rtl, ltr, pagedVertical }

/// رابط ملف تحديث Delta الرسمي — مدمج في التطبيق (v1.3.3):
/// لا يضعه المستخدم ولا يراه؛ أي رابط قالب/قديم محفوظ يُستبدل به تلقائيًا.
const kUpdateManifestUrl =
    'https://github.com/black-fire-2000/MangaHub/releases/latest/download/update.json';

/// ترحيل رابط التحديث: مهما كان المحفوظ (قالب REPO-NAME، فارغ، قديم)
/// النتيجة دائمًا الرابط الرسمي المدمج.
String migrateUpdateManifestUrl(String? saved) => kUpdateManifestUrl;

/// وضع حجم الصفحة في القارئ.
enum PageFit { fitWidth, fitScreen, fitHeight, original }

/// المظهر: داكن / فاتح / حسب النظام.
enum AppThemeMode { dark, light, system }

/// لغة واجهة التطبيق (v1.3.9): تلقائي من لغة الجهاز، أو عربية،
/// أو English. منفصلة تمامًا عن لغات المصادر (sourceLanguages).
enum AppLanguage { system, arabic, english }

/// حسم اللغة الفعلية: عربي=true. في «تلقائي» أول لغة جهاز مدعومة
/// (ar/en) في قائمة لغات الجهاز المفضلة تكسب، وغيرهما إنجليزية.
bool resolveArabic(AppLanguage choice, Iterable<String> deviceLanguageCodes) {
  switch (choice) {
    case AppLanguage.arabic:
      return true;
    case AppLanguage.english:
      return false;
    case AppLanguage.system:
      for (final code in deviceLanguageCodes) {
        final c = code.toLowerCase();
        if (c == 'ar') return true;
        if (c == 'en') return false;
      }
      return false; // لغة جهاز غير مدعومة -> إنجليزية
  }
}

/// أكواد لغات الجهاز الحالية بترتيب التفضيل.
List<String> deviceLanguageCodes() =>
    ui.PlatformDispatcher.instance.locales.map((l) => l.languageCode).toList();

/// ترحيل من v1.3.8 (مفتاح bool اسمه arabic، افتراضيه true ويُحفظ مع
/// أي إعداد): false تعني اختيارًا صريحًا للإنجليزية فيُحترم، أما true
/// فقد تكون مجرد الافتراضي القديم فتصبح «تلقائي» ليكتشف الجهاز.
AppLanguage migrateAppLanguage(int? savedIndex, bool? legacyArabic) {
  if (savedIndex != null) {
    return AppLanguage.values[savedIndex.clamp(0, AppLanguage.values.length - 1)];
  }
  if (legacyArabic == false) return AppLanguage.english;
  return AppLanguage.system;
}

class AppSettings {
  final AppThemeMode themeMode;
  final bool arabic; // اللغة الفعلية المحسومة (من appLanguage + الجهاز)
  final AppLanguage appLanguage;
  final String sourceLanguages; // 'ar' أو 'en' أو 'ar,en' — منفصلة عن لغة الواجهة
  final bool sourceLanguagesChosen;
  final int startTab; // 0 المكتبة، 1 الاستكشاف، 2 السجل
  final bool recommendations;
  final bool recommendationNotifications;
  final bool hideAdult;

  // خيارات القراءة (كما في صور أحمد)
  final ReaderMode readerMode;
  final PageFit pageFit;
  final int scrollDirection; // 0 من اليسار لليمين، 1 من اليمين لليسار
  final bool volumeKeys;
  final bool autoScroll;
  final double autoScrollSpeed; // 1..10
  final bool webtoonAlways;
  final bool webtoonAutoDetect;
  final bool zoomMode;
  final bool achievements;
  final bool achievementSounds;
  final bool tapToOpenMenu;
  final bool batteryTimeBar;
  final bool showPageNumber;
  final bool showComments;
  final bool wifiOnlyPages;
  final bool hideMenuButton;
  final bool brightnessControl;
  final double brightness; // 0..1
  final bool keepScreenOn;

  // الفصول جديدة
  final bool checkNewChapters;
  final bool newChaptersWifiOnly;
  final int lastNewChaptersCheck;

  // شبكة الاتصال
  final int maxDownloads;
  final bool downloadWifiOnly;

  // النسخ الاحتياطي المحلي
  final bool autoBackup;
  final String? autoBackupFolderUri;
  final int lastAutoBackup;

  // التخزين: 0 ذاكرة الجهاز، 1 داخل التطبيق
  final int storageLocation;
  final String downloadFolderUri; // فارغ = Downloads/MangaHub العام

  final Map<String, String> sourceCookies;
  final Map<String, String> sourceHealth; // id -> ok|captcha|down|epoch
  final Map<String, List<String>> searchHistory; // sourceId -> queries
  final Map<String, int> knownChapters; // mangaKey -> عدد الفصول المعروف
  final int lastRecommendationNotify;
  final int achievementLevelSeen;
  final bool loaded; // انتهى تحميل الإعدادات من التخزين

  // قفل التطبيق والمكتبة المخفية (v1.2.1)
  final bool appLockEnabled;
  final int lockTimeoutMinutes; // 0 = فور الخروج
  final bool lockUseBiometric;

  // التنزيل الذكي (v1.2.1)
  final bool smartDownload;
  final int smartDownloadAhead; // فصول تالية تُنزَّل مسبقًا
  final bool smartDeleteRead;

  // إحصائيات أعمق (v1.2.1)
  final int weeklyGoalChapters;

  // تنبيه ذكي بفصول المفضلة (v1.2.1)
  final int favNotifyIntervalHours; // 6/12/24/72
  final int favNotifyHour; // -1 أي وقت، وإلا ساعة مفضلة 0..23

  // نسخ تلقائي مجدول (v1.2.1)
  final int autoBackupScheduleDays; // 1/3/7/14/30

  // v1.3.0
  final int accentIndex;
  final int fontIndex;
  final double uiScale;
  final int appIconIndex;
  final bool batterySaver;
  /// رابط update.json لمحدّث Delta — ثابت مدمج، لا حقل له في الواجهة.
  final String updateManifestUrl;
  final bool smartNight;
  final int nightStartHour;
  final int nightEndHour;
  final int eyeRestMinutes;
  final bool splitLongPages;
  final bool bubbleZoom;
  final int downloadQuality;
  final int librarySort;
  final int libraryFilter;

  // v1.3.2
  /// FLAG_SECURE: منع لقطات الشاشة والتسجيل (افتراضيًا مطفي).
  final bool secureScreen;
  /// عدد النسخ الاحتياطية المحتفظ بها؛ الأقدم يُحذف تلقائيًا.
  /// 0 = بلا حد.
  final int backupKeepCount;

  Set<String> get sourceLanguageSet =>
      sourceLanguages.split(',').where((e) => e.isNotEmpty).toSet();

  const AppSettings({
    this.themeMode = AppThemeMode.dark,
    this.arabic = true,
    this.appLanguage = AppLanguage.system,
    this.sourceLanguages = 'ar',
    this.sourceLanguagesChosen = false,
    this.startTab = 0,
    this.recommendations = true,
    this.recommendationNotifications = true,
    this.hideAdult = true,
    this.readerMode = ReaderMode.webtoon,
    this.pageFit = PageFit.fitWidth,
    this.scrollDirection = 0,
    this.volumeKeys = true,
    this.autoScroll = false,
    this.autoScrollSpeed = 3,
    this.webtoonAlways = false,
    this.webtoonAutoDetect = true,
    this.zoomMode = true,
    this.achievements = true,
    this.achievementSounds = true,
    this.tapToOpenMenu = true,
    this.batteryTimeBar = false,
    this.showPageNumber = true,
    this.showComments = true,
    this.wifiOnlyPages = false,
    this.hideMenuButton = false,
    this.brightnessControl = false,
    this.brightness = 0.5,
    this.keepScreenOn = true,
    this.checkNewChapters = true,
    this.newChaptersWifiOnly = true,
    this.lastNewChaptersCheck = 0,
    this.maxDownloads = 4,
    this.downloadWifiOnly = false,
    this.autoBackup = false,
    this.autoBackupFolderUri,
    this.lastAutoBackup = 0,
    this.storageLocation = 0,
    this.downloadFolderUri = '',
    this.sourceCookies = const {},
    this.sourceHealth = const {},
    this.searchHistory = const {},
    this.knownChapters = const {},
    this.lastRecommendationNotify = 0,
    this.achievementLevelSeen = 0,
    this.loaded = false,
    this.appLockEnabled = false,
    this.lockTimeoutMinutes = 0,
    this.lockUseBiometric = true,
    this.smartDownload = false,
    this.smartDownloadAhead = 3,
    this.smartDeleteRead = false,
    this.weeklyGoalChapters = 20,
    this.favNotifyIntervalHours = 24,
    this.favNotifyHour = -1,
    this.autoBackupScheduleDays = 7,
    this.accentIndex = 0,
    this.fontIndex = 0,
    this.uiScale = 1.0,
    this.appIconIndex = 0,
    this.batterySaver = false,
    this.updateManifestUrl = kUpdateManifestUrl,
    this.smartNight = false,
    this.nightStartHour = 22,
    this.nightEndHour = 6,
    this.eyeRestMinutes = 0,
    this.splitLongPages = true,
    this.bubbleZoom = true,
    this.downloadQuality = 85,
    this.librarySort = 0,
    this.libraryFilter = 0,
    this.secureScreen = false,
    this.backupKeepCount = 5,
  });

  AppSettings copyWith({
    AppThemeMode? themeMode, bool? arabic, AppLanguage? appLanguage, String? sourceLanguages, bool? sourceLanguagesChosen, int? startTab,
    bool? recommendations, bool? recommendationNotifications,
    bool? hideAdult, ReaderMode? readerMode, PageFit? pageFit,
    int? scrollDirection, bool? volumeKeys, bool? autoScroll,
    double? autoScrollSpeed, bool? webtoonAlways, bool? webtoonAutoDetect,
    bool? zoomMode, bool? achievements, bool? achievementSounds,
    bool? tapToOpenMenu, bool? batteryTimeBar, bool? showPageNumber,
    bool? showComments, bool? wifiOnlyPages, bool? hideMenuButton,
    bool? brightnessControl, double? brightness, bool? keepScreenOn,
    bool? checkNewChapters, bool? newChaptersWifiOnly,
    int? lastNewChaptersCheck, int? maxDownloads, bool? downloadWifiOnly,
    bool? autoBackup, String? autoBackupFolderUri, int? lastAutoBackup,
    int? storageLocation, String? downloadFolderUri, Map<String, String>? sourceCookies,
    Map<String, String>? sourceHealth,
    Map<String, List<String>>? searchHistory,
    Map<String, int>? knownChapters, int? lastRecommendationNotify,
    int? achievementLevelSeen, bool? loaded, bool? appLockEnabled,
    int? lockTimeoutMinutes, bool? lockUseBiometric, bool? smartDownload,
    int? smartDownloadAhead, bool? smartDeleteRead,
    int? weeklyGoalChapters, int? favNotifyIntervalHours,
    int? favNotifyHour, int? autoBackupScheduleDays,
    int? accentIndex, int? fontIndex, double? uiScale, int? appIconIndex, bool? batterySaver, String? updateManifestUrl, bool? smartNight, int? nightStartHour, int? nightEndHour, int? eyeRestMinutes, bool? splitLongPages, bool? bubbleZoom, int? downloadQuality, int? librarySort, int? libraryFilter, bool? secureScreen, int? backupKeepCount,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      arabic: arabic ?? this.arabic,
      appLanguage: appLanguage ?? this.appLanguage,
      sourceLanguages: sourceLanguages ?? this.sourceLanguages,
      sourceLanguagesChosen: sourceLanguagesChosen ?? this.sourceLanguagesChosen,
      startTab: startTab ?? this.startTab,
      recommendations: recommendations ?? this.recommendations,
      recommendationNotifications:
          recommendationNotifications ?? this.recommendationNotifications,
      hideAdult: hideAdult ?? this.hideAdult,
      readerMode: readerMode ?? this.readerMode,
      pageFit: pageFit ?? this.pageFit,
      scrollDirection: scrollDirection ?? this.scrollDirection,
      volumeKeys: volumeKeys ?? this.volumeKeys,
      autoScroll: autoScroll ?? this.autoScroll,
      autoScrollSpeed: autoScrollSpeed ?? this.autoScrollSpeed,
      webtoonAlways: webtoonAlways ?? this.webtoonAlways,
      webtoonAutoDetect: webtoonAutoDetect ?? this.webtoonAutoDetect,
      zoomMode: zoomMode ?? this.zoomMode,
      achievements: achievements ?? this.achievements,
      achievementSounds: achievementSounds ?? this.achievementSounds,
      tapToOpenMenu: tapToOpenMenu ?? this.tapToOpenMenu,
      batteryTimeBar: batteryTimeBar ?? this.batteryTimeBar,
      showPageNumber: showPageNumber ?? this.showPageNumber,
      showComments: showComments ?? this.showComments,
      wifiOnlyPages: wifiOnlyPages ?? this.wifiOnlyPages,
      hideMenuButton: hideMenuButton ?? this.hideMenuButton,
      brightnessControl: brightnessControl ?? this.brightnessControl,
      brightness: brightness ?? this.brightness,
      keepScreenOn: keepScreenOn ?? this.keepScreenOn,
      checkNewChapters: checkNewChapters ?? this.checkNewChapters,
      newChaptersWifiOnly: newChaptersWifiOnly ?? this.newChaptersWifiOnly,
      lastNewChaptersCheck: lastNewChaptersCheck ?? this.lastNewChaptersCheck,
      maxDownloads: maxDownloads ?? this.maxDownloads,
      downloadWifiOnly: downloadWifiOnly ?? this.downloadWifiOnly,
      autoBackup: autoBackup ?? this.autoBackup,
      autoBackupFolderUri: autoBackupFolderUri ?? this.autoBackupFolderUri,
      lastAutoBackup: lastAutoBackup ?? this.lastAutoBackup,
      storageLocation: storageLocation ?? this.storageLocation,
      downloadFolderUri: downloadFolderUri ?? this.downloadFolderUri,
      sourceCookies: sourceCookies ?? this.sourceCookies,
      sourceHealth: sourceHealth ?? this.sourceHealth,
      searchHistory: searchHistory ?? this.searchHistory,
      knownChapters: knownChapters ?? this.knownChapters,
      lastRecommendationNotify:
          lastRecommendationNotify ?? this.lastRecommendationNotify,
      achievementLevelSeen: achievementLevelSeen ?? this.achievementLevelSeen,
      loaded: loaded ?? this.loaded,
      appLockEnabled: appLockEnabled ?? this.appLockEnabled,
      lockTimeoutMinutes: lockTimeoutMinutes ?? this.lockTimeoutMinutes,
      lockUseBiometric: lockUseBiometric ?? this.lockUseBiometric,
      smartDownload: smartDownload ?? this.smartDownload,
      smartDownloadAhead: smartDownloadAhead ?? this.smartDownloadAhead,
      smartDeleteRead: smartDeleteRead ?? this.smartDeleteRead,
      weeklyGoalChapters: weeklyGoalChapters ?? this.weeklyGoalChapters,
      favNotifyIntervalHours:
          favNotifyIntervalHours ?? this.favNotifyIntervalHours,
      favNotifyHour: favNotifyHour ?? this.favNotifyHour,
      autoBackupScheduleDays:
          autoBackupScheduleDays ?? this.autoBackupScheduleDays,
      accentIndex: accentIndex ?? this.accentIndex,
      fontIndex: fontIndex ?? this.fontIndex,
      uiScale: uiScale ?? this.uiScale,
      appIconIndex: appIconIndex ?? this.appIconIndex,
      batterySaver: batterySaver ?? this.batterySaver,
      updateManifestUrl: updateManifestUrl ?? this.updateManifestUrl,
      smartNight: smartNight ?? this.smartNight,
      nightStartHour: nightStartHour ?? this.nightStartHour,
      nightEndHour: nightEndHour ?? this.nightEndHour,
      eyeRestMinutes: eyeRestMinutes ?? this.eyeRestMinutes,
      splitLongPages: splitLongPages ?? this.splitLongPages,
      bubbleZoom: bubbleZoom ?? this.bubbleZoom,
      downloadQuality: downloadQuality ?? this.downloadQuality,
      librarySort: librarySort ?? this.librarySort,
      libraryFilter: libraryFilter ?? this.libraryFilter,
      secureScreen: secureScreen ?? this.secureScreen,
      backupKeepCount: backupKeepCount ?? this.backupKeepCount,
    );
  }

  /// إعدادات قابلة للنسخ الاحتياطي (بدون كوكيز المصادر).
  Map<String, dynamic> toBackupJson() => {
        'themeMode': themeMode.index, 'arabic': arabic, 'appLanguage': appLanguage.index, 'sourceLanguages': sourceLanguages, 'sourceLanguagesChosen': sourceLanguagesChosen,
        'startTab': startTab, 'recommendations': recommendations,
        'recommendationNotifications': recommendationNotifications,
        'hideAdult': hideAdult, 'readerMode': readerMode.index,
        'pageFit': pageFit.index, 'scrollDirection': scrollDirection,
        'volumeKeys': volumeKeys, 'autoScroll': autoScroll,
        'autoScrollSpeed': autoScrollSpeed, 'webtoonAlways': webtoonAlways,
        'webtoonAutoDetect': webtoonAutoDetect, 'zoomMode': zoomMode,
        'achievements': achievements,
        'achievementSounds': achievementSounds,
        'tapToOpenMenu': tapToOpenMenu, 'batteryTimeBar': batteryTimeBar,
        'showPageNumber': showPageNumber, 'showComments': showComments,
        'wifiOnlyPages': wifiOnlyPages, 'hideMenuButton': hideMenuButton,
        'brightnessControl': brightnessControl, 'brightness': brightness,
        'keepScreenOn': keepScreenOn,
        'checkNewChapters': checkNewChapters,
        'newChaptersWifiOnly': newChaptersWifiOnly,
        'maxDownloads': maxDownloads,
        'downloadWifiOnly': downloadWifiOnly,
        'storageLocation': storageLocation,
        'downloadFolderUri': downloadFolderUri,
        'searchHistory': searchHistory, 'knownChapters': knownChapters,
        'smartDownload': smartDownload,
        'smartDownloadAhead': smartDownloadAhead,
        'smartDeleteRead': smartDeleteRead,
        'weeklyGoalChapters': weeklyGoalChapters,
        'favNotifyIntervalHours': favNotifyIntervalHours,
        'favNotifyHour': favNotifyHour,
        'autoBackup': autoBackup,
        'autoBackupScheduleDays': autoBackupScheduleDays,
        'lockTimeoutMinutes': lockTimeoutMinutes,
        'lockUseBiometric': lockUseBiometric,
        'accentIndex': accentIndex,
        'fontIndex': fontIndex,
        'uiScale': uiScale,
        'appIconIndex': appIconIndex,
        'batterySaver': batterySaver,
        'updateManifestUrl': updateManifestUrl,
        'smartNight': smartNight,
        'nightStartHour': nightStartHour,
        'nightEndHour': nightEndHour,
        'eyeRestMinutes': eyeRestMinutes,
        'splitLongPages': splitLongPages,
        'bubbleZoom': bubbleZoom,
        'downloadQuality': downloadQuality,
        'librarySort': librarySort,
        'libraryFilter': libraryFilter,
        'secureScreen': secureScreen,
        'backupKeepCount': backupKeepCount,
      };
}

class SettingsNotifier extends Notifier<AppSettings> {
  SharedPreferences? _prefs;
  final List<AppSettings Function(AppSettings)> _pendingBeforeLoad = [];

  @override
  AppSettings build() {
    _load();
    // أول إطار بلغة الجهاز مباشرة حتى لا تومض العربية على جهاز إنجليزي.
    return AppSettings(
        arabic: resolveArabic(AppLanguage.system, deviceLanguageCodes()));
  }

  Future<void> _load() async {
    final p = _prefs = await SharedPreferences.getInstance();
    final cookies = <String, String>{};
    final health = <String, String>{};
    final history = <String, List<String>>{};
    for (final k in p.getKeys()) {
      if (k.startsWith('cookie_')) cookies[k.substring(7)] = p.getString(k) ?? '';
      if (k.startsWith('health_')) health[k.substring(7)] = p.getString(k) ?? '';
      if (k.startsWith('searchHist_')) {
        history[k.substring(11)] = p.getStringList(k) ?? [];
      }
    }
    final known = <String, int>{};
    final knownRaw = p.getString('knownChapters');
    if (knownRaw != null) {
      try {
        (jsonDecode(knownRaw) as Map).forEach((k, v) {
          if (v is num) known[k.toString()] = v.toInt();
        });
      } catch (_) {}
    }
    // ترحيل من v1.0: dark bool -> themeMode، وstartTab القديم (0=آخر التحديثات)
    // يصبح المكتبة.
    final themeIdx = p.getInt('themeMode') ??
        ((p.getBool('dark') ?? true) ? 0 : 1);
    final appLanguage =
        migrateAppLanguage(p.getInt('appLanguage'), p.getBool('arabic'));
    state = AppSettings(
      themeMode: AppThemeMode.values[themeIdx.clamp(0, 2)],
      arabic: resolveArabic(appLanguage, deviceLanguageCodes()),
      appLanguage: appLanguage,
      sourceLanguages: p.getString('sourceLanguages') ?? 'ar',
      sourceLanguagesChosen: p.getBool('sourceLanguagesChosen') ?? false,
      startTab: (p.getInt('startTabV2') ?? 0).clamp(0, 2),
      recommendations: p.getBool('recommendations') ?? true,
      recommendationNotifications:
          p.getBool('recommendationNotifications') ?? true,
      hideAdult: p.getBool('hideAdult') ?? true,
      readerMode: ReaderMode.values[(p.getInt('readerMode') ?? 0).clamp(0, 3)],
      pageFit: PageFit.values[(p.getInt('pageFit') ?? 0).clamp(0, 3)],
      scrollDirection: p.getInt('scrollDirection') ?? 0,
      volumeKeys: p.getBool('volumeKeys') ?? true,
      autoScroll: p.getBool('autoScroll') ?? false,
      autoScrollSpeed: (p.getDouble('autoScrollSpeed') ?? 3).clamp(1, 10),
      webtoonAlways: p.getBool('webtoonAlways') ?? false,
      webtoonAutoDetect: p.getBool('webtoonAutoDetect') ?? true,
      zoomMode: p.getBool('zoomMode') ?? true,
      achievements: p.getBool('achievements') ?? true,
      achievementSounds: p.getBool('achievementSounds') ?? true,
      tapToOpenMenu: p.getBool('tapToOpenMenu') ?? true,
      batteryTimeBar: p.getBool('batteryTimeBar') ?? false,
      showPageNumber: p.getBool('showPageNumber') ?? true,
      showComments: p.getBool('showComments') ?? true,
      wifiOnlyPages: p.getBool('wifiOnlyPages') ?? false,
      hideMenuButton: p.getBool('hideMenuButton') ?? false,
      brightnessControl: p.getBool('brightnessControl') ?? false,
      brightness: (p.getDouble('brightness') ?? 0.5).clamp(0.05, 1.0),
      keepScreenOn: p.getBool('keepScreenOn') ?? true,
      checkNewChapters: p.getBool('checkNewChapters') ?? true,
      newChaptersWifiOnly: p.getBool('newChaptersWifiOnly') ?? true,
      lastNewChaptersCheck: p.getInt('lastNewChaptersCheck') ?? 0,
      maxDownloads: (p.getInt('maxDownloads') ?? 4).clamp(1, 8),
      downloadWifiOnly: p.getBool('downloadWifiOnly') ?? false,
      autoBackup: p.getBool('autoBackup') ?? false,
      autoBackupFolderUri: p.getString('autoBackupFolderUri'),
      lastAutoBackup: p.getInt('lastAutoBackup') ?? 0,
      storageLocation: p.getInt('storageLocation') ?? 0,
      downloadFolderUri: p.getString('downloadFolderUri') ?? '',
      sourceCookies: cookies,
      sourceHealth: health,
      searchHistory: history,
      knownChapters: known,
      lastRecommendationNotify: p.getInt('lastRecommendationNotify') ?? 0,
      achievementLevelSeen: p.getInt('achievementLevelSeen') ?? 0,
      loaded: true,
      appLockEnabled: p.getBool('appLockEnabled') ?? false,
      lockTimeoutMinutes: p.getInt('lockTimeoutMinutes') ?? 0,
      lockUseBiometric: p.getBool('lockUseBiometric') ?? true,
      smartDownload: p.getBool('smartDownload') ?? false,
      smartDownloadAhead: p.getInt('smartDownloadAhead') ?? 3,
      smartDeleteRead: p.getBool('smartDeleteRead') ?? false,
      weeklyGoalChapters: p.getInt('weeklyGoalChapters') ?? 20,
      favNotifyIntervalHours: p.getInt('favNotifyIntervalHours') ?? 24,
      favNotifyHour: p.getInt('favNotifyHour') ?? -1,
      autoBackupScheduleDays: p.getInt('autoBackupScheduleDays') ?? 7,
      accentIndex: p.getInt('accentIndex') ?? 0,
      fontIndex: p.getInt('fontIndex') ?? 0,
      uiScale: (p.getDouble('uiScale') ?? 1.0).clamp(0.8, 1.3),
      appIconIndex: p.getInt('appIconIndex') ?? 0,
      batterySaver: p.getBool('batterySaver') ?? false,
      updateManifestUrl: migrateUpdateManifestUrl(p.getString('updateManifestUrl')),
      smartNight: p.getBool('smartNight') ?? false,
      nightStartHour: p.getInt('nightStartHour') ?? 22,
      nightEndHour: p.getInt('nightEndHour') ?? 6,
      eyeRestMinutes: p.getInt('eyeRestMinutes') ?? 0,
      splitLongPages: p.getBool('splitLongPages') ?? true,
      bubbleZoom: p.getBool('bubbleZoom') ?? true,
      downloadQuality: (p.getInt('downloadQuality') ?? 85).clamp(10, 100),
      librarySort: p.getInt('librarySort') ?? 0,
      libraryFilter: p.getInt('libraryFilter') ?? 0,
      secureScreen: p.getBool('secureScreen') ?? false,
      backupKeepCount: (p.getInt('backupKeepCount') ?? 5).clamp(0, 100),
    );
    if (_pendingBeforeLoad.isNotEmpty) {
      var s = state;
      for (final fn in _pendingBeforeLoad) {
        s = fn(s);
      }
      _pendingBeforeLoad.clear();
      state = s.copyWith(loaded: true);
      _save();
    }
  }

  Future<void> _save() async {
    final p = _prefs ??= await SharedPreferences.getInstance();
    final s = state;
    await p.setInt('themeMode', s.themeMode.index);
    await p.setBool('arabic', s.arabic);
    await p.setInt('appLanguage', s.appLanguage.index);
    await p.setString('sourceLanguages', s.sourceLanguages);
    await p.setBool('sourceLanguagesChosen', s.sourceLanguagesChosen);
    await p.setInt('startTabV2', s.startTab);
    await p.setBool('recommendations', s.recommendations);
    await p.setBool('recommendationNotifications', s.recommendationNotifications);
    await p.setBool('hideAdult', s.hideAdult);
    await p.setInt('readerMode', s.readerMode.index);
    await p.setInt('pageFit', s.pageFit.index);
    await p.setInt('scrollDirection', s.scrollDirection);
    await p.setBool('volumeKeys', s.volumeKeys);
    await p.setBool('autoScroll', s.autoScroll);
    await p.setDouble('autoScrollSpeed', s.autoScrollSpeed);
    await p.setBool('webtoonAlways', s.webtoonAlways);
    await p.setBool('webtoonAutoDetect', s.webtoonAutoDetect);
    await p.setBool('zoomMode', s.zoomMode);
    await p.setBool('achievements', s.achievements);
    await p.setBool('achievementSounds', s.achievementSounds);
    await p.setBool('tapToOpenMenu', s.tapToOpenMenu);
    await p.setBool('batteryTimeBar', s.batteryTimeBar);
    await p.setBool('showPageNumber', s.showPageNumber);
    await p.setBool('showComments', s.showComments);
    await p.setBool('wifiOnlyPages', s.wifiOnlyPages);
    await p.setBool('hideMenuButton', s.hideMenuButton);
    await p.setBool('brightnessControl', s.brightnessControl);
    await p.setDouble('brightness', s.brightness);
    await p.setBool('keepScreenOn', s.keepScreenOn);
    await p.setBool('checkNewChapters', s.checkNewChapters);
    await p.setBool('newChaptersWifiOnly', s.newChaptersWifiOnly);
    await p.setInt('lastNewChaptersCheck', s.lastNewChaptersCheck);
    await p.setInt('maxDownloads', s.maxDownloads);
    await p.setBool('downloadWifiOnly', s.downloadWifiOnly);
    await p.setBool('autoBackup', s.autoBackup);
    if (s.autoBackupFolderUri == null) {
      await p.remove('autoBackupFolderUri');
    } else {
      await p.setString('autoBackupFolderUri', s.autoBackupFolderUri!);
    }
    await p.setInt('lastAutoBackup', s.lastAutoBackup);
    await p.setInt('storageLocation', s.storageLocation);
    await p.setString('downloadFolderUri', s.downloadFolderUri);
    await p.setBool('appLockEnabled', s.appLockEnabled);
    await p.setInt('lockTimeoutMinutes', s.lockTimeoutMinutes);
    await p.setBool('lockUseBiometric', s.lockUseBiometric);
    await p.setBool('smartDownload', s.smartDownload);
    await p.setInt('smartDownloadAhead', s.smartDownloadAhead);
    await p.setBool('smartDeleteRead', s.smartDeleteRead);
    await p.setInt('weeklyGoalChapters', s.weeklyGoalChapters);
    await p.setInt('favNotifyIntervalHours', s.favNotifyIntervalHours);
    await p.setInt('favNotifyHour', s.favNotifyHour);
    await p.setInt('autoBackupScheduleDays', s.autoBackupScheduleDays);
    await p.setInt('accentIndex', s.accentIndex);
    await p.setInt('fontIndex', s.fontIndex);
    await p.setDouble('uiScale', s.uiScale);
    await p.setInt('appIconIndex', s.appIconIndex);
    await p.setBool('batterySaver', s.batterySaver);
    await p.setString('updateManifestUrl', s.updateManifestUrl);
    await p.setBool('smartNight', s.smartNight);
    await p.setInt('nightStartHour', s.nightStartHour);
    await p.setInt('nightEndHour', s.nightEndHour);
    await p.setInt('eyeRestMinutes', s.eyeRestMinutes);
    await p.setBool('splitLongPages', s.splitLongPages);
    await p.setBool('bubbleZoom', s.bubbleZoom);
    await p.setInt('downloadQuality', s.downloadQuality);
    await p.setInt('librarySort', s.librarySort);
    await p.setInt('libraryFilter', s.libraryFilter);
    await p.setBool('secureScreen', s.secureScreen);
    await p.setInt('backupKeepCount', s.backupKeepCount);
    await p.setInt('lastRecommendationNotify', s.lastRecommendationNotify);
    await p.setInt('achievementLevelSeen', s.achievementLevelSeen);
    await p.setString('knownChapters', jsonEncode(s.knownChapters));
    for (final e in s.sourceCookies.entries) {
      await p.setString('cookie_${e.key}', e.value);
    }
    for (final e in s.sourceHealth.entries) {
      await p.setString('health_${e.key}', e.value);
    }
    for (final e in s.searchHistory.entries) {
      await p.setStringList('searchHist_${e.key}', e.value);
    }
  }

  AppSettings get current => state;

  /// تغيير لغة الواجهة: يُحفظ ويُطبق فورًا (إعادة بناء MaterialApp
  /// بالـ locale الجديد) دون إعادة تشغيل، ولا يمس لغات المصادر.
  void setAppLanguage(AppLanguage choice) {
    update((s) => s.copyWith(
        appLanguage: choice,
        arabic: resolveArabic(choice, deviceLanguageCodes())));
  }

  /// تغيّرت لغة الجهاز أثناء التشغيل: في وضع «تلقائي» تتبعها الواجهة.
  void refreshSystemLanguage() {
    if (state.appLanguage != AppLanguage.system) return;
    final ar = resolveArabic(AppLanguage.system, deviceLanguageCodes());
    if (ar != state.arabic) update((s) => s.copyWith(arabic: ar));
  }

  void clearAutoBackupFolder() {
    state = AppSettings(
      themeMode: state.themeMode, arabic: state.arabic, appLanguage: state.appLanguage, sourceLanguages: state.sourceLanguages, sourceLanguagesChosen: state.sourceLanguagesChosen,
      startTab: state.startTab, recommendations: state.recommendations,
      recommendationNotifications: state.recommendationNotifications,
      hideAdult: state.hideAdult, readerMode: state.readerMode,
      pageFit: state.pageFit, scrollDirection: state.scrollDirection,
      volumeKeys: state.volumeKeys, autoScroll: state.autoScroll,
      autoScrollSpeed: state.autoScrollSpeed,
      webtoonAlways: state.webtoonAlways,
      webtoonAutoDetect: state.webtoonAutoDetect,
      zoomMode: state.zoomMode, achievements: state.achievements,
      achievementSounds: state.achievementSounds,
      tapToOpenMenu: state.tapToOpenMenu,
      batteryTimeBar: state.batteryTimeBar,
      showPageNumber: state.showPageNumber,
      showComments: state.showComments,
      wifiOnlyPages: state.wifiOnlyPages,
      hideMenuButton: state.hideMenuButton,
      brightnessControl: state.brightnessControl,
      brightness: state.brightness, keepScreenOn: state.keepScreenOn,
      checkNewChapters: state.checkNewChapters,
      newChaptersWifiOnly: state.newChaptersWifiOnly,
      lastNewChaptersCheck: state.lastNewChaptersCheck,
      maxDownloads: state.maxDownloads,
      downloadWifiOnly: state.downloadWifiOnly,
      autoBackup: state.autoBackup,
      lastAutoBackup: state.lastAutoBackup,
      storageLocation: state.storageLocation,
      downloadFolderUri: state.downloadFolderUri,
      sourceCookies: state.sourceCookies, sourceHealth: state.sourceHealth,
      searchHistory: state.searchHistory,
      knownChapters: state.knownChapters,
      lastRecommendationNotify: state.lastRecommendationNotify,
      achievementLevelSeen: state.achievementLevelSeen,
      loaded: state.loaded, appLockEnabled: state.appLockEnabled,
      lockTimeoutMinutes: state.lockTimeoutMinutes,
      lockUseBiometric: state.lockUseBiometric,
      smartDownload: state.smartDownload,
      smartDownloadAhead: state.smartDownloadAhead,
      smartDeleteRead: state.smartDeleteRead,
      weeklyGoalChapters: state.weeklyGoalChapters,
      favNotifyIntervalHours: state.favNotifyIntervalHours,
      favNotifyHour: state.favNotifyHour,
      autoBackupScheduleDays: state.autoBackupScheduleDays,
      accentIndex: state.accentIndex,
      fontIndex: state.fontIndex,
      uiScale: state.uiScale,
      appIconIndex: state.appIconIndex,
      batterySaver: state.batterySaver,
      updateManifestUrl: state.updateManifestUrl,
      smartNight: state.smartNight,
      nightStartHour: state.nightStartHour,
      nightEndHour: state.nightEndHour,
      eyeRestMinutes: state.eyeRestMinutes,
      splitLongPages: state.splitLongPages,
      bubbleZoom: state.bubbleZoom,
      downloadQuality: state.downloadQuality,
      librarySort: state.librarySort,
      libraryFilter: state.libraryFilter,
      secureScreen: state.secureScreen,
      backupKeepCount: state.backupKeepCount,
    );
    _save();
  }

  void update(AppSettings Function(AppSettings) fn) {
    // تعديل قبل اكتمال التحميل لا يضيع ولا يمسح المحفوظ:
    // يُطبق فوق القيم المحملة فور وصولها.
    if (!state.loaded) {
      _pendingBeforeLoad.add(fn);
      state = fn(state);
      return;
    }
    state = fn(state);
    _save();
  }

  void setCookie(String sourceId, String cookie) {
    final m = Map<String, String>.from(state.sourceCookies);
    m[sourceId] = cookie;
    update((s) => s.copyWith(sourceCookies: m));
  }

  void setHealth(String sourceId, String health) {
    final epoch = DateTime.now().millisecondsSinceEpoch;
    final m = Map<String, String>.from(state.sourceHealth);
    m[sourceId] = '$health|$epoch';
    state = state.copyWith(sourceHealth: m);
    // حفظ مستهدف: فحص الصحة متكرر ولا يحتاج كتابة كل الإعدادات.
    () async {
      final p = _prefs ??= await SharedPreferences.getInstance();
      await p.setString('health_$sourceId', m[sourceId]!);
    }();
  }

  void addSearchHistory(String sourceId, String query) {
    final q = query.trim();
    if (q.isEmpty) return;
    final m = Map<String, List<String>>.from(state.searchHistory);
    final list = List<String>.from(m[sourceId] ?? [])
      ..remove(q)
      ..insert(0, q);
    m[sourceId] = list.take(30).toList();
    update((s) => s.copyWith(searchHistory: m));
  }

  Future<void> clearSearchHistory() async {
    final p = _prefs ??= await SharedPreferences.getInstance();
    for (final k in p.getKeys().where((k) => k.startsWith('searchHist_')).toList()) {
      await p.remove(k);
    }
    state = state.copyWith(searchHistory: const {});
  }

  void setKnownChapters(String mangaKey, int count) {
    if (state.knownChapters[mangaKey] == count) return;
    final m = Map<String, int>.from(state.knownChapters);
    m[mangaKey] = count;
    state = state.copyWith(knownChapters: m);
    () async {
      final p = _prefs ??= await SharedPreferences.getInstance();
      await p.setString('knownChapters', jsonEncode(m));
    }();
  }

  /// تطبيق إعدادات مستعادة من نسخة احتياطية.
  void applyBackupJson(Map<String, dynamic> j) {
    int i(String k, int d) => (j[k] as num?)?.toInt() ?? d;
    bool b(String k, bool d) => j[k] is bool ? j[k] as bool : d;
    final history = <String, List<String>>{};
    final h = j['searchHistory'];
    if (h is Map) {
      h.forEach((k, v) {
        if (v is List) history[k.toString()] = v.map((e) => e.toString()).toList();
      });
    }
    final known = <String, int>{};
    final kc = j['knownChapters'];
    if (kc is Map) {
      kc.forEach((k, v) {
        if (v is num) known[k.toString()] = v.toInt();
      });
    }
    update((s) => s.copyWith(
          themeMode: AppThemeMode.values[i('themeMode', 0).clamp(0, 2)],
          appLanguage: j['appLanguage'] is num
              ? migrateAppLanguage(i('appLanguage', 0), null)
              : (b('arabic', true)
                  ? AppLanguage.arabic
                  : AppLanguage.english),
          arabic: resolveArabic(
              j['appLanguage'] is num
                  ? migrateAppLanguage(i('appLanguage', 0), null)
                  : (b('arabic', true)
                      ? AppLanguage.arabic
                      : AppLanguage.english),
              deviceLanguageCodes()),
          sourceLanguages: (j['sourceLanguages'] ?? 'ar').toString(),
          sourceLanguagesChosen: b('sourceLanguagesChosen', false),
          startTab: i('startTab', 0).clamp(0, 2),
          recommendations: b('recommendations', true),
          recommendationNotifications: b('recommendationNotifications', true),
          hideAdult: b('hideAdult', true),
          readerMode: ReaderMode.values[i('readerMode', 0).clamp(0, 3)],
          pageFit: PageFit.values[i('pageFit', 0).clamp(0, 3)],
          scrollDirection: i('scrollDirection', 0),
          volumeKeys: b('volumeKeys', true),
          autoScroll: b('autoScroll', false),
          autoScrollSpeed: ((j['autoScrollSpeed'] as num?)?.toDouble() ?? 3).clamp(1, 10),
          webtoonAlways: b('webtoonAlways', false),
          webtoonAutoDetect: b('webtoonAutoDetect', true),
          zoomMode: b('zoomMode', true),
          achievements: b('achievements', true),
          achievementSounds: b('achievementSounds', true),
          tapToOpenMenu: b('tapToOpenMenu', true),
          batteryTimeBar: b('batteryTimeBar', false),
          showPageNumber: b('showPageNumber', true),
          showComments: b('showComments', true),
          wifiOnlyPages: b('wifiOnlyPages', false),
          hideMenuButton: b('hideMenuButton', false),
          brightnessControl: b('brightnessControl', false),
          brightness: ((j['brightness'] as num?)?.toDouble() ?? 0.5).clamp(0.05, 1.0),
          keepScreenOn: b('keepScreenOn', true),
          checkNewChapters: b('checkNewChapters', true),
          newChaptersWifiOnly: b('newChaptersWifiOnly', true),
          maxDownloads: i('maxDownloads', 4).clamp(1, 8),
          downloadWifiOnly: b('downloadWifiOnly', false),
          storageLocation: i('storageLocation', 0),
          downloadFolderUri: (j['downloadFolderUri'] ?? '').toString(),
          searchHistory: history,
          knownChapters: known,
          smartDownload: b('smartDownload', false),
          smartDownloadAhead: i('smartDownloadAhead', 3).clamp(1, 20),
          smartDeleteRead: b('smartDeleteRead', false),
          weeklyGoalChapters: i('weeklyGoalChapters', 20),
          favNotifyIntervalHours: i('favNotifyIntervalHours', 24),
          favNotifyHour: i('favNotifyHour', -1),
          autoBackup: b('autoBackup', false),
          autoBackupScheduleDays: i('autoBackupScheduleDays', 7),
          lockTimeoutMinutes: i('lockTimeoutMinutes', 0),
          lockUseBiometric: b('lockUseBiometric', true),
          accentIndex: i('accentIndex', 0),
          fontIndex: i('fontIndex', 0),
          uiScale: ((j['uiScale'] as num?)?.toDouble() ?? 1.0).clamp(0.8, 1.3),
          appIconIndex: i('appIconIndex', 0),
          batterySaver: b('batterySaver', false),
          updateManifestUrl:
              migrateUpdateManifestUrl(j['updateManifestUrl'] as String?),
          smartNight: b('smartNight', false),
          nightStartHour: i('nightStartHour', 22).clamp(0, 23),
          nightEndHour: i('nightEndHour', 6).clamp(0, 23),
          eyeRestMinutes: i('eyeRestMinutes', 0),
          splitLongPages: b('splitLongPages', true),
          bubbleZoom: b('bubbleZoom', true),
          downloadQuality: i('downloadQuality', 85).clamp(10, 100),
          librarySort: i('librarySort', 0),
          libraryFilter: i('libraryFilter', 0),
          secureScreen: b('secureScreen', false),
          backupKeepCount: i('backupKeepCount', 5).clamp(0, 100),
        ));
  }
}

final settingsProvider =
    NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);

/// نصوص الواجهة عربي/إنجليزي.
class S {
  final bool ar;
  const S(this.ar);
  String get explore => ar ? 'الاستكشاف' : 'Explore';
  String get library => ar ? 'المكتبة' : 'Library';
  String get history => ar ? 'السجل' : 'History';
  String get stats => ar ? 'إحصائيات' : 'Statistics';
  String get settings => ar ? 'الاعدادات' : 'Settings';
  String get searchHint => ar ? 'ابحث في هذا المصدر…' : 'Search this source…';
  String get favourites => ar ? 'المفضلة' : 'Favourites';
  String get downloaded => ar ? 'المنزّلة' : 'Downloaded';
  String get all => ar ? 'الكل' : 'All';
  String get emptyLibrary => ar
      ? 'مكتبتك فاضية — ادخل مصدرًا من الاستكشاف وأضف عملًا للمفضلة'
      : 'Your library is empty — open a source in Explore and favourite a title';
  String get emptyHistory => ar ? 'لسه ما قرأتش حاجة' : 'Nothing read yet';
  String get emptyDownloads =>
      ar ? 'لا فصول منزّلة بعد' : 'No downloaded chapters yet';
  String get retry => ar ? 'حاول تاني' : 'Retry';
  String get chapters => ar ? 'الفصول' : 'Chapters';
  String get continueReading => ar ? 'كمّل القراءة' : 'Continue reading';
  String get addFav => ar ? 'أضف للمفضلة' : 'Add to favourites';
  String get removeFav => ar ? 'إزالة من المفضلة' : 'Remove favourite';
  String get download => ar ? 'تنزيل' : 'Download';
  String get totalTime => ar ? 'الإجمالي' : 'Total';
  String get noStats => ar
      ? 'اقرأ شوية وهيظهر وقت قراءتك هنا'
      : 'Read a bit and your time will show here';
  String get captchaNeeded => ar ? 'يحتاج تحقق' : 'Needs verification';
  String get verify => ar ? 'تحقق' : 'Verify';
  String get sourceDown => ar ? 'غير متاح حاليًا' : 'Currently unavailable';
  String get sourceOk => ar ? 'شغال' : 'Working';
  String get noResults => ar ? 'لا نتائج' : 'No results';
  String get page => ar ? 'صفحة' : 'Page';
  String get nextChapter => ar ? 'الفصل التالي' : 'Next chapter';
  String get prevChapter => ar ? 'الفصل السابق' : 'Previous chapter';
  String get quickSettings => ar ? 'إعدادات سريعة' : 'Quick settings';
  String get cancel => ar ? 'إلغاء' : 'Cancel';
  String get save => ar ? 'حفظ' : 'Save';
  String get delete => ar ? 'حذف' : 'Delete';
  String get edit => ar ? 'تعديل' : 'Edit';
  String get add => ar ? 'إضافة' : 'Add';
  String get version => ar ? 'الإصدار' : 'Version';
  String get recommendations => ar ? 'التوصيات' : 'Recommendations';
  String modeName(ReaderMode m) => switch (m) {
        ReaderMode.webtoon => ar ? 'الويبتون (عمودي مستمر)' : 'Webtoon',
        ReaderMode.rtl => ar ? 'الصفحات (يمين لليسار)' : 'Pages RTL',
        ReaderMode.ltr => ar ? 'الصفحات (يسار لليمين)' : 'Pages LTR',
        ReaderMode.pagedVertical =>
          ar ? 'الصفحات (عمودي صفحة بصفحة)' : 'Pages vertical',
      };
  String pageFitName(PageFit f) => switch (f) {
        PageFit.fitWidth => ar ? 'تناسب الشاشة (العرض)' : 'Fit width',
        PageFit.fitScreen => ar ? 'تناسب الشاشة كاملة' : 'Fit screen',
        PageFit.fitHeight => ar ? 'تناسب الارتفاع' : 'Fit height',
        PageFit.original => ar ? 'الحجم الأصلي' : 'Original size',
      };
}
