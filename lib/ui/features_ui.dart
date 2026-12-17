import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/models.dart';
import '../core/settings.dart';
import '../data/cloud.dart';
import '../data/db.dart';
import '../data/import_other.dart';
import '../data/services.dart';
import '../main.dart' show dbProvider;
import '../sources/engine.dart';
import '../sources/source.dart';
import '../sources/sources_store.dart';
import 'widgets.dart';

// ───────────────────── 1) فحص صحة المصادر تلقائيًا ─────────────────────

const _healthCooldownMs = 6 * 60 * 60 * 1000; // كل 6 ساعات كحد أقصى

/// فحص مصادر المستخدم عند الفتح (واي فاي + تهدئة 6 ساعات) أو يدويًا.
/// عند تدهور مصدر: تنبيه داخل التطبيق + إشعار + بلاغ لقاعدة البيانات،
/// أو حفظ البلاغ محليًا للإرسال عند توفر الربط.
/// يرجع أسماء المصادر المتدهورة.
Future<List<String>> runSourceHealthCheck(WidgetRef ref,
    {bool force = false}) async {
  final prefs = await SharedPreferences.getInstance();
  final now = DateTime.now().millisecondsSinceEpoch;
  final last = prefs.getInt('lastHealthCheck') ?? 0;
  if (!force && now - last < _healthCooldownMs) return const [];
  if (!force && !await SystemBridge.isWifi()) return const [];
  await prefs.setInt('lastHealthCheck', now);

  final sources =
      ref.read(userSourcesProvider).where((c) => c.enabled).toList();
  if (sources.isEmpty) return const [];
  final engine = ref.read(engineProvider);
  final before = Map<String, String>.from(
      ref.read(settingsProvider).sourceHealth);
  final degraded = <String>[];

  for (final config in sources) {
    String health;
    try {
      final items = await engine
          .latestOf(config)
          .timeout(const Duration(seconds: 25));
      health = items.isEmpty ? 'down' : 'ok';
      if (items.isEmpty) {
        ref.read(settingsProvider.notifier).setHealth(config.id, 'down');
      }
    } on SourceFailure catch (e) {
      health = e.captcha ? 'captcha' : 'down';
    } catch (_) {
      health = 'down';
    }
    final was = (before[config.id] ?? '').split('|').first;
    if (health != 'ok' && was != health) {
      degraded.add(config.name);
      await _reportOrQueue(ref, config,
          'فحص صحة تلقائي: $health (أماكن السحب لا ترجع نتائج أو الرابط تغيّر)');
    }
  }
  // إرسال البلاغات المحفوظة محليًا إن توفر الربط الآن.
  await _flushQueuedReports(ref);

  if (degraded.isNotEmpty) {
    final ar = ref.read(settingsProvider).arabic;
    await SystemBridge.notify(
      ar ? 'تنبيه مصادر مانجا هاب' : 'Manga Hub source alert',
      ar
          ? 'مصادر تحتاج انتباهك: ${degraded.join('، ')}'
          : 'Sources needing attention: ${degraded.join(', ')}',
    );
  }
  return degraded;
}

Future<void> _reportOrQueue(
    WidgetRef ref, SourceConfig config, String note) async {
  final cloud = ref.read(cloudConfigProvider);
  if (cloud.hasSupabase &&
      await CloudService.reportBrokenSource(cloud, config, note)) {
    return;
  }
  final prefs = await SharedPreferences.getInstance();
  final queue = prefs.getStringList('pendingSourceReports') ?? [];
  queue.add(jsonEncode({
    'source': config.toJson(),
    'note': note,
    'at': DateTime.now().millisecondsSinceEpoch,
  }));
  await prefs.setStringList('pendingSourceReports', queue);
}

Future<void> _flushQueuedReports(WidgetRef ref) async {
  final cloud = ref.read(cloudConfigProvider);
  if (!cloud.hasSupabase) return;
  final prefs = await SharedPreferences.getInstance();
  final queue = prefs.getStringList('pendingSourceReports') ?? [];
  if (queue.isEmpty) return;
  final remaining = <String>[];
  for (final raw in queue) {
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final config = SourceConfig.fromJson(
          Map<String, dynamic>.from(decoded['source'] as Map));
      final ok = await CloudService.reportBrokenSource(
          cloud, config, decoded['note']?.toString() ?? '');
      if (!ok) remaining.add(raw);
    } catch (_) {
      // بلاغ تالف محليًا: يُحذف بدل إعاقة البقية.
    }
  }
  await prefs.setStringList('pendingSourceReports', remaining);
}

// ───────────────────── 2) نقل التقدم بين مصدرين ─────────────────────

/// نقل عمل بقرار المستخدم فقط: يختار مصدرًا آخر، يبحث فيه بنفسه،
/// يؤكد العمل المقابل، فتنتقل المفضلة والفئات وموضع القراءة.
/// لا دمج تلقائي ولا وضع تلقائي.
Future<void> showTransferSheet(
    BuildContext context, WidgetRef ref, MangaItem item) async {
  final s = S(ref.read(settingsProvider).arabic);
  final targets = ref
      .read(userSourcesProvider)
      .where((c) => c.enabled && c.id != item.sourceId)
      .toList();
  if (targets.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(s.ar
            ? 'لا مصدر آخر مفعّل للنقل إليه — أضف مصدرًا من الاستكشاف أولًا'
            : 'No other enabled source to transfer to')));
    return;
  }
  final target = await showModalBottomSheet<SourceConfig>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.all(18),
          child: Text(
              s.ar
                  ? 'انقل «${item.title}» إلى أي مصدر؟'
                  : 'Transfer "${item.title}" to which source?',
              style:
                  const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        ),
        for (final c in targets)
          ListTile(
            leading: SourceIcon(config: c, size: 40),
            title: Text(c.name),
            onTap: () => Navigator.pop(ctx, c),
          ),
        const SizedBox(height: 12),
      ]),
    ),
  );
  if (target == null || !context.mounted) return;

  // بحث يدوي في المصدر الهدف بنفس العنوان، والمستخدم يختار المقابل.
  List<MangaItem> results;
  try {
    results = await ref.read(engineProvider).searchIn(target, item.title);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(s.ar
              ? 'تعذّر البحث في ${target.name}: $e'
              : 'Search failed in ${target.name}')));
    }
    return;
  }
  if (!context.mounted) return;
  if (results.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(s.ar
            ? 'لم أجد «${item.title}» في ${target.name}'
            : 'Not found in ${target.name}')));
    return;
  }
  final chosen = await showModalBottomSheet<MangaItem>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.all(18),
          child: Text(
              s.ar
                  ? 'اختر العمل المقابل في ${target.name}'
                  : 'Pick the matching work in ${target.name}',
              style:
                  const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        ),
        Flexible(
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: results.length,
            itemBuilder: (_, i) => ListTile(
              leading: CoverImage(url: results[i].coverUrl, width: 42),
              title: Text(results[i].title),
              subtitle: results[i].latestChapter == null
                  ? null
                  : Text(results[i].latestChapter!),
              onTap: () => Navigator.pop(ctx, results[i]),
            ),
          ),
        ),
        const SizedBox(height: 12),
      ]),
    ),
  );
  if (chosen == null || !context.mounted) return;

  final db = ref.read(dbProvider);
  final oldRow = await db.mangaByKey(item.key);
  final oldHistory = await db.historyFor(item.key);
  if (!context.mounted) return;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(s.ar ? 'تأكيد النقل' : 'Confirm transfer'),
      content: Text(s.ar
          ? 'سينتقل «${item.title}» إلى ${target.name} بالمفضلة والفئات'
              '${oldHistory != null ? ' وموضع القراءة (فصل ${oldHistory.chapterNumber.toStringAsFixed(0)}، صفحة ${oldHistory.lastPage + 1})' : ''}. '
              'سيُزال من مفضلة المصدر الحالي.'
          : 'Move to ${target.name} with favourite, categories and reading position.'),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.ar ? 'إلغاء' : 'Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.ar ? 'انقل' : 'Transfer')),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;

  try {
    await _applyTransfer(ref, item, chosen, oldRow, oldHistory);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(s.ar
              ? 'تم نقل «${chosen.title}» إلى ${target.name}'
              : 'Transferred to ${target.name}')));
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(s.ar ? 'تعذّر النقل: $e' : 'Transfer failed: $e')));
    }
  }
}

Future<void> _applyTransfer(WidgetRef ref, MangaItem from, MangaItem to,
    MangaRow? oldRow, HistoryRow? oldHistory) async {
  final db = ref.read(dbProvider);
  await db.upsertManga(
    key: to.key,
    sourceId: to.sourceId,
    url: to.url,
    title: to.title,
    coverUrl: to.coverUrl,
    favourite: oldRow?.favourite ?? true,
  );
  // الفئات تنتقل كما هي.
  final links = await (db.select(db.categoryMangaRows)
        ..where((t) => t.mangaKey.equals(from.key)))
      .get();
  for (final link in links) {
    await db.setMangaInCategory(link.categoryId, to.key, true);
    await db.setMangaInCategory(link.categoryId, from.key, false);
  }
  // موضع القراءة: الفصل بنفس الرقم في المصدر الجديد إن وُجد.
  if (oldHistory != null) {
    final details = await ref.read(engineProvider).details(to);
    ChapterItem? match;
    for (final ch in details.chapters) {
      if (ch.number == oldHistory.chapterNumber) {
        match = ch;
        break;
      }
    }
    match ??= details.chapters.isEmpty
        ? null
        : details.chapters.reduce(
            (a, b) => (a.number - oldHistory.chapterNumber).abs() <
                    (b.number - oldHistory.chapterNumber).abs()
                ? a
                : b);
    if (match != null) {
      await db.saveProgress(
        mangaKey: to.key,
        chapterUrl: match.url,
        chapterTitle: match.title,
        chapterNumber: match.number,
        lastPage: oldHistory.lastPage,
        totalPages: oldHistory.totalPages,
      );
      // الفصول الأقدم تُعلَّم مقروءة.
      for (final ch in details.chapters) {
        if (ch.number < match.number) {
          await db.into(db.chapterRows).insertOnConflictUpdate(
                ChapterRowsCompanion.insert(
                  mangaKey: to.key,
                  url: ch.url,
                  title: ch.title,
                  number: Value(ch.number),
                  read: const Value(true),
                ),
              );
        }
      }
    }
    await (db.delete(db.historyRows)
          ..where((t) => t.mangaKey.equals(from.key)))
        .go();
  }
  // إزالة من مفضلة المصدر القديم (نقل لا نسخ).
  await db.upsertManga(
    key: from.key,
    sourceId: from.sourceId,
    url: from.url,
    title: from.title,
    coverUrl: from.coverUrl,
    favourite: false,
  );
}

// ───────────────────── 3) استيراد من تطبيقات أخرى ─────────────────────

Future<void> importFromOtherApp(BuildContext context, WidgetRef ref) async {
  final s = S(ref.read(settingsProvider).arabic);
  final bytes = await SystemBridge.pickBinaryFile();
  if (bytes == null || !context.mounted) return;
  final ImportPreview preview;
  try {
    preview = parseOtherAppBackup(bytes);
  } on FormatException catch (e) {
    if (context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(s.ar ? 'تعذّر الاستيراد' : 'Import failed'),
          content: Text(e.message),
          actions: [
            FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(s.ar ? 'حسنًا' : 'OK')),
          ],
        ),
      );
    }
    return;
  }
  if (!context.mounted) return;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(s.ar ? 'معاينة الاستيراد' : 'Import preview'),
      content: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(s.ar
              ? 'الصيغة: ${preview.format}\n'
                  'الأعمال: ${preview.items.length} '
                  '(مفضلة: ${preview.favourites}، بتقدم قراءة: ${preview.withProgress})'
              : 'Format: ${preview.format}\nWorks: ${preview.items.length}'),
          const SizedBox(height: 10),
          for (final item in preview.items.take(8))
            Text('• ${item.title}'
                '${item.chapterNumber > 0 ? ' — فصل ${item.chapterNumber.toStringAsFixed(0)}' : ''}'),
          if (preview.items.length > 8)
            Text(s.ar
                ? '…و${preview.items.length - 8} عملًا آخر'
                : '…and ${preview.items.length - 8} more'),
          for (final w in preview.warnings) ...[
            const SizedBox(height: 6),
            Text('⚠ $w'),
          ],
          const SizedBox(height: 10),
          Text(s.ar
              ? 'الأعمال التي مصدرها غير مضاف عندك تُحفظ في المكتبة، '
                  'وتنقلها لمصدرك من صفحة العمل ← «نقل إلى مصدر آخر».'
              : 'Works whose source is not added are kept in the library for manual transfer.'),
        ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.ar ? 'إلغاء' : 'Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.ar ? 'استورد' : 'Import')),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;

  final db = ref.read(dbProvider);
  final userSources = ref.read(userSourcesProvider);
  final categoryIds = <String, int>{};
  for (final c in await db.select(db.categoryRows).get()) {
    categoryIds[c.name] = c.id;
  }
  var imported = 0;
  var unmatched = 0;
  for (final item in preview.items) {
    // مطابقة المصدر باسم أو نطاق من مصادر المستخدم؛ وإلا «مستورد».
    SourceConfig? match;
    for (final c in userSources) {
      final domain = CloudService.normalizeDomain(c.baseUrl);
      if (item.sourceName.toLowerCase().contains(c.id.toLowerCase()) ||
          item.url.contains(domain)) {
        match = c;
        break;
      }
    }
    final sourceId = match?.id ?? 'imported';
    if (match == null) unmatched++;
    final url = item.url.startsWith('http') || match == null
        ? item.url
        : '${match.baseUrl}${item.url.startsWith('/') ? '' : '/'}${item.url}';
    final key = '$sourceId|$url';
    await db.upsertManga(
      key: key,
      sourceId: sourceId,
      url: url,
      title: item.title,
      coverUrl: item.coverUrl,
      favourite: item.favourite,
    );
    for (final name in item.categories) {
      final id = categoryIds[name] ??= await db.addCategory(name);
      await db.setMangaInCategory(id, key, true);
    }
    if (item.chapterNumber > 0) {
      await db.saveProgress(
        mangaKey: key,
        chapterUrl: url,
        chapterTitle: 'فصل ${item.chapterNumber.toStringAsFixed(0)}',
        chapterNumber: item.chapterNumber,
        lastPage: item.page,
        totalPages: 0,
      );
    }
    imported++;
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(s.ar
            ? 'تم استيراد $imported عملًا'
                '${unmatched > 0 ? '، منها $unmatched مصدرها غير مضاف بعد (انقلها يدويًا)' : ''}'
            : 'Imported $imported works')));
  }
}

// ───────────────────── 5) لوحة تحكم أماكن السحب ─────────────────────

/// لوحة تحكم أحمد: محمية بكلمة يضعها بنفسه، ومفتاح إدارة Supabase
/// يدخله بنفسه ولا يوجد أي مفتاح داخل التطبيق المنشور.
class AdminPanelScreen extends ConsumerStatefulWidget {
  const AdminPanelScreen({super.key});
  @override
  ConsumerState<AdminPanelScreen> createState() => _AdminPanelScreenState();
}

class _AdminPanelScreenState extends ConsumerState<AdminPanelScreen> {
  bool _unlocked = false;
  bool _hasPassword = false;
  final _password = TextEditingController();
  final _serviceKey = TextEditingController();
  final _json = TextEditingController();
  String _status = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _hasPassword = (prefs.getString('adminPasswordHash') ?? '').isNotEmpty;
      _serviceKey.text = prefs.getString('adminServiceKey') ?? '';
    });
  }

  String _hash(String v) {
    // تجزئة بسيطة محلية لقفل الواجهة فقط (ليست حماية خادم).
    var h = 5381;
    for (final c in v.codeUnits) {
      h = ((h << 5) + h + c) & 0x7fffffff;
    }
    return h.toString();
  }

  Future<void> _unlock() async {
    final prefs = await SharedPreferences.getInstance();
    final s = S(ref.read(settingsProvider).arabic);
    if (!_hasPassword) {
      if (_password.text.trim().length < 4) {
        setState(() => _status = s.ar
            ? 'ضع كلمة تحكم من 4 أحرف على الأقل'
            : 'Set a password of at least 4 characters');
        return;
      }
      await prefs.setString(
          'adminPasswordHash', _hash(_password.text.trim()));
      setState(() {
        _hasPassword = true;
        _unlocked = true;
        _status = '';
      });
      return;
    }
    if (_hash(_password.text.trim()) ==
        prefs.getString('adminPasswordHash')) {
      setState(() {
        _unlocked = true;
        _status = '';
      });
    } else {
      setState(() => _status = s.ar ? 'كلمة غير صحيحة' : 'Wrong password');
    }
  }

  SourceConfig? _parseEdited() {
    try {
      final list = parseSourcesJson(_json.text);
      return list.isEmpty ? null : list.first;
    } catch (_) {
      return null;
    }
  }

  Future<void> _upload() async {
    final s = S(ref.read(settingsProvider).arabic);
    final config = _parseEdited();
    final cloud = ref.read(cloudConfigProvider);
    if (config == null) {
      setState(() => _status = s.ar
          ? 'JSON غير صالح — راجع أماكن السحب'
          : 'Invalid JSON');
      return;
    }
    if (!cloud.hasSupabase || _serviceKey.text.trim().isEmpty) {
      setState(() => _status = s.ar
          ? 'صدّر JSON كملف، أو أدخل مفتاح الإدارة هنا للرفع المباشر'
          : 'Enter Supabase URL and service key, or export JSON');
      return;
    }
    setState(() => _busy = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('adminServiceKey', _serviceKey.text.trim());
      final domain = CloudService.normalizeDomain(config.baseUrl);
      final res = await Dio().post(
        '${cloud.supabaseUrl.replaceAll(RegExp(r'/+$'), '')}'
        '/rest/v1/manga_sources?on_conflict=id',
        data: {
          'id': config.id,
          'domain': domain,
          'name': config.name,
          'version': config.version,
          'source_json': config.toJson(),
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        options: Options(headers: {
          'apikey': _serviceKey.text.trim(),
          'Authorization': 'Bearer ${_serviceKey.text.trim()}',
          'Content-Type': 'application/json',
          'Prefer': 'resolution=merge-duplicates',
        }),
      );
      // طبّقه محليًا أيضًا حتى ترى أثره فورًا.
      ref.read(userSourcesProvider.notifier).addOrUpdate(config);
      setState(() => _status = s.ar
          ? 'تم رفع «${config.name}» إصدار ${config.version} لقاعدة البيانات (${res.statusCode})'
          : 'Uploaded ${config.name} v${config.version}');
    } catch (e) {
      setState(() => _status = s.ar
          ? 'تعذّر الرفع: $e — صدّر JSON كملف بدلًا من ذلك'
          : 'Upload failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _password.dispose();
    _serviceKey.dispose();
    _json.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S(ref.watch(settingsProvider).arabic);
    final sources = ref.watch(userSourcesProvider);
    return Scaffold(
      body: GlowBackground(
        child: SafeArea(
          child: ListView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 48),
            children: [
              Row(children: [
                IconButton(
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: () => Navigator.pop(context),
                ),
              ]),
              Text(s.ar ? 'لوحة تحكم أماكن السحب' : 'Scraping admin panel',
                  style: const TextStyle(
                      fontSize: 26, fontWeight: FontWeight.w800)),
              const SizedBox(height: 20),
              if (!_unlocked) ...[
                Text(
                    _hasPassword
                        ? (s.ar
                            ? 'أدخل كلمة التحكم'
                            : 'Enter the admin password')
                        : (s.ar
                            ? 'أول مرة: ضع كلمة تحكم خاصة بك'
                            : 'First time: set your admin password'),
                    style: const TextStyle(height: 1.6)),
                const SizedBox(height: 14),
                TextField(
                  controller: _password,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: s.ar ? 'كلمة التحكم' : 'Admin password',
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16)),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _unlock,
                  child: Text(_hasPassword
                      ? (s.ar ? 'فتح' : 'Unlock')
                      : (s.ar ? 'حفظ وفتح' : 'Save and unlock')),
                ),
              ] else ...[
                Text(
                    s.ar
                        ? 'اختر مصدرًا لتحميل JSON أماكن سحبه، عدّله، ارفع الإصدار، ثم ارفعه لقاعدة البيانات أو صدّره كملف.'
                        : 'Pick a source, edit its scraping JSON, bump version, upload or export.',
                    style: const TextStyle(height: 1.6)),
                const SizedBox(height: 14),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final c in sources)
                    ActionChip(
                      avatar: SourceIcon(config: c, size: 22),
                      label: Text('${c.name} v${c.version}'),
                      onPressed: () => setState(() {
                        _json.text = const JsonEncoder.withIndent('  ')
                            .convert({
                          'schemaVersion': 1,
                          'sources': [c.toJson()],
                        });
                        _status = '';
                      }),
                    ),
                ]),
                const SizedBox(height: 16),
                TextField(
                  controller: _json,
                  maxLines: 14,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(fontSize: 12.5, height: 1.5),
                  decoration: InputDecoration(
                    labelText: 'JSON',
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16)),
                  ),
                ),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () {
                        final config = _parseEdited();
                        if (config == null) {
                          setState(() => _status = s.ar
                              ? 'JSON غير صالح'
                              : 'Invalid JSON');
                          return;
                        }
                        final bumped =
                            config.copyWith(version: config.version + 1);
                        setState(() {
                          _json.text = const JsonEncoder.withIndent('  ')
                              .convert({
                            'schemaVersion': 1,
                            'sources': [bumped.toJson()],
                          });
                          _status = s.ar
                              ? 'الإصدار الآن ${bumped.version}'
                              : 'Version is now ${bumped.version}';
                        });
                      },
                      child: Text(s.ar ? 'رفع الإصدار +1' : 'Bump version'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () async {
                        final config = _parseEdited();
                        if (config == null) {
                          setState(() => _status = s.ar
                              ? 'JSON غير صالح'
                              : 'Invalid JSON');
                          return;
                        }
                        final ok = await SystemBridge.createTextFile(
                            'mangahub-${config.id}-v${config.version}.json',
                            _json.text);
                        if (mounted) {
                          setState(() => _status = ok
                              ? (s.ar ? 'تم تصدير الملف' : 'Exported')
                              : (s.ar
                                  ? 'أُلغي التصدير'
                                  : 'Export cancelled'));
                        }
                      },
                      child: Text(s.ar ? 'تصدير JSON' : 'Export JSON'),
                    ),
                  ),
                ]),
                const SizedBox(height: 16),
                TextField(
                  controller: _serviceKey,
                  obscureText: true,
                  textDirection: TextDirection.ltr,
                  decoration: InputDecoration(
                    labelText: s.ar
                        ? 'مفتاح إدارة Supabase (service_role) — تدخله بنفسك'
                        : 'Supabase service_role key (yours)',
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16)),
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: _busy ? null : _upload,
                  child: _busy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2.4, color: Colors.white))
                      : Text(s.ar
                          ? 'رفع لقاعدة البيانات'
                          : 'Upload to database'),
                ),
              ],
              if (_status.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(_status, style: const TextStyle(height: 1.6)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
