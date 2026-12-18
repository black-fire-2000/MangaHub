import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/network_limits.dart';
import '../core/settings.dart';
import '../features/update/delta_update_service.dart';
import '../features/update/delta_update_sheet.dart';
import '../data/app_lock.dart';
import '../data/backup_crypto.dart';
import '../data/backup_rotation.dart';
import '../data/smart_download.dart';
import '../data/db.dart';
import '../data/services.dart';
import '../main.dart' show dbProvider;
import '../sources/engine.dart';
import '../sources/sources_store.dart';
import 'features_ui.dart';
import 'lock_ui.dart';
import 'screens.dart' show StatsScreen;
import 'widgets.dart';

// ───────────────────────── هيكل صفحة إعدادات فرعية ─────────────────────────
class SettingsPage extends ConsumerWidget {
  final String title;
  final List<Widget> children;
  final Widget? action;
  const SettingsPage({
    super.key,
    required this.title,
    required this.children,
    this.action,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: GlowBackground(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.arrow_back_rounded),
                      onPressed: () => Navigator.pop(context),
                    ),
                    const Spacer(),
                    ?action,
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 48),
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 26),
                    ...children,
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget sectionLabel(String text) => Padding(
  padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
  child: Text(
    text,
    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
  ),
);

Widget settingRow({
  required String title,
  String? subtitle,
  Widget? trailing,
  VoidCallback? onTap,
}) {
  final content = Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 15),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 16.5)),
              if (subtitle != null) ...[
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: Colors.grey.shade500,
                    height: 1.45,
                  ),
                ),
              ],
            ],
          ),
        ),
        ?trailing,
      ],
    ),
  );
  if (onTap == null) return content;
  return Pressable(onTap: onTap, child: content);
}

Widget switchRow(
  String title,
  bool value,
  ValueChanged<bool> onChanged, {
  String? subtitle,
}) {
  return settingRow(
    title: title,
    subtitle: subtitle,
    trailing: Switch.adaptive(
      value: value,
      activeTrackColor: calmBlue,
      onChanged: onChanged,
    ),
  );
}

Future<int?> pickOption(
  BuildContext context,
  String title,
  List<String> options,
  int current,
  S s,
) {
  return showDialog<int>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < options.length; i++)
            Pressable(
              onTap: () => Navigator.pop(ctx, i),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 13),
                child: Row(
                  children: [
                    Icon(
                      i == current
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_unchecked_rounded,
                      color: calmBlue,
                    ),
                    const SizedBox(width: 14),
                    Text(options[i], style: const TextStyle(fontSize: 16.5)),
                  ],
                ),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.cancel)),
      ],
    ),
  );
}

/// اختيار لغات المصادر (متعدد): عربي/إنجليزي/الاتنين — منفصلة عن
/// لغة الواجهة، والمكتبة والمفضلة لا تتأثر.
Future<void> pickSourceLanguages(BuildContext context, WidgetRef ref) async {
  final settings = ref.read(settingsProvider);
  final s = S(settings.arabic);
  final selected = {...settings.sourceLanguageSet};
  if (selected.isEmpty) selected.add('ar');
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: Text(s.ar ? 'لغات المصادر' : 'Source languages'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              s.ar
                  ? 'اختر لغة المصادر التي تظهر في الاستكشاف. يمكنك تغييرها أي وقت من الإعدادات، ومكتبتك لا تتأثر.'
                  : 'Choose which source languages appear in Explore. Change anytime in Settings; your library is unaffected.',
            ),
            const SizedBox(height: 12),
            for (final (code, label) in [('ar', 'العربية'), ('en', 'English')])
              Pressable(
                onTap: () => setLocal(() {
                  if (selected.contains(code)) {
                    if (selected.length > 1) selected.remove(code);
                  } else {
                    selected.add(code);
                  }
                }),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    children: [
                      Icon(
                        selected.contains(code)
                            ? Icons.check_circle_rounded
                            : Icons.circle_outlined,
                        color: calmBlue,
                      ),
                      const SizedBox(width: 14),
                      Text(label, style: const TextStyle(fontSize: 16.5)),
                    ],
                  ),
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.ar ? 'حفظ' : 'Save'),
          ),
        ],
      ),
    ),
  );
  if (ok == true) {
    final langs = ['ar', 'en'].where(selected.contains).join(',');
    ref
        .read(settingsProvider.notifier)
        .update(
          (st) =>
              st.copyWith(sourceLanguages: langs, sourceLanguagesChosen: true),
        );
  }
}

// ───────────────────────── القائمة الرئيسية ─────────────────────────
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S(ref.watch(settingsProvider).arabic);
    final items = <(IconData, String, Widget)>[
      (
        Icons.home_rounded,
        s.ar ? 'عام' : 'General',
        const GeneralSettingsPage(),
      ),
      (
        Icons.palette_rounded,
        s.ar ? 'المظهر' : 'Appearance',
        const AppearanceSettingsPage(),
      ),
      (
        Icons.lock_rounded,
        s.ar ? 'القفل والمكتبة المخفية' : 'Lock & hidden library',
        const LockSettingsPage(),
      ),
      (
        Icons.local_offer_rounded,
        s.ar ? 'فئات المفضلة' : 'Favourite categories',
        const CategoriesSettingsPage(),
      ),
      (
        Icons.storage_rounded,
        s.ar ? 'التخزين' : 'Storage',
        const StorageSettingsPage(),
      ),
      (
        Icons.menu_book_rounded,
        s.ar ? 'خيارات القراءة' : 'Reading options',
        const ReadingSettingsPage(),
      ),
      (
        Icons.notification_add_rounded,
        s.ar ? 'الفصول جديدة' : 'New chapters',
        const NewChaptersSettingsPage(),
      ),
      (
        Icons.bar_chart_rounded,
        s.stats,
        SettingsPage(
          title: s.stats,
          children: const [SizedBox(height: 620, child: StatsScreen())],
        ),
      ),
      (
        Icons.more_horiz_rounded,
        s.ar ? 'المزيد' : 'More',
        const MoreSettingsPage(),
      ),
    ];
    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 120),
      children: [
        for (var i = 0; i < items.length; i++)
          StaggerIn(
            index: i,
            child: Pressable(
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => items[i].$3),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 17),
                child: Row(
                  children: [
                    Icon(items[i].$1, color: calmBlue, size: 27),
                    const SizedBox(width: 18),
                    Text(items[i].$2, style: const TextStyle(fontSize: 17.5)),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// ───────────────────────── عام ─────────────────────────
class GeneralSettingsPage extends ConsumerWidget {
  const GeneralSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final s = S(settings.arabic);
    final startNames = [s.library, s.explore, s.history];
    return SettingsPage(
      title: s.ar ? 'عام' : 'General',
      children: [
        settingRow(
          title: s.ar ? 'إفتح عند البدأ' : 'Open on start',
          subtitle: startNames[settings.startTab],
          onTap: () async {
            final v = await pickOption(
              context,
              s.ar ? 'إفتح عند البدأ' : 'Open on start',
              startNames,
              settings.startTab,
              s,
            );
            if (v != null) notifier.update((st) => st.copyWith(startTab: v));
          },
        ),
        settingRow(title: s.ar ? 'خيارات التوصيات' : 'Recommendation options'),
        switchRow(
          s.ar ? 'عرض التوصيات في المكتبة' : 'Show recommendations in library',
          settings.recommendations,
          (v) => notifier.update((st) => st.copyWith(recommendations: v)),
        ),
        switchRow(
          s.ar ? 'إشعارات التوصيات' : 'Recommendation notifications',
          settings.recommendationNotifications,
          (v) => notifier.update(
            (st) => st.copyWith(recommendationNotifications: v),
          ),
        ),
        switchRow(
          s.ar ? 'إخفاء محتوى البالغين' : 'Hide adult content',
          settings.hideAdult,
          (v) => notifier.update((st) => st.copyWith(hideAdult: v)),
        ),
      ],
    );
  }
}

// ───────────────────────── المظهر ─────────────────────────
class AppearanceSettingsPage extends ConsumerWidget {
  const AppearanceSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final s = S(settings.arabic);
    final themeNames = s.ar
        ? ['داكن', 'فاتح', 'حسب النظام']
        : ['Dark', 'Light', 'System'];
    return SettingsPage(
      title: s.ar ? 'المظهر' : 'Appearance',
      children: [
        settingRow(
          title: s.ar ? 'المظهر' : 'Theme',
          subtitle: themeNames[settings.themeMode.index],
          onTap: () async {
            final v = await pickOption(
              context,
              s.ar ? 'المظهر' : 'Theme',
              themeNames,
              settings.themeMode.index,
              s,
            );
            if (v != null) {
              notifier.update(
                (st) => st.copyWith(themeMode: AppThemeMode.values[v]),
              );
            }
          },
        ),
        settingRow(
          title: s.ar ? 'لغة التطبيق' : 'App language',
          subtitle: switch (settings.appLanguage) {
            AppLanguage.system =>
              s.ar
                  ? 'تلقائي (لغة الجهاز: ${settings.arabic ? 'العربية' : 'English'})'
                  : 'Automatic (device: ${settings.arabic ? 'العربية' : 'English'})',
            AppLanguage.arabic => 'العربية',
            AppLanguage.english => 'English',
          },
          onTap: () async {
            final v = await pickOption(
              context,
              s.ar ? 'لغة التطبيق' : 'App language',
              [
                s.ar ? 'تلقائي (لغة الجهاز)' : 'Automatic (device language)',
                'العربية',
                'English',
              ],
              settings.appLanguage.index,
              s,
            );
            if (v != null) notifier.setAppLanguage(AppLanguage.values[v]);
          },
        ),
        settingRow(
          title: s.ar ? 'لغات المصادر' : 'Source languages',
          subtitle: [
            if (settings.sourceLanguageSet.contains('ar')) 'العربية',
            if (settings.sourceLanguageSet.contains('en')) 'English',
          ].join(' + '),
          onTap: () => pickSourceLanguages(context, ref),
        ),
        settingRow(
          title: s.ar ? 'لون التمييز' : 'Accent colour',
          subtitle: accentName(settings.accentIndex, s.ar),
          trailing: Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(color: calmBlue, shape: BoxShape.circle),
          ),
          onTap: () async {
            final v = await pickOption(
              context,
              s.ar ? 'لون التمييز' : 'Accent colour',
              [
                for (var i = 0; i < accentPalette.length; i++)
                  accentName(i, s.ar),
              ],
              settings.accentIndex.clamp(0, 5),
              s,
            );
            if (v != null) {
              notifier.update((st) => st.copyWith(accentIndex: v));
            }
          },
        ),
        settingRow(
          title: s.ar ? 'خط الواجهة' : 'Interface font',
          subtitle: const [
            'IBM Plex Arabic',
            'Cairo',
            'Tajawal',
            'Amiri',
          ][settings.fontIndex.clamp(0, 3)],
          onTap: () async {
            final v = await pickOption(
              context,
              s.ar ? 'خط الواجهة' : 'Interface font',
              const ['IBM Plex Arabic', 'Cairo', 'Tajawal', 'Amiri'],
              settings.fontIndex.clamp(0, 3),
              s,
            );
            if (v != null) {
              notifier.update((st) => st.copyWith(fontIndex: v));
            }
          },
        ),
        settingRow(
          title: s.ar ? 'حجم خط الواجهة' : 'Interface text size',
          subtitle: '${(settings.uiScale * 100).round()}%',
          onTap: () async {
            final options = [0.9, 1.0, 1.15, 1.3];
            final v = await pickOption(
              context,
              s.ar ? 'حجم خط الواجهة' : 'Interface text size',
              options.map((e) => '${(e * 100).round()}%').toList(),
              options.indexOf(settings.uiScale).clamp(0, 3),
              s,
            );
            if (v != null) {
              notifier.update((st) => st.copyWith(uiScale: options[v]));
            }
          },
        ),
        settingRow(
          title: s.ar ? 'أيقونة التطبيق' : 'App icon',
          subtitle: (s.ar
              ? ['الزرقاء الأصلية', 'خضراء مزرقة', 'برتقالية', 'وردية']
              : [
                  'Original blue',
                  'Teal',
                  'Orange',
                  'Pink',
                ])[settings.appIconIndex.clamp(0, 3)],
          onTap: () async {
            final v = await pickOption(
              context,
              s.ar ? 'أيقونة التطبيق' : 'App icon',
              s.ar
                  ? ['الزرقاء الأصلية', 'خضراء مزرقة', 'برتقالية', 'وردية']
                  : ['Original blue', 'Teal', 'Orange', 'Pink'],
              settings.appIconIndex.clamp(0, 3),
              s,
            );
            if (v != null) {
              final ok = await SystemBridge.setAppIcon(v);
              notifier.update((st) => st.copyWith(appIconIndex: v));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      ok
                          ? (s.ar
                                ? 'تغيّرت الأيقونة على الشاشة الرئيسية'
                                : 'Home-screen icon changed')
                          : (s.ar
                                ? 'تعذّر تغيير الأيقونة على هذا اللانشر'
                                : 'Launcher refused the icon change'),
                    ),
                  ),
                );
              }
            }
          },
        ),
        const Divider(height: 36),
        switchRow(
          s.ar ? 'وضع توفير البطارية' : 'Battery saver',
          settings.batterySaver,
          (v) => notifier.update((st) => st.copyWith(batterySaver: v)),
          subtitle: s.ar
              ? 'يوقف فحص الفصول والصحة والنسخ التلقائي والتنزيل الذكي والحركات حتى تطفئه'
              : 'Pauses chapter/health checks, auto-backup, smart download and animations until you turn it off',
        ),
      ],
    );
  }
}

// ───────────────────────── فئات المفضلة ─────────────────────────
class CategoriesSettingsPage extends ConsumerWidget {
  const CategoriesSettingsPage({super.key});

  Future<void> _editCategory(
    BuildContext context,
    WidgetRef ref,
    S s, {
    CategoryRow? existing,
  }) async {
    final db = ref.read(dbProvider);
    final controller = TextEditingController(text: existing?.name ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          existing == null
              ? (s.ar ? 'فئة جديدة' : 'New category')
              : (s.ar ? 'تعديل الفئة' : 'Edit category'),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(
            hintText: s.ar ? 'اسم الفئة' : 'Category name',
          ),
        ),
        actions: [
          if (existing != null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, '__delete__'),
              child: Text(
                s.delete,
                style: const TextStyle(color: Colors.redAccent),
              ),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: Text(s.save),
          ),
        ],
      ),
    );
    if (result == null) return;
    if (result == '__delete__' && existing != null) {
      await db.deleteCategory(existing.id);
    } else if (result.isNotEmpty) {
      if (existing == null) {
        await db.addCategory(result);
      } else {
        await db.renameCategory(existing.id, result);
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S(ref.watch(settingsProvider).arabic);
    final db = ref.watch(dbProvider);
    db.ensureDefaultCategories();
    return SettingsPage(
      title: s.ar ? 'فئات المفضلة' : 'Favourite categories',
      action: IconButton(
        icon: const Icon(Icons.add_rounded, size: 28),
        onPressed: () => _editCategory(context, ref, s),
      ),
      children: [
        StreamBuilder<List<CategoryRow>>(
          stream: db.watchCategories(),
          builder: (context, catSnap) {
            final cats = catSnap.data ?? [];
            return StreamBuilder<List<CategoryMangaRow>>(
              stream: db.watchCategoryLinks(),
              builder: (context, linkSnap) {
                final links = linkSnap.data ?? [];
                return Column(
                  children: [
                    for (final c in cats)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Glass(
                          radius: 18,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 16,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      c.name,
                                      style: const TextStyle(
                                        fontSize: 16.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      s.ar
                                          ? 'عدد العناصر ${links.where((l) => l.categoryId == c.id).length}'
                                          : '${links.where((l) => l.categoryId == c.id).length} items',
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        color: Colors.grey.shade500,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.edit_outlined),
                                onPressed: () =>
                                    _editCategory(context, ref, s, existing: c),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                );
              },
            );
          },
        ),
      ],
    );
  }
}

// ───────────────────────── التخزين ─────────────────────────
class StorageSettingsPage extends ConsumerStatefulWidget {
  const StorageSettingsPage({super.key});
  @override
  ConsumerState<StorageSettingsPage> createState() =>
      _StorageSettingsPageState();
}

class _StorageSettingsPageState extends ConsumerState<StorageSettingsPage> {
  int _downloads = 0;
  int _pages = 0;
  int _other = 0;
  int _free = 0;
  String _path = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _measure();
  }

  Future<void> _measure() async {
    final settings = ref.read(settingsProvider);
    final base = await StorageService.downloadsBase(settings.storageLocation);
    final cache = await StorageService.cacheDir();
    final downloads = await StorageService.dirSize(base);
    final pages = await StorageService.dirSize(cache);
    final other = await StorageService.appDataSize();
    final space = await SystemBridge.storageSpace();
    if (!mounted) return;
    setState(() {
      _downloads = downloads;
      _pages = pages;
      _free = space.isNotEmpty ? space[0] : 0;
      _other = other;
      _path = base.path;
      _loading = false;
    });
  }

  Future<void> _moveStorage(int target) async {
    final settings = ref.read(settingsProvider);
    if (target == settings.storageLocation) return;
    final db = ref.read(dbProvider);
    final from = await StorageService.downloadsBase(settings.storageLocation);
    final to = await StorageService.downloadsBase(target);
    // نقل ملفات CBZ فعليًا وتحديث مساراتها في قاعدة البيانات.
    final downloaded = await (db.select(
      db.chapterRows,
    )..where((t) => t.downloadPath.isNotNull())).get();
    for (final row in downloaded) {
      final oldPath = row.downloadPath!;
      final oldFile = File(oldPath);
      if (!await oldFile.exists()) continue;
      final relative = p.relative(oldPath, from: from.path);
      if (relative.startsWith('..')) continue; // خارج مجلد التنزيلات
      final newPath = p.join(to.path, relative);
      await Directory(p.dirname(newPath)).create(recursive: true);
      await oldFile.copy(newPath);
      await oldFile.delete();
      await db.setDownloadPath(
        row.mangaKey,
        row.url,
        row.title,
        row.number,
        newPath,
      );
    }
    ref
        .read(settingsProvider.notifier)
        .update((st) => st.copyWith(storageLocation: target));
    await _measure();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final s = S(settings.arabic);
    final total = _downloads + _pages + _other + _free;
    double frac(int v) => total == 0 ? 0 : v / total;
    final segments = <(String, int, Color)>[
      (s.ar ? 'التنزيلات' : 'Downloads', _downloads, calmBlue),
      (s.ar ? 'الصفحات' : 'Pages', _pages, const Color(0xFF64D2FF)),
      (s.ar ? 'آخر' : 'Other', _other, const Color(0xFF5E5CE6)),
      (s.ar ? 'مساحة متوفرة' : 'Free space', _free, const Color(0xFF30D158)),
    ];
    return SettingsPage(
      title: s.ar ? 'التخزين' : 'Storage',
      children: [
        sectionLabel(s.ar ? 'إحصائيات التخزين' : 'Storage statistics'),
        if (_loading)
          Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator(color: calmBlue)),
          )
        else ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: Row(
              children: [
                for (final seg in segments)
                  if (frac(seg.$2) > 0)
                    Expanded(
                      flex: (frac(seg.$2) * 1000).round().clamp(1, 1000),
                      child: Container(height: 16, color: seg.$3),
                    ),
                if (total == 0)
                  Expanded(child: Container(height: 16, color: Colors.grey)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          for (final seg in segments)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(
                children: [
                  Container(
                    width: 13,
                    height: 13,
                    decoration: BoxDecoration(
                      color: seg.$3,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    '${seg.$1} - ${StorageService.formatBytes(seg.$2, s.ar)}',
                    style: const TextStyle(fontSize: 15.5),
                  ),
                ],
              ),
            ),
        ],
        const Divider(height: 36),
        settingRow(
          title: s.ar ? 'مسار حفظ التخزين' : 'Storage path',
          subtitle:
              '$_path\n${s.ar ? 'للأعمال الجديدة؛ تبقى الأعمال المحفوظة في مجلداتها الحالية.' : 'For new titles; saved titles stay in their current folders.'}',
        ),
        settingRow(
          title: s.ar ? 'نقل التخزين' : 'Move storage',
          subtitle: settings.storageLocation == 0
              ? (s.ar ? 'ذاكرة الجهاز' : 'Device storage')
              : (s.ar ? 'داخل التطبيق' : 'Inside the app'),
          onTap: () async {
            final v = await pickOption(
              context,
              s.ar ? 'نقل التخزين' : 'Move storage',
              s.ar
                  ? ['ذاكرة الجهاز', 'داخل التطبيق']
                  : ['Device storage', 'Inside the app'],
              settings.storageLocation,
              s,
            );
            if (v != null) await _moveStorage(v);
          },
        ),

        settingRow(
          title: s.ar ? 'مجلد تنزيل المانجا' : 'Manga download folder',
          subtitle: settings.downloadFolderUri.isEmpty
              ? (s.ar
                    ? 'التنزيلات العامة: Downloads/MangaHub — ملف CBZ لكل فصل'
                    : 'Public Downloads/MangaHub — one CBZ per chapter')
              : (s.ar
                    ? 'مجلد اخترته بنفسك — التنزيلات الجديدة تذهب إليه، والقديمة تبقى تعمل'
                    : 'Your chosen folder — new downloads go there, old ones keep working'),
          onTap: () async {
            final choice = await pickOption(
              context,
              s.ar ? 'مجلد تنزيل المانجا' : 'Manga download folder',
              s.ar
                  ? ['Downloads/MangaHub (افتراضي)', 'اختيار مجلد بنفسي…']
                  : ['Downloads/MangaHub (default)', 'Choose a folder…'],
              settings.downloadFolderUri.isEmpty ? 0 : 1,
              s,
            );
            if (choice == 0) {
              ref
                  .read(settingsProvider.notifier)
                  .update((st) => st.copyWith(downloadFolderUri: ''));
            } else if (choice == 1) {
              final uri = await SystemBridge.pickFolder();
              if (uri != null) {
                ref
                    .read(settingsProvider.notifier)
                    .update((st) => st.copyWith(downloadFolderUri: uri));
              }
            }
            if (mounted) setState(() {});
          },
        ),
        const Divider(height: 36),
        sectionLabel(s.ar ? 'التنزيل الذكي' : 'Smart download'),
        switchRow(
          s.ar
              ? 'تنزيل الفصول التالية تلقائيًا'
              : 'Auto-download next chapters',
          settings.smartDownload,
          (v) => ref
              .read(settingsProvider.notifier)
              .update((st) => st.copyWith(smartDownload: v)),
          subtitle: s.ar
              ? 'على الواي فاي فقط، أثناء قراءتك، حتى لا تنقطع عند نهاية المنزّل. إيقافه يوقف أي تنزيل جديد فورًا.'
              : 'Wi-Fi only, while you read, so you never hit the end of downloads. Turning it off stops new downloads immediately.',
        ),
        settingRow(
          title: s.ar ? 'عدد الفصول المسبقة' : 'Chapters ahead',
          subtitle: s.ar
              ? '${settings.smartDownloadAhead} فصول تالية لموضع قراءتك'
              : '${settings.smartDownloadAhead} chapters ahead of your position',
          onTap: () async {
            final options = [1, 2, 3, 5, 10];
            final v = await pickOption(
              context,
              s.ar ? 'عدد الفصول المسبقة' : 'Chapters ahead',
              options.map((e) => s.ar ? '$e فصول' : '$e chapters').toList(),
              options.indexOf(settings.smartDownloadAhead).clamp(0, 4),
              s,
            );
            if (v != null) {
              ref
                  .read(settingsProvider.notifier)
                  .update((st) => st.copyWith(smartDownloadAhead: options[v]));
            }
          },
        ),
        settingRow(
          title: s.ar ? 'جودة ضغط الصور المنزلة' : 'Download image quality',
          subtitle: s.ar
              ? '${settings.downloadQuality}% — أقل تعني ملفات أصغر'
              : '${settings.downloadQuality}% — lower means smaller files',
          onTap: () async {
            final options = [50, 70, 85, 95];
            final v = await pickOption(
              context,
              s.ar ? 'جودة ضغط الصور المنزلة' : 'Download image quality',
              options.map((e) => '$e%').toList(),
              options.indexOf(settings.downloadQuality).clamp(0, 3),
              s,
            );
            if (v != null) {
              ref
                  .read(settingsProvider.notifier)
                  .update((st) => st.copyWith(downloadQuality: options[v]));
            }
          },
        ),
        switchRow(
          s.ar ? 'حذف الفصول المقروءة تلقائيًا' : 'Auto-delete read chapters',
          settings.smartDeleteRead,
          (v) async {
            ref
                .read(settingsProvider.notifier)
                .update((st) => st.copyWith(smartDeleteRead: v));
            if (v) {
              final messenger = ScaffoldMessenger.of(context);
              final deleted = await SmartDownload.deleteReadDownloads(
                ref.read(dbProvider),
              );
              if (mounted && deleted > 0) {
                messenger.showSnackBar(
                  SnackBar(
                    content: Text(
                      s.ar
                          ? 'حُذف $deleted فصل مقروء لتوفير المساحة'
                          : 'Deleted $deleted read chapters to save space',
                    ),
                  ),
                );
              }
            }
          },
          subtitle: s.ar
              ? 'يمسح ملفات الفصول التي أنهيتها من مجلد التنزيلات'
              : 'Removes finished chapter files from the download folder',
        ),
        const Divider(height: 36),
        settingRow(
          title: s.ar ? 'مسح ذاكرة التخزين المؤقته' : 'Clear cache',
          subtitle: s.ar
              ? 'حجم ذاكرة التخزين المؤقته: ${StorageService.formatBytes(_pages, true)}'
              : 'Cache size: ${StorageService.formatBytes(_pages, false)}',
          onTap: () async {
            await MangaHubCacheManager().emptyCache();
            final cache = await StorageService.cacheDir();
            if (await cache.exists()) {
              await cache.delete(recursive: true);
            }
            await _measure();
          },
        ),
        settingRow(
          title: s.ar ? 'مسح البحث السابق' : 'Clear search history',
          subtitle: s.ar
              ? 'العناصر: ${settings.searchHistory.values.fold<int>(0, (a, l) => a + l.length)}'
              : 'Items: ${settings.searchHistory.values.fold<int>(0, (a, l) => a + l.length)}',
          onTap: () async {
            await ref.read(settingsProvider.notifier).clearSearchHistory();
            if (mounted) setState(() {});
          },
        ),
      ],
    );
  }
}

// ───────────────────────── خيارات القراءة ─────────────────────────
class ReadingSettingsPage extends ConsumerWidget {
  const ReadingSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final s = S(settings.arabic);
    return SettingsPage(
      title: s.ar ? 'خيارات القراءة' : 'Reading options',
      children: [
        sectionLabel(s.ar ? 'الأوضاع' : 'Modes'),
        settingRow(
          title: s.ar ? 'الوضع' : 'Mode',
          subtitle: s.modeName(settings.readerMode),
          onTap: () async {
            final v = await pickOption(
              context,
              s.ar ? 'الوضع' : 'Mode',
              ReaderMode.values.map(s.modeName).toList(),
              settings.readerMode.index,
              s,
            );
            if (v != null) {
              notifier.update(
                (st) => st.copyWith(readerMode: ReaderMode.values[v]),
              );
            }
          },
        ),
        settingRow(
          title: s.ar ? 'وضع حجم الصفحة' : 'Page size mode',
          subtitle: s.pageFitName(settings.pageFit),
          onTap: () async {
            final v = await pickOption(
              context,
              s.ar ? 'وضع حجم الصفحة' : 'Page size mode',
              PageFit.values.map(s.pageFitName).toList(),
              settings.pageFit.index,
              s,
            );
            if (v != null) {
              notifier.update((st) => st.copyWith(pageFit: PageFit.values[v]));
            }
          },
        ),
        sectionLabel(s.ar ? 'التمرير' : 'Scrolling'),
        settingRow(
          title: s.ar ? 'إتجاه التمرير' : 'Scroll direction',
          subtitle: settings.scrollDirection == 0
              ? (s.ar ? 'من اليسار لليمين' : 'Left to right')
              : (s.ar ? 'من اليمين لليسار' : 'Right to left'),
          onTap: () async {
            final v = await pickOption(
              context,
              s.ar ? 'إتجاه التمرير' : 'Scroll direction',
              s.ar
                  ? ['من اليسار لليمين', 'من اليمين لليسار']
                  : ['Left to right', 'Right to left'],
              settings.scrollDirection,
              s,
            );
            if (v != null) {
              notifier.update((st) => st.copyWith(scrollDirection: v));
            }
          },
        ),
        switchRow(
          s.ar ? 'التمرير بواسطة أزرار الصوت' : 'Scroll with volume buttons',
          settings.volumeKeys,
          (v) => notifier.update((st) => st.copyWith(volumeKeys: v)),
        ),
        switchRow(
          s.ar ? 'التمرير التلقائي' : 'Auto scroll',
          settings.autoScroll,
          (v) => notifier.update((st) => st.copyWith(autoScroll: v)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Slider(
            value: settings.autoScrollSpeed,
            min: 1,
            max: 10,
            divisions: 18,
            activeColor: calmBlue,
            label: settings.autoScrollSpeed.toStringAsFixed(1),
            onChanged: settings.autoScroll
                ? (v) =>
                      notifier.update((st) => st.copyWith(autoScrollSpeed: v))
                : null,
          ),
        ),
        sectionLabel(s.ar ? 'وضع الويبتون' : 'Webtoon mode'),
        switchRow(
          s.ar ? 'تفعيل الوضع دائمًا' : 'Always enable',
          settings.webtoonAlways,
          (v) => notifier.update((st) => st.copyWith(webtoonAlways: v)),
        ),
        switchRow(
          s.ar ? 'اكتشاف تلقائي' : 'Auto detect',
          settings.webtoonAutoDetect,
          (v) => notifier.update((st) => st.copyWith(webtoonAutoDetect: v)),
        ),
        switchRow(
          s.ar ? 'وضع التكبير' : 'Zoom mode',
          settings.zoomMode,
          (v) => notifier.update((st) => st.copyWith(zoomMode: v)),
        ),
        sectionLabel(s.ar ? 'إنجازات القراءة' : 'Reading achievements'),
        switchRow(
          s.ar ? 'عرض الاحتفالات تلقائيًا' : 'Show celebrations automatically',
          settings.achievements,
          (v) => notifier.update((st) => st.copyWith(achievements: v)),
          subtitle: s.ar
              ? 'عند ارتفاع المستوى أو الرتبة بعد القراءة'
              : 'When your level or rank rises after reading',
        ),
        switchRow(
          s.ar ? 'أصوات الإنجازات' : 'Achievement sounds',
          settings.achievementSounds,
          (v) => notifier.update((st) => st.copyWith(achievementSounds: v)),
        ),
        sectionLabel(s.ar ? 'الإعدادات العامة' : 'General settings'),
        switchRow(
          s.ar
              ? 'فتح القائمة من خلال النقر على الشاشة'
              : 'Open menu by tapping the screen',
          settings.tapToOpenMenu,
          (v) => notifier.update((st) => st.copyWith(tapToOpenMenu: v)),
        ),
        switchRow(
          s.ar ? 'عرض قائمة البطارية والتوقيت' : 'Show battery and time bar',
          settings.batteryTimeBar,
          (v) => notifier.update((st) => st.copyWith(batteryTimeBar: v)),
        ),
        switchRow(
          s.ar ? 'عرض رقم الصفحة' : 'Show page number',
          settings.showPageNumber,
          (v) => notifier.update((st) => st.copyWith(showPageNumber: v)),
        ),
        settingRow(
          title: s.ar ? 'تحميل الصفحات' : 'Page loading',
          subtitle: settings.wifiOnlyPages
              ? (s.ar ? 'عبر واي فاي فقط' : 'Wi-Fi only')
              : (s.ar ? 'عبر أي اتصال' : 'Any connection'),
          onTap: () async {
            final v = await pickOption(
              context,
              s.ar ? 'تحميل الصفحات' : 'Page loading',
              s.ar
                  ? ['عبر أي اتصال', 'عبر واي فاي فقط']
                  : ['Any connection', 'Wi-Fi only'],
              settings.wifiOnlyPages ? 1 : 0,
              s,
            );
            if (v != null) {
              notifier.update((st) => st.copyWith(wifiOnlyPages: v == 1));
            }
          },
        ),
        switchRow(
          s.ar ? 'إخفاء زر القائمة' : 'Hide menu button',
          settings.hideMenuButton,
          (v) => notifier.update((st) => st.copyWith(hideMenuButton: v)),
          subtitle: s.ar
              ? 'سيصبح غير مرئي، لكن لا يزال قابلًا للنقر'
              : 'Invisible, but still tappable',
        ),
        switchRow(
          s.ar ? 'ضبط السطوع' : 'Brightness control',
          settings.brightnessControl,
          (v) => notifier.update((st) => st.copyWith(brightnessControl: v)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              Text(
                '${(settings.brightness * 100).round()}',
                style: const TextStyle(fontSize: 14),
              ),
              Expanded(
                child: Slider(
                  value: settings.brightness,
                  min: 0.05,
                  max: 1,
                  activeColor: calmBlue,
                  onChanged: settings.brightnessControl
                      ? (v) =>
                            notifier.update((st) => st.copyWith(brightness: v))
                      : null,
                ),
              ),
              const Icon(Icons.settings_rounded, size: 20),
            ],
          ),
        ),
        switchRow(
          s.ar ? 'الحفاظ على الشاشة مفتوحة' : 'Keep screen on',
          settings.keepScreenOn,
          (v) => notifier.update((st) => st.copyWith(keepScreenOn: v)),
        ),
        const Divider(height: 36),
        sectionLabel(s.ar ? 'راحة العين' : 'Eye comfort'),
        switchRow(
          s.ar ? 'وضع ليلي ذكي' : 'Smart night mode',
          settings.smartNight,
          (v) => notifier.update((st) => st.copyWith(smartNight: v)),
          subtitle: s.ar
              ? 'بالليل يخفّض سطوع القارئ ويضيف فلترًا دافئًا تلقائيًا'
              : 'At night, lowers reader brightness and adds a warm filter automatically',
        ),
        settingRow(
          title: s.ar ? 'بداية الليل' : 'Night starts',
          subtitle: '${settings.nightStartHour}:00',
          onTap: () async {
            final options = [20, 21, 22, 23, 0];
            final v = await pickOption(
              context,
              s.ar ? 'بداية الليل' : 'Night starts',
              options.map((e) => '$e:00').toList(),
              options.indexOf(settings.nightStartHour).clamp(0, 4),
              s,
            );
            if (v != null) {
              notifier.update((st) => st.copyWith(nightStartHour: options[v]));
            }
          },
        ),
        settingRow(
          title: s.ar ? 'نهاية الليل' : 'Night ends',
          subtitle: '${settings.nightEndHour}:00',
          onTap: () async {
            final options = [4, 5, 6, 7, 8];
            final v = await pickOption(
              context,
              s.ar ? 'نهاية الليل' : 'Night ends',
              options.map((e) => '$e:00').toList(),
              options.indexOf(settings.nightEndHour).clamp(0, 4),
              s,
            );
            if (v != null) {
              notifier.update((st) => st.copyWith(nightEndHour: options[v]));
            }
          },
        ),
        settingRow(
          title: s.ar ? 'تذكير راحة العين' : 'Eye-rest reminder',
          subtitle: settings.eyeRestMinutes == 0
              ? (s.ar ? 'متوقف' : 'Off')
              : (s.ar
                    ? 'كل ${settings.eyeRestMinutes} دقيقة قراءة'
                    : 'Every ${settings.eyeRestMinutes} minutes'),
          onTap: () async {
            final options = [0, 15, 20, 30, 45];
            final v = await pickOption(
              context,
              s.ar ? 'تذكير راحة العين' : 'Eye-rest reminder',
              options
                  .map(
                    (e) => e == 0
                        ? (s.ar ? 'متوقف' : 'Off')
                        : (s.ar ? 'كل $e دقيقة' : 'Every $e min'),
                  )
                  .toList(),
              options.indexOf(settings.eyeRestMinutes).clamp(0, 4),
              s,
            );
            if (v != null) {
              notifier.update((st) => st.copyWith(eyeRestMinutes: options[v]));
            }
          },
        ),
        switchRow(
          s.ar ? 'تقسيم الصفحات الطويلة جدًا' : 'Split very tall pages',
          settings.splitLongPages,
          (v) => notifier.update((st) => st.copyWith(splitLongPages: v)),
          subtitle: s.ar
              ? 'الصور الأطول من المعتاد تُعرض شرائح حتى لا تنهار الذاكرة'
              : 'Over-tall images render in slices so memory never chokes',
        ),
        switchRow(
          s.ar ? 'تكبير فقاعات الكلام' : 'Speech-bubble zoom',
          settings.bubbleZoom,
          (v) => notifier.update((st) => st.copyWith(bubbleZoom: v)),
          subtitle: s.ar
              ? 'اضغط مرتين على أي فقاعة كلام لتكبير موضعها'
              : 'Double-tap any speech bubble to zoom into it',
        ),
      ],
    );
  }
}

// ───────────────────────── الفصول جديدة ─────────────────────────
class NewChaptersSettingsPage extends ConsumerWidget {
  const NewChaptersSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final s = S(settings.arabic);
    final last = settings.lastNewChaptersCheck;
    final lastText = last == 0
        ? (s.ar ? 'لم يتم الفحص بعد' : 'Not checked yet')
        : DateTime.fromMillisecondsSinceEpoch(last).toString().substring(0, 16);
    return SettingsPage(
      title: s.ar ? 'الفصول جديدة' : 'New chapters',
      children: [
        switchRow(
          s.ar ? 'التحقق من فصول جديدة' : 'Check for new chapters',
          settings.checkNewChapters,
          (v) async {
            notifier.update((st) => st.copyWith(checkNewChapters: v));
            if (v) {
              await runNewChaptersCheck(ref, force: true);
            }
          },
        ),
        switchRow(
          s.ar ? 'عبر واي فاي فقط' : 'Wi-Fi only',
          settings.newChaptersWifiOnly,
          (v) => notifier.update((st) => st.copyWith(newChaptersWifiOnly: v)),
        ),
        settingRow(
          title: s.ar ? 'تكرار الفحص' : 'Check frequency',
          subtitle: switch (settings.favNotifyIntervalHours) {
            6 => s.ar ? 'كل 6 ساعات' : 'Every 6 hours',
            12 => s.ar ? 'كل 12 ساعة' : 'Every 12 hours',
            72 => s.ar ? 'كل 3 أيام' : 'Every 3 days',
            _ => s.ar ? 'مرة يوميًا' : 'Once a day',
          },
          onTap: () async {
            final options = [6, 12, 24, 72];
            final names = s.ar
                ? ['كل 6 ساعات', 'كل 12 ساعة', 'مرة يوميًا', 'كل 3 أيام']
                : [
                    'Every 6 hours',
                    'Every 12 hours',
                    'Once a day',
                    'Every 3 days',
                  ];
            final v = await pickOption(
              context,
              s.ar ? 'تكرار الفحص' : 'Check frequency',
              names,
              options.indexOf(settings.favNotifyIntervalHours).clamp(0, 3),
              s,
            );
            if (v != null) {
              notifier.update(
                (st) => st.copyWith(favNotifyIntervalHours: options[v]),
              );
            }
          },
        ),
        settingRow(
          title: s.ar ? 'وقت التنبيه المفضل' : 'Preferred notify time',
          subtitle: settings.favNotifyHour < 0
              ? (s.ar ? 'أي وقت' : 'Any time')
              : '${settings.favNotifyHour}:00',
          onTap: () async {
            final names = [
              s.ar ? 'أي وقت' : 'Any time',
              for (final h in [7, 9, 12, 15, 18, 20, 22]) '$h:00',
            ];
            const values = [-1, 7, 9, 12, 15, 18, 20, 22];
            final v = await pickOption(
              context,
              s.ar ? 'وقت التنبيه المفضل' : 'Preferred notify time',
              names,
              values.indexOf(settings.favNotifyHour).clamp(0, 7),
              s,
            );
            if (v != null) {
              notifier.update((st) => st.copyWith(favNotifyHour: values[v]));
            }
          },
        ),
        settingRow(title: s.ar ? 'آخر فحص' : 'Last check', subtitle: lastText),
        settingRow(
          title: s.ar ? 'افحص الآن' : 'Check now',
          subtitle: s.ar
              ? 'فحص فوري لأعمالك المفضلة من مصادرها نفسها'
              : 'Immediate check of your favourites from their own sources',
          trailing: Icon(Icons.refresh_rounded, color: calmBlue),
          onTap: () async {
            await runNewChaptersCheck(ref, force: true);
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    s.ar ? 'انتهى الفحص — إن وُجد جديد وصلك إشعار واحد مجمّع' : 'Check done — any new chapters arrive as one grouped notification',
                  ),
                ),
              );
            }
          },
        ),
        settingRow(
          title: s.ar ? 'كيف يعمل التنبيه؟' : 'How it works',
          subtitle: s.ar
              ? 'لأعمالك المفضلة فقط، وإشعار واحد مجمّع بكل الجديد دون إزعاج. الفحص يجري عند فتح التطبيق أو العودة إليه بعد مرور المدة المختارة وفي الوقت المفضل.'
              : 'Favourites only, one grouped notification for everything new. Checks run when you open or return to the app after the chosen interval, at your preferred time.',
        ),
      ],
    );
  }
}

/// تنبيه ذكي: فحص فصول المفضلة من مصادرها، بتكرار ووقت يختارهما
/// المستخدم، وإشعار واحد مجمّع بكل الجديد دون إزعاج.
Future<void> runNewChaptersCheck(WidgetRef ref, {bool force = false}) async {
  final settings = ref.read(settingsProvider);
  if (!settings.checkNewChapters) return;
  if (settings.batterySaver && !force) return;
  if (!force) {
    final now = DateTime.now();
    final elapsedMs =
        now.millisecondsSinceEpoch - settings.lastNewChaptersCheck;
    if (elapsedMs < settings.favNotifyIntervalHours * 60 * 60 * 1000) {
      return;
    }
    if (settings.favNotifyHour >= 0 && now.hour < settings.favNotifyHour) {
      return; // ننتظر الوقت المفضل
    }
  }
  if (settings.newChaptersWifiOnly && !await SystemBridge.isWifi()) return;
  final found = await checkNewChapters(
    ref.read(dbProvider),
    ref.read(engineProvider),
    ref.read(settingsProvider.notifier),
  );
  if (found.isEmpty) return;
  final ar = settings.arabic;
  final total = found.fold<int>(0, (a, f) => a + f.$2);
  final body = found
      .map((f) => ar ? '${f.$1}: ${f.$2} فصل جديد' : '${f.$1}: ${f.$2} new')
      .join('\n');
  await SystemBridge.notify(
    ar
        ? 'فصول جديدة في مفضلتك ($total)'
        : 'New chapters in your favourites ($total)',
    body,
  );
}

// ───────────────────────── المزيد / إعدادات أخرى ─────────────────────────
class MoreSettingsPage extends ConsumerWidget {
  const MoreSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final s = S(settings.arabic);
    return SettingsPage(
      title: s.ar ? 'اعدادات اخرى' : 'Other settings',
      children: [
        sectionLabel(s.ar ? 'البيانات' : 'Data'),
        settingRow(
          title: s.ar ? 'النسخ والاستعادة' : 'Backup and restore',
          subtitle: s.ar ? 'الجهاز' : 'Device',
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const BackupSettingsPage()),
          ),
        ),
        const Divider(height: 36),
        sectionLabel(s.ar ? 'شبكة الاتصال' : 'Network'),
        settingRow(
          title: s.ar ? 'الحد الاقصى للتنزيلات' : 'Maximum downloads',
          subtitle: '${settings.maxDownloads}',
          onTap: () async {
            final options = [1, 2, 3, 4, 5, 6, 8, 10];
            final v = await pickOption(
              context,
              s.ar ? 'الحد الاقصى للتنزيلات' : 'Maximum downloads',
              options.map((e) => '$e').toList(),
              options.indexOf(settings.maxDownloads).clamp(0, 7),
              s,
            );
            if (v != null) {
              notifier.update((st) => st.copyWith(maxDownloads: options[v]));
            }
          },
        ),
        switchRow(
          s.ar ? 'التحميل فقط من خلال الواي فاي' : 'Download only over Wi-Fi',
          settings.downloadWifiOnly,
          (v) => notifier.update((st) => st.copyWith(downloadWifiOnly: v)),
        ),
        const Divider(height: 36),
        sectionLabel(s.ar ? 'المساعدة' : 'Help'),
        settingRow(
          title: s.ar ? 'الابلاغ عن مشكلة في التطبيق' : 'Report a problem',
          subtitle: s.ar
              ? 'إرسال سجل الاخطاء إلى المطور'
              : 'Send the error log to the developer',
          onTap: () async {
            final log = await ErrorLog.read();
            await SystemBridge.shareText(
              log.isEmpty
                  ? (s.ar ? 'لا أخطاء مسجلة.' : 'No errors recorded.')
                  : log,
              subject: 'MangaHub error log',
            );
          },
        ),
        settingRow(
          title: s.ar ? 'شروط الاستخدام' : 'Terms of use',
          subtitle: s.ar
              ? 'القواعد التي تنظم استخدام التطبيق والخدمات الاختيارية'
              : 'Rules for using the app and optional services',
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => TextPage(
                title: s.ar ? 'شروط الاستخدام' : 'Terms of use',
                body: s.ar ? _termsAr : _termsEn,
              ),
            ),
          ),
        ),
        settingRow(
          title: s.ar ? 'استيراد من تطبيقات أخرى' : 'Import from other apps',
          subtitle: s.ar
              ? 'Kotatsu وMihon وMangayomi وAidoku وPaperback وقوائم CSV/TXT — مع معاينة قبل التنفيذ'
              : 'Kotatsu, Mihon, Mangayomi, Aidoku, Paperback, CSV/TXT lists — with preview',
          trailing: Icon(Icons.file_download_rounded, color: calmBlue),
          onTap: () => importFromOtherApp(context, ref),
        ),
        settingRow(
          title: s.ar ? 'فحص صحة المصادر الآن' : 'Check source health now',
          subtitle: s.ar
              ? 'يُفحص تلقائيًا عند الفتح على الواي فاي كل 6 ساعات'
              : 'Auto-checked on open over Wi-Fi every 6 hours',
          trailing: Icon(Icons.monitor_heart_rounded, color: calmBlue),
          onTap: () async {
            final degraded = await runSourceHealthCheck(ref, force: true);
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    degraded.isEmpty
                        ? (s.ar
                              ? 'كل مصادرك سليمة'
                              : 'All your sources are healthy')
                        : (s.ar
                              ? 'مصادر متعثرة: ${degraded.join('، ')}'
                              : 'Struggling: ${degraded.join(', ')}'),
                  ),
                ),
              );
            }
          },
        ),
        // محدّث Delta: يظهر في نسخة التوزيع المباشر فقط (Play يحدّث بنفسه).
        // الرابط مدمج في التطبيق (v1.3.3) — لا حقل رابط في الواجهة.
        FutureBuilder<bool>(
          future: DeltaUpdateService().isDirectBuild(),
          builder: (context, snap) {
            if (snap.data != true) return const SizedBox.shrink();
            return settingRow(
              title: s.ar ? 'التحقق من التحديث' : 'Check for updates',
              subtitle: s.ar
                  ? 'تحديث صغير الحجم عند توفر نسخة جديدة'
                  : 'Small delta update when a new version is out',
              trailing: Icon(Icons.system_update_rounded, color: calmBlue),
              onTap: () => DeltaUpdateSheet.show(context, DeltaUpdateService()),
            );
          },
        ),
        GestureDetector(
          onLongPress: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const AdminPanelScreen()),
          ),
          child: settingRow(
            title: s.ar ? 'حول' : 'About',
            subtitle: '${s.version}: 1.4.0',
          ),
        ),
      ],
    );
  }
}

class TextPage extends StatelessWidget {
  final String title;
  final String body;
  const TextPage({super.key, required this.title, required this.body});

  @override
  Widget build(BuildContext context) {
    return SettingsPage(
      title: title,
      children: [
        Text(body, style: const TextStyle(fontSize: 15.5, height: 1.8)),
      ],
    );
  }
}

const _termsAr = '''
MangaHub قارئ شخصي يعرض محتوى من مواقع خارجية يختارها المستخدم بنفسه من قسم الاستكشاف. التطبيق لا يستضيف أي محتوى ولا يملك حقوق الأعمال المعروضة؛ كل عمل يبقى ملكًا لأصحابه وللموقع الذي نُشر عليه.

باستخدامك التطبيق فأنت مسؤول عن اختيار المصادر التي تدخلها وعن احترام قوانين بلدك وحقوق النشر. التنزيل للاستخدام الشخصي فقط، ولا يجوز إعادة نشر الفصول المنزّلة أو بيعها.

قد تتوقف بعض المصادر أو تتغير روابطها دون إشعار لأنها مواقع خارجية لا نتحكم فيها. يُقدَّم التطبيق كما هو دون ضمانات باستمرار عمل أي مصدر.
''';

const _termsEn = '''
MangaHub is a personal reader that displays content from external sites the user chooses in Explore. The app hosts no content and owns no rights to the works shown; each work belongs to its owners and the site that published it.

By using the app you are responsible for the sources you open and for respecting your local laws and copyright. Downloads are for personal use only and must not be redistributed or sold.

Sources may stop working or change domains without notice, as they are external sites we do not control. The app is provided as-is without guarantees that any source will keep working.
''';

// ───────────────────────── النسخ والاستعادة ─────────────────────────
class BackupSettingsPage extends ConsumerWidget {
  const BackupSettingsPage({super.key});

  String _backupName() {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return 'mangahub-backup-${now.year}${two(now.month)}${two(now.day)}-'
        '${two(now.hour)}${two(now.minute)}.json';
  }

  Future<void> _create(BuildContext context, WidgetRef ref, S s) async {
    // تشفير اختياري بكلمة مرور (v1.3.2): AES-256-GCM حقيقي.
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.ar ? 'إنشاء نسخة احتياطية' : 'Create backup'),
        content: Text(
          s.ar
              ? 'النسخة المشفرة لا تُفتح إلا بكلمة مرورك — لو نسيتها لا يمكن استعادتها إطلاقًا.'
              : 'An encrypted backup opens only with your password — if you forget it, it cannot be restored at all.',
          style: const TextStyle(height: 1.6),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'plain'),
            child: Text(s.ar ? 'بدون تشفير' : 'No encryption'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'encrypted'),
            child: Text(s.ar ? 'تشفير بكلمة مرور' : 'Encrypt'),
          ),
        ],
      ),
    );
    if (choice == null || !context.mounted) return;
    String? password;
    if (choice == 'encrypted') {
      password = await _askNewPassword(context, s);
      if (password == null || !context.mounted) return;
    }
    final json = await BackupService.exportJson(
      ref.read(dbProvider),
      ref.read(settingsProvider),
      sourcesJson: ref.read(userSourcesProvider.notifier).exportJson(),
    );
    final content = password == null
        ? json
        : BackupCrypto.encrypt(json, password);
    final name = password == null
        ? _backupName()
        : _backupName().replaceFirst('.json', '-encrypted.json');
    final ok = await SystemBridge.createTextFile(name, content);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? (s.ar ? 'تم حفظ النسخة الاحتياطية' : 'Backup saved')
                : (s.ar ? 'أُلغي الحفظ' : 'Save cancelled'),
          ),
        ),
      );
    }
  }

  Future<String?> _askNewPassword(BuildContext context, S s) async {
    final first = TextEditingController();
    final second = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.ar ? 'كلمة مرور النسخة' : 'Backup password'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              s.ar
                  ? 'اختر كلمة مرور طويلة لا تنساها. لا تُحفظ في التطبيق ولا يمكن استرجاعها.'
                  : 'Choose a long password you will not forget. It is never stored and cannot be recovered.',
              style: const TextStyle(height: 1.6),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: first,
              obscureText: true,
              decoration: InputDecoration(
                labelText: s.ar ? 'كلمة المرور' : 'Password',
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: second,
              obscureText: true,
              decoration: InputDecoration(
                labelText: s.ar ? 'تأكيد كلمة المرور' : 'Confirm password',
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () {
              if (first.text.length < 6) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  SnackBar(
                    content: Text(
                      s.ar
                          ? 'كلمة المرور 6 أحرف على الأقل — والأطول أقوى'
                          : 'At least 6 characters — longer is stronger',
                    ),
                  ),
                );
                return;
              }
              if (first.text != second.text) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  SnackBar(
                    content: Text(
                      s.ar
                          ? 'كلمتا المرور غير متطابقتين'
                          : 'Passwords do not match',
                    ),
                  ),
                );
                return;
              }
              Navigator.pop(ctx, first.text);
            },
            child: Text(s.ar ? 'تشفير وحفظ' : 'Encrypt and save'),
          ),
        ],
      ),
    );
    first.dispose();
    second.dispose();
    return result;
  }

  Future<String?> _askRestorePassword(BuildContext context, S s) async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.ar ? 'نسخة مشفرة' : 'Encrypted backup'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              s.ar ? 'هذه النسخة مشفرة. أدخل كلمة مرورها لفكّها واستعادتها.' : 'This backup is encrypted. Enter its password to decrypt and restore it.',
              style: const TextStyle(height: 1.6),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: controller,
              obscureText: true,
              autofocus: true,
              decoration: InputDecoration(
                labelText: s.ar ? 'كلمة المرور' : 'Password',
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: Text(s.ar ? 'فك التشفير' : 'Decrypt'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  Future<void> _restoreFromText(
    BuildContext context,
    WidgetRef ref,
    S s,
    String? rawText,
  ) async {
    if (rawText == null || rawText.isEmpty) return;
    var text = rawText;
    // نسخة مشفرة: كلمة مرور وفك تشفير قبل أي استبدال. النسخ
    // القديمة غير المشفرة تمر كما كانت (توافق كامل).
    if (BackupCrypto.isEncrypted(text)) {
      final password = await _askRestorePassword(context, s);
      if (password == null || !context.mounted) return;
      try {
        text = BackupCrypto.decrypt(text, password);
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                s.ar
                    ? 'كلمة المرور غير صحيحة أو الملف تالف'
                    : 'Wrong password or corrupt file',
              ),
            ),
          );
        }
        return;
      }
    }
    if (!context.mounted) return;
    // الاستعادة تستبدل المكتبة كلها: تأكيد صريح قبل أي مسح.
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.ar ? 'استعادة النسخة الاحتياطية؟' : 'Restore backup?'),
        content: Text(
          s.ar
              ? 'ستُستبدل مكتبتك وسجلك وإعداداتك الحالية بما في النسخة. هذا لا يمكن التراجع عنه.'
              : 'Your current library, history and settings will be replaced by the backup. This cannot be undone.',
          style: const TextStyle(height: 1.6),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.ar ? 'استعادة' : 'Restore'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      final (count, sourcesJson) = await BackupService.importJson(
        ref.read(dbProvider),
        ref.read(settingsProvider.notifier),
        text,
      );
      if (sourcesJson != null && sourcesJson.isNotEmpty) {
        try {
          ref
              .read(userSourcesProvider.notifier)
              .replaceAll(parseSourcesJson(sourcesJson));
        } catch (_) {}
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              s.ar ? 'تمت الاستعادة: $count عمل' : 'Restored: $count titles',
            ),
          ),
        );
      }
    } catch (e) {
      ErrorLog.log('backup restore: $e');
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              s.ar
                  ? 'الملف ليس نسخة احتياطية صالحة لMangaHub'
                  : 'Not a valid MangaHub backup file',
            ),
          ),
        );
      }
    }
  }

  Future<void> _restore(BuildContext context, WidgetRef ref, S s) async {
    final settings = ref.read(settingsProvider);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: Glass(
          radius: 28,
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                s.ar ? 'استعادة نسخة احتياطية' : 'Restore backup',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 18),
              Pressable(
                onTap: () async {
                  Navigator.pop(ctx);
                  final text = await SystemBridge.pickTextFile();
                  if (context.mounted) {
                    await _restoreFromText(context, ref, s, text);
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 15,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(color: calmBlue.withValues(alpha: 0.5)),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.description_rounded, color: calmBlue),
                      const SizedBox(width: 10),
                      Text(
                        s.ar ? 'اختيار ملف' : 'Choose file',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Pressable(
                onTap: () async {
                  Navigator.pop(ctx);
                  final backups = await SystemBridge.listPublicBackups();
                  if (!context.mounted) return;
                  if (backups.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          s.ar
                              ? 'لا نسخ في Downloads/MangaHub بعد'
                              : 'No backups in Downloads/MangaHub yet',
                        ),
                      ),
                    );
                    return;
                  }
                  final idx = await pickOption(
                    context,
                    s.ar
                        ? 'نسخ في Downloads/MangaHub'
                        : 'Backups in Downloads/MangaHub',
                    backups.map((f) => f['name'] ?? '').toList(),
                    0,
                    s,
                  );
                  if (idx == null || !context.mounted) return;
                  final text = await SystemBridge.readUriText(
                    backups[idx]['uri']!,
                  );
                  if (context.mounted) {
                    await _restoreFromText(context, ref, s, text);
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 15,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(color: calmBlue.withValues(alpha: 0.5)),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.download_rounded, color: calmBlue),
                      const SizedBox(width: 10),
                      Text(
                        s.ar
                            ? 'من Downloads/MangaHub'
                            : 'From Downloads/MangaHub',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Pressable(
                onTap: () async {
                  Navigator.pop(ctx);
                  final folder =
                      settings.autoBackupFolderUri ??
                      await SystemBridge.pickFolder();
                  if (folder == null || !context.mounted) return;
                  final files = await SystemBridge.listFolderFiles(folder);
                  final backups = files
                      .where((f) => (f['name'] ?? '').endsWith('.json'))
                      .toList();
                  if (!context.mounted) return;
                  if (backups.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          s.ar
                              ? 'لا نسخ محلية سابقة في هذا المجلد'
                              : 'No previous local backups in this folder',
                        ),
                      ),
                    );
                    return;
                  }
                  final idx = await pickOption(
                    context,
                    s.ar ? 'نسخ محلية سابقة' : 'Previous local backups',
                    backups.map((f) => f['name'] ?? '').toList(),
                    0,
                    s,
                  );
                  if (idx == null || !context.mounted) return;
                  final text = await SystemBridge.readUriText(
                    backups[idx]['uri']!,
                  );
                  if (context.mounted) {
                    await _restoreFromText(context, ref, s, text);
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 15,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(color: calmBlue.withValues(alpha: 0.5)),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.folder_rounded, color: calmBlue),
                      const SizedBox(width: 10),
                      Text(
                        s.ar ? 'اختيار مجلد النسخ' : 'Choose backup folder',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final s = S(settings.arabic);
    return SettingsPage(
      title: s.ar ? 'النسخ والاستعادة' : 'Backup and restore',
      children: [
        settingRow(
          title: s.ar ? 'إنشاء نسخة احتياطية' : 'Create backup',
          subtitle: s.ar ? 'حفظ ملف على الجهاز' : 'Save a file on the device',
          onTap: () => _create(context, ref, s),
        ),
        settingRow(
          title: s.ar ? 'استعادة نسخة احتياطية' : 'Restore backup',
          subtitle: s.ar
              ? 'من ملف أو النسخ المحفوظة'
              : 'From a file or saved backups',
          onTap: () => _restore(context, ref, s),
        ),
        const Divider(height: 36),
        switchRow(
          s.ar ? 'النسخ التلقائي' : 'Automatic backup',
          settings.autoBackup,
          (v) async {
            notifier.update((st) => st.copyWith(autoBackup: v));
            if (v) await runAutoBackup(ref, force: true);
          },
          subtitle: settings.autoBackup
              ? (s.ar ? 'في Downloads/MangaHub' : 'In Downloads/MangaHub')
              : (s.ar ? 'متوقف' : 'Off'),
        ),
        if (settings.autoBackup) ...[
          settingRow(
            title: s.ar ? 'جدولة النسخ التلقائي' : 'Backup schedule',
            subtitle: switch (settings.autoBackupScheduleDays) {
              1 => s.ar ? 'يوميًا' : 'Daily',
              3 => s.ar ? 'كل 3 أيام' : 'Every 3 days',
              14 => s.ar ? 'كل أسبوعين' : 'Every 2 weeks',
              30 => s.ar ? 'شهريًا' : 'Monthly',
              _ => s.ar ? 'أسبوعيًا' : 'Weekly',
            },
            onTap: () async {
              final options = [1, 3, 7, 14, 30];
              final names = s.ar
                  ? ['يوميًا', 'كل 3 أيام', 'أسبوعيًا', 'كل أسبوعين', 'شهريًا']
                  : [
                      'Daily',
                      'Every 3 days',
                      'Weekly',
                      'Every 2 weeks',
                      'Monthly',
                    ];
              final v = await pickOption(
                context,
                s.ar ? 'جدولة النسخ التلقائي' : 'Backup schedule',
                names,
                options.indexOf(settings.autoBackupScheduleDays).clamp(0, 4),
                s,
              );
              if (v != null) {
                notifier.update(
                  (st) => st.copyWith(autoBackupScheduleDays: options[v]),
                );
              }
            },
          ),
          settingRow(
            title: s.ar ? 'مكان النسخة' : 'Backup location',
            subtitle: settings.autoBackupFolderUri == null
                ? (s.ar
                      ? 'Downloads/MangaHub — انسخ المجلد لهاتفك الجديد واسترجع منه كل شيء: المكتبة والتقدم والإعدادات والمصادر'
                      : 'Downloads/MangaHub — copy the folder to a new phone and restore everything: library, progress, settings and sources')
                : (s.ar ? 'مجلد اخترته بنفسك' : 'A folder you chose'),
          ),
          settingRow(
            title: s.ar
                ? 'مجلد نسخ مخصص (اختياري)'
                : 'Custom backup folder (optional)',
            subtitle: s.ar
                ? 'بدل Downloads/MangaHub، أو العودة للافتراضي'
                : 'Instead of Downloads/MangaHub, or back to default',
            onTap: () async {
              final choice = await pickOption(
                context,
                s.ar ? 'مكان النسخ التلقائي' : 'Automatic backup place',
                s.ar
                    ? ['Downloads/MangaHub (افتراضي)', 'اختيار مجلد…']
                    : ['Downloads/MangaHub (default)', 'Choose folder…'],
                settings.autoBackupFolderUri == null ? 0 : 1,
                s,
              );
              if (choice == 0) {
                ref.read(settingsProvider.notifier).clearAutoBackupFolder();
                await runAutoBackup(ref, force: true);
              } else if (choice == 1) {
                final folder = await SystemBridge.pickFolder();
                if (folder != null) {
                  notifier.update(
                    (st) => st.copyWith(autoBackupFolderUri: folder),
                  );
                  await runAutoBackup(ref, force: true);
                }
              }
            },
          ),
          settingRow(
            title: s.ar ? 'عدد النسخ المحتفظ بها' : 'Backups to keep',
            subtitle: settings.backupKeepCount <= 0
                ? (s.ar
                      ? 'بلا حد — لا حذف تلقائي'
                      : 'Unlimited — no automatic deletion')
                : (s.ar
                      ? 'أحدث ${settings.backupKeepCount} نسخ، والأقدم يُحذف تلقائيًا'
                      : 'Newest ${settings.backupKeepCount}, older ones deleted automatically'),
            onTap: () async {
              final options = [3, 5, 10, 20, 0];
              final names = s.ar
                  ? ['3 نسخ', '5 نسخ', '10 نسخ', '20 نسخة', 'بلا حد']
                  : ['3', '5', '10', '20', 'Unlimited'];
              final current = options.indexOf(settings.backupKeepCount);
              final v = await pickOption(
                context,
                s.ar ? 'عدد النسخ المحتفظ بها' : 'Backups to keep',
                names,
                current < 0 ? 1 : current,
                s,
              );
              if (v != null) {
                notifier.update(
                  (st) => st.copyWith(backupKeepCount: options[v]),
                );
              }
            },
          ),
          settingRow(
            title: s.ar ? 'انسخ الآن' : 'Back up now',
            trailing: Icon(Icons.backup_rounded, color: calmBlue),
            onTap: () async {
              await runAutoBackup(ref, force: true);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      s.ar
                          ? 'حُفظت نسخة في Downloads/MangaHub'
                          : 'Backup saved in Downloads/MangaHub',
                    ),
                  ),
                );
              }
            },
          ),
        ],
        settingRow(
          title: s.ar ? 'حول النسخ الاحتياطي' : 'About backups',
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => TextPage(
                title: s.ar ? 'حول النسخ الاحتياطي' : 'About backups',
                body: s.ar
                    ? 'النسخة الاحتياطية ملف JSON يحفظ مكتبتك وفئات المفضلة وتقدم القراءة والسجل والإحصائيات والإعدادات وسجل البحث. لا يحفظ الفصول المنزّلة نفسها ولا كوكيز تحقق المصادر. الاستعادة تستبدل البيانات الحالية بما في النسخة. النسخ التلقائي يحفظ نسخة في المجلد الذي اخترته مرة في الأسبوع عند فتح التطبيق، ويحتفظ بالعدد الذي اخترته ويحذف الأقدم تلقائيًا. النسخة اليدوية يمكن تشفيرها بكلمة مرور (AES-256-GCM)؛ النسخ التلقائية غير مشفرة لأن كلمة المرور لا تُحفظ في التطبيق أبدًا.'
                    : 'A backup is a JSON file holding your library, favourite categories, reading progress, history, statistics, settings and search history. It does not hold downloaded chapters or source verification cookies. Restoring replaces current data with the backup. Automatic backup saves a copy to your chosen folder once a week when the app opens, keeping the number you chose and deleting older ones. A manual backup can be encrypted with a password (AES-256-GCM); automatic backups are not encrypted because the password is never stored in the app.',
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// تدوير النسخ (v1.3.2): حذف الأقدم فوق العدد الذي اختاره
/// المستخدم، في مكان النسخ التلقائي نفسه فقط، وملفات
/// mangahub-backup-* وحدها — لا يُمس أي ملف آخر.
Future<void> _rotateBackups(AppSettings settings) async {
  final keep = settings.backupKeepCount;
  if (keep <= 0) return;
  try {
    final folder = settings.autoBackupFolderUri;
    final List<Map<String, String>> files;
    if (folder != null && folder.isNotEmpty) {
      files = await SystemBridge.listFolderFiles(folder);
    } else {
      files = await SystemBridge.listPublicBackups();
    }
    final byName = {
      for (final f in files)
        if (f['name'] != null && f['uri'] != null) f['name']!: f['uri']!,
    };
    final sorted = sortBackupsNewestFirst(byName.keys);
    for (final name in backupsToDelete(sorted, keep)) {
      final uri = byName[name];
      if (uri != null) await SystemBridge.deleteUri(uri);
    }
  } catch (e) {
    ErrorLog.log('backup rotation: $e');
  }
}

/// نسخ تلقائي مجدول إلى Downloads/MangaHub (أو مجلد مخصص)
/// عند فتح التطبيق أو العودة إليه بعد مرور المدة المختارة.
/// النسخة تشمل المكتبة والتقدم والإعدادات والمصادر.
Future<void> runAutoBackup(WidgetRef ref, {bool force = false}) async {
  final settings = ref.read(settingsProvider);
  if (!settings.autoBackup) return;
  final now = DateTime.now().millisecondsSinceEpoch;
  final interval =
      settings.autoBackupScheduleDays.clamp(1, 30) * 24 * 60 * 60 * 1000;
  if (!force && now - settings.lastAutoBackup < interval) return;
  try {
    final json = await BackupService.exportJson(
      ref.read(dbProvider),
      settings,
      sourcesJson: ref.read(userSourcesProvider.notifier).exportJson(),
    );
    final d = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final name =
        'mangahub-backup-${d.year}${two(d.month)}${two(d.day)}-'
        '${two(d.hour)}${two(d.minute)}.json';
    bool ok;
    final folder = settings.autoBackupFolderUri;
    if (folder != null && folder.isNotEmpty) {
      ok = await SystemBridge.writeToFolder(folder, name, json);
    } else {
      final uri = await SystemBridge.writePublicDownload(
        'backups',
        name,
        Uint8List.fromList(utf8.encode(json)),
        mime: 'application/json',
      );
      ok = uri != null;
    }
    if (ok) {
      ref
          .read(settingsProvider.notifier)
          .update((st) => st.copyWith(lastAutoBackup: now));
      await _rotateBackups(settings);
    }
  } catch (e) {
    ErrorLog.log('auto backup: $e');
  }
}

// ───────────────────────── القفل والمكتبة المخفية ─────────────────────────
class LockSettingsPage extends ConsumerStatefulWidget {
  const LockSettingsPage({super.key});
  @override
  ConsumerState<LockSettingsPage> createState() => _LockSettingsPageState();
}

class _LockSettingsPageState extends ConsumerState<LockSettingsPage> {
  bool _hasPin = false;
  bool _biometricAvailable = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final has = await AppLockService.hasPin();
    final bio = await SystemBridge.biometricAvailable();
    if (mounted) {
      setState(() {
        _hasPin = has;
        _biometricAvailable = bio;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final s = S(settings.arabic);
    final timeoutNames = s.ar
        ? [
            'فور الخروج من التطبيق',
            'بعد دقيقة',
            'بعد 5 دقائق',
            'بعد 15 دقيقة',
            'بعد 30 دقيقة',
          ]
        : [
            'Immediately on exit',
            'After 1 minute',
            'After 5 minutes',
            'After 15 minutes',
            'After 30 minutes',
          ];
    const timeoutValues = [0, 1, 5, 15, 30];
    final timeoutIndex = timeoutValues
        .indexOf(settings.lockTimeoutMinutes)
        .clamp(0, 4);
    return SettingsPage(
      title: s.ar ? 'القفل والمكتبة المخفية' : 'Lock & hidden library',
      children: [
        switchRow(
          s.ar ? 'قفل التطبيق برقم سري' : 'Lock app with PIN',
          settings.appLockEnabled && _hasPin,
          (v) async {
            if (v) {
              if (_hasPin) {
                notifier.update((st) => st.copyWith(appLockEnabled: true));
              } else {
                await showPinSetup(context, ref);
                await _refresh();
              }
            } else {
              final ok = await authenticateUser(
                context,
                ref,
                title: s.ar ? 'أكّد لإيقاف القفل' : 'Confirm to disable',
              );
              if (ok) {
                notifier.update((st) => st.copyWith(appLockEnabled: false));
              }
            }
          },
          subtitle: s.ar
              ? 'يقفل التطبيق كله، والمكتبة المخفية لا تظهر إلا بعد فتحه'
              : 'Locks the whole app; hidden titles show only after unlocking',
        ),
        if (_hasPin) ...[
          settingRow(
            title: s.ar ? 'تغيير الرقم السري' : 'Change PIN',
            onTap: () async {
              final ok = await authenticateUser(
                context,
                ref,
                title: s.ar ? 'الرقم الحالي' : 'Current PIN',
              );
              if (!ok || !context.mounted) return;
              // إعداد جديد يولّد كود استرجاع جديدًا أيضًا.
              await showPinSetup(context, ref);
              await _refresh();
            },
          ),
          settingRow(
            title: s.ar ? 'نسيت الرقم السري؟' : 'Forgot PIN?',
            subtitle: s.ar
                ? 'الاسترجاع بكود الاسترجاع دون فقدان أي بيانات'
                : 'Recover with your recovery code, no data lost',
            onTap: () => showPinRecovery(context, ref),
          ),
          settingRow(
            title: s.ar ? 'إلغاء الرقم السري نهائيًا' : 'Remove PIN entirely',
            onTap: () async {
              final ok = await authenticateUser(
                context,
                ref,
                title: s.ar ? 'أكّد الإلغاء' : 'Confirm removal',
              );
              if (!ok) return;
              await AppLockService.clearPin();
              notifier.update((st) => st.copyWith(appLockEnabled: false));
              await _refresh();
            },
          ),
        ],
        const Divider(height: 36),
        switchRow(
          s.ar ? 'الفتح بالبصمة' : 'Unlock with fingerprint',
          settings.lockUseBiometric,
          _biometricAvailable
              ? (v) => notifier.update((st) => st.copyWith(lockUseBiometric: v))
              : (_) {},
          subtitle: _biometricAvailable
              ? (s.ar
                    ? 'بصمة مسجلة على الجهاز؛ الرقم السري يبقى بديلًا'
                    : 'Device fingerprint; PIN remains as fallback')
              : (s.ar
                    ? 'لا بصمة مسجلة على هذا الجهاز'
                    : 'No fingerprint enrolled on this device'),
        ),
        settingRow(
          title: s.ar ? 'القفل بعد الخروج' : 'Lock after leaving',
          subtitle: timeoutNames[timeoutIndex],
          onTap: () async {
            final v = await pickOption(
              context,
              s.ar ? 'القفل بعد الخروج' : 'Lock after leaving',
              timeoutNames,
              timeoutIndex,
              s,
            );
            if (v != null) {
              notifier.update(
                (st) => st.copyWith(lockTimeoutMinutes: timeoutValues[v]),
              );
            }
          },
        ),
        const Divider(height: 36),
        switchRow(
          s.ar ? 'حماية الشاشة' : 'Screen protection',
          settings.secureScreen,
          (v) => notifier.update((st) => st.copyWith(secureScreen: v)),
          subtitle: s.ar
              ? 'منع لقطات الشاشة والتسجيل ومعاينة المهام الأخيرة (مطفي افتراضيًا)'
              : 'Block screenshots, recording and recent-apps preview (off by default)',
        ),
        settingRow(
          title: s.ar ? 'المكتبة المخفية' : 'Hidden library',
          subtitle: s.ar
              ? 'من المكتبة ← مخفية، بعد فتح القفل. أخفِ عملًا من قائمة صفحته (⋮ ← إخفاء/إظهار العمل)، ولن يظهر في المكتبة أو السجل أو البحث أو الويدجت.'
              : 'Library, Hidden, after unlocking. Hide a title from its page menu; it will not appear in library, history, search or the widget.',
        ),
      ],
    );
  }
}
