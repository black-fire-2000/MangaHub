import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/settings.dart';
import '../sources/github_sources.dart';
import '../data/services.dart';
import '../sources/engine.dart';
import '../sources/source.dart';
import '../sources/sources_store.dart';
import 'widgets.dart';

/// كشف نوع المحرك من الصفحة الرئيسية للموقع.
Future<SourceEngineType> detectEngine(Dio dio, String baseUrl) async {
  try {
    final res = await dio.get<String>(baseUrl,
        options: Options(
            responseType: ResponseType.plain,
            validateStatus: (s) => s != null && s < 500,
            receiveTimeout: const Duration(seconds: 15)));
    final body = (res.data ?? '').toLowerCase();
    if (body.contains('wp-manga') || body.contains('madara') ||
        body.contains('/manga/?m_orderby')) {
      return SourceEngineType.madara;
    }
    if (body.contains('themesia') || body.contains('ts_reader') ||
        body.contains('readerarea')) {
      return SourceEngineType.themesia;
    }
    if (body.contains('/series/') &&
        (body.contains('iken') || body.contains('wp-content'))) {
      return SourceEngineType.iken;
    }
    if (body.trimLeft().startsWith('{') || body.trimLeft().startsWith('[')) {
      return SourceEngineType.api;
    }
  } catch (_) {}
  return SourceEngineType.generic;
}

String slugId(String name, String baseUrl) {
  final host = Uri.tryParse(baseUrl)?.host ?? '';
  final fromHost = host.replaceAll(RegExp(r'[^a-z0-9]'), '_');
  if (fromHost.isNotEmpty) return fromHost;
  return name.trim().replaceAll(RegExp(r'\s+'), '_');
}

/// إضافة/تعديل مصدر يدويًا.
class AddSourceScreen extends ConsumerStatefulWidget {
  final SourceConfig? existing;
  const AddSourceScreen({super.key, this.existing});
  @override
  ConsumerState<AddSourceScreen> createState() => _AddSourceScreenState();
}

class _AddSourceScreenState extends ConsumerState<AddSourceScreen> {
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _url =
      TextEditingController(text: widget.existing?.baseUrl ?? '');
  late SourceEngineType _engine =
      widget.existing?.engine ?? SourceEngineType.generic;
  bool _detecting = false;
  bool _busy = false;
  bool _unsupported = false;
  bool _manualOpen = false;
  bool _requested = false;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    super.dispose();
  }

  String get _cleanUrl {
    var u = _url.text.trim();
    if (u.isNotEmpty && !u.startsWith('http')) u = 'https://$u';
    return u.replaceAll(RegExp(r'/+$'), '');
  }

  /// التدفق الأساسي: رابط الموقع فقط ← بحث في ملف مصادر GitHub
  /// عن أماكن سحب هذا الموقع ← يُنشأ المصدر ويظهر في الاستكشاف.
  Future<void> _addByUrl() async {
    final s = S(ref.read(settingsProvider).arabic);
    final url = _cleanUrl;
    if (!url.startsWith('http') || normalizeDomain(url).isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(s.ar ? 'حط رابط الموقع الصحيح' : 'Enter a valid site URL')));
      return;
    }
    setState(() {
      _busy = true;
      _unsupported = false;
      _requested = false;
    });
    final found = await GithubSourcesService.lookupByUrl(
        ref.read(dioProvider), url);
    if (!mounted) return;
    setState(() => _busy = false);
    if (found != null) {
      ref.read(userSourcesProvider.notifier).addOrUpdate(found);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(s.ar
              ? 'تمت إضافة «${found.name}» من ملف المصادر في GitHub'
              : 'Added "${found.name}" from the GitHub sources file')));
      Navigator.pop(context);
      return;
    }
    setState(() => _unsupported = true);
  }

  /// لا خادم لطلبات المواقع: الطلب يفتح صفحة Issues في مستودع
  /// GitHub ليُضاف الموقع لملف المصادر هناك.
  Future<void> _requestSite() async {
    final s = S(ref.read(settingsProvider).arabic);
    final ok = await SystemBridge.openUrl(
        '$kSourcesRepoUrl/issues/new?title='
        '${Uri.encodeComponent('طلب إضافة موقع: $_cleanUrl')}');
    if (!mounted) return;
    setState(() => _requested = ok);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok
            ? (s.ar
                ? 'افتح طلب الإضافة في GitHub وأرسله هناك'
                : 'Finish the request on GitHub')
            : (s.ar
                ? 'تعذّر فتح GitHub'
                : 'Could not open GitHub'))));
  }

  Future<void> _detect() async {
    if (_cleanUrl.isEmpty) return;
    setState(() => _detecting = true);
    final engine = await detectEngine(ref.read(dioProvider), _cleanUrl);
    if (!mounted) return;
    setState(() {
      _engine = engine;
      _detecting = false;
    });
  }

  void _saveManual() {
    final s = S(ref.read(settingsProvider).arabic);
    final name = _name.text.trim();
    final url = _cleanUrl;
    if (name.isEmpty || !url.startsWith('http')) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(s.ar
              ? 'اكتب اسم المصدر ورابطه الصحيح'
              : 'Enter the source name and a valid URL')));
      return;
    }
    final existing = widget.existing;
    final config = existing != null
        ? existing.copyWith(name: name, baseUrl: url, engine: _engine)
        : SourceConfig(
            id: slugId(name, url),
            name: name,
            baseUrl: url,
            engine: _engine,
            latestPath: _engine == SourceEngineType.madara
                ? '/manga/?m_orderby=latest'
                : '/',
            searchTemplate: _engine == SourceEngineType.madara
                ? '/?s={q}&post_type=wp-manga'
                : '/?s={q}',
            mangaPrefix: _engine == SourceEngineType.iken ||
                    _engine == SourceEngineType.api
                ? '/series/'
                : '/manga/',
          );
    ref.read(userSourcesProvider.notifier).addOrUpdate(config);
    Navigator.pop(context);
  }

  Widget _urlField(S s) => TextField(
        controller: _url,
        onChanged: (_) => setState(() {
          _unsupported = false;
          _requested = false;
        }),
        keyboardType: TextInputType.url,
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(
          labelText: s.ar ? 'رابط الموقع' : 'Site URL',
          hintText: 'https://example.com',
          border:
              OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
        ),
      );

  Widget _bigButton(String label, VoidCallback? onTap, {bool busy = false}) =>
      Pressable(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 16),
          decoration: BoxDecoration(
            color: calmBlue,
            borderRadius: BorderRadius.circular(999),
          ),
          alignment: Alignment.center,
          child: busy
              ? SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                      strokeWidth: 2.6, color: Colors.white))
              : Text(label,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w800)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = S(ref.watch(settingsProvider).arabic);
    final editing = widget.existing != null;
    final preview = SourceConfig(
      id: 'preview',
      name: _name.text.trim().isEmpty ? '؟' : _name.text.trim(),
      baseUrl: _cleanUrl.isEmpty ? 'https://example.com' : _cleanUrl,
      engine: _engine,
    );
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
              Text(
                  editing
                      ? (s.ar ? 'تعديل مصدر' : 'Edit source')
                      : (s.ar ? 'إضافة موقع' : 'Add site'),
                  style: const TextStyle(
                      fontSize: 30, fontWeight: FontWeight.w800)),
              const SizedBox(height: 26),
              Center(child: SourceIcon(config: preview, size: 76)),
              const SizedBox(height: 26),
              if (!editing) ...[
                Text(
                    s.ar
                        ? 'حط رابط الموقع فقط، والتطبيق يبحث عنه في ملف المصادر على GitHub فإذا وجده أنشأ المصدر تلقائيًا.'
                        : 'Paste the site URL only; the app looks it up in the GitHub sources file and creates the source.',
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        height: 1.6)),
                const SizedBox(height: 16),
                _urlField(s),
                const SizedBox(height: 16),
                _bigButton(s.ar ? 'إضافة الموقع' : 'Add site',
                    _busy ? null : _addByUrl,
                    busy: _busy),
                if (_unsupported) ...[
                  const SizedBox(height: 20),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .errorContainer
                          .withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            s.ar
                                ? 'هذا الموقع غير موجود بعد في ملف المصادر على GitHub.'
                                : 'This site is not in the GitHub sources file yet.',
                            style:
                                const TextStyle(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 12),
                        if (!_requested)
                          Pressable(
                            onTap: _busy ? null : _requestSite,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 18, vertical: 12),
                              decoration: BoxDecoration(
                                color: calmBlue,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                  s.ar
                                      ? 'إرسال طلب إضافته'
                                      : 'Request adding it',
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w800)),
                            ),
                          )
                        else
                          Text(s.ar
                              ? 'سيُضاف الموقع لملف المصادر بعد تجهيز أماكن سحبه.'
                              : 'It will be added to the sources file once ready.'),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 28),
                Pressable(
                  onTap: () => setState(() => _manualOpen = !_manualOpen),
                  child: Row(children: [
                    Icon(_manualOpen
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded),
                    const SizedBox(width: 6),
                    Text(s.ar ? 'إضافة يدوية متقدمة' : 'Advanced manual add',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                  ]),
                ),
                const SizedBox(height: 16),
              ],
              if (editing || _manualOpen) ...[
                TextField(
                  controller: _name,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: s.ar ? 'اسم المصدر' : 'Source name',
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16)),
                  ),
                ),
                const SizedBox(height: 16),
                if (editing) ...[_urlField(s), const SizedBox(height: 16)],
                Row(children: [
                  Expanded(
                    child: DropdownButtonFormField<SourceEngineType>(
                      initialValue: _engine,
                      decoration: InputDecoration(
                        labelText: s.ar ? 'نوع المحرك' : 'Engine type',
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16)),
                      ),
                      items: [
                        for (final e in SourceEngineType.values)
                          DropdownMenuItem(value: e, child: Text(e.labelAr)),
                      ],
                      onChanged: (v) =>
                          setState(() => _engine = v ?? _engine),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Pressable(
                    onTap: _detecting ? null : _detect,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 16),
                      decoration: BoxDecoration(
                        color: calmBlue.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: _detecting
                          ? SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2.4, color: calmBlue))
                          : Text(s.ar ? 'كشف تلقائي' : 'Auto-detect',
                              style: TextStyle(
                                  color: calmBlue,
                                  fontWeight: FontWeight.w700)),
                    ),
                  ),
                ]),
                const SizedBox(height: 28),
                _bigButton(s.save, _saveManual),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// معاينة استيراد ثم تطبيقه بعد موافقة المستخدم.
Future<void> importSourcesText(
    BuildContext context, WidgetRef ref, String text) async {
  final s = S(ref.read(settingsProvider).arabic);
  final List<SourceConfig> incoming;
  try {
    incoming = parseSourcesJson(text);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(s.ar
              ? 'ملف مصادر غير صالح: $e'
              : 'Invalid sources file: $e')));
    }
    return;
  }
  final notifier = ref.read(userSourcesProvider.notifier);
  final summary = notifier.previewImport(incoming);
  if (!context.mounted) return;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(s.ar ? 'استيراد المصادر' : 'Import sources'),
      content: Column(mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (summary.added.isNotEmpty)
          Text(s.ar
              ? 'سيُضاف (${summary.added.length}): ${summary.added.join('، ')}'
              : 'Add (${summary.added.length}): ${summary.added.join(', ')}'),
        if (summary.updated.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(s.ar
              ? 'سيُحدّث (${summary.updated.length}): ${summary.updated.join('، ')}'
              : 'Update (${summary.updated.length}): ${summary.updated.join(', ')}'),
        ],
        if (summary.unchanged > 0) ...[
          const SizedBox(height: 8),
          Text(s.ar
              ? 'بدون تغيير: ${summary.unchanged}'
              : 'Unchanged: ${summary.unchanged}'),
        ],
        if (summary.isEmpty && summary.unchanged == 0)
          Text(s.ar ? 'لا تغييرات' : 'No changes'),
      ]),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.cancel)),
        TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.ar ? 'استيراد' : 'Import')),
      ],
    ),
  );
  if (ok != true) return;
  final applied = notifier.applyImport(incoming);
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(s.ar
            ? 'تم: أُضيف ${applied.added.length} وحُدّث ${applied.updated.length}'
            : 'Done: added ${applied.added.length}, updated ${applied.updated.length}')));
  }
}

/// قائمة إضافة/استيراد/تصدير المصادر.
Future<void> showSourcesMenu(BuildContext context, WidgetRef ref) async {
  final s = S(ref.read(settingsProvider).arabic);
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Glass(
        radius: 28,
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          _menuRow(Icons.add_rounded,
              s.ar ? 'إضافة مصدر يدويًا' : 'Add source manually', () {
            Navigator.pop(ctx);
            Navigator.push(context,
                MaterialPageRoute(builder: (_) => const AddSourceScreen()));
          }),
          _menuRow(Icons.file_open_rounded,
              s.ar ? 'استيراد ملف JSON' : 'Import JSON file', () async {
            Navigator.pop(ctx);
            final text = await SystemBridge.pickTextFile();
            if (text != null && context.mounted) {
              await importSourcesText(context, ref, text);
            }
          }),
          _menuRow(Icons.content_paste_rounded,
              s.ar ? 'لصق JSON' : 'Paste JSON', () async {
            Navigator.pop(ctx);
            final controller = TextEditingController();
            if (!context.mounted) return;
            final text = await showDialog<String>(
              context: context,
              builder: (dctx) => AlertDialog(
                title: Text(s.ar ? 'لصق JSON المصادر' : 'Paste sources JSON'),
                content: TextField(
                  controller: controller,
                  maxLines: 8,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                      hintText: '{"schemaVersion":1,"sources":[...]}'),
                ),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dctx),
                      child: Text(s.cancel)),
                  TextButton(
                      onPressed: () =>
                          Navigator.pop(dctx, controller.text),
                      child: Text(s.ar ? 'استيراد' : 'Import')),
                ],
              ),
            );
            if (text != null && text.trim().isNotEmpty && context.mounted) {
              await importSourcesText(context, ref, text);
            }
          }),
          _menuRow(Icons.link_rounded,
              s.ar ? 'إضافة من رابط JSON' : 'Add from JSON URL', () async {
            Navigator.pop(ctx);
            final controller = TextEditingController();
            if (!context.mounted) return;
            final url = await showDialog<String>(
              context: context,
              builder: (dctx) => AlertDialog(
                title: Text(s.ar ? 'رابط ملف JSON' : 'JSON file URL'),
                content: TextField(
                  controller: controller,
                  keyboardType: TextInputType.url,
                  textDirection: TextDirection.ltr,
                  decoration:
                      const InputDecoration(hintText: 'https://…/sources.json'),
                ),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dctx),
                      child: Text(s.cancel)),
                  TextButton(
                      onPressed: () =>
                          Navigator.pop(dctx, controller.text.trim()),
                      child: Text(s.ar ? 'جلب' : 'Fetch')),
                ],
              ),
            );
            if (url == null || url.isEmpty || !context.mounted) return;
            try {
              final res = await ref.read(dioProvider).get<String>(url,
                  options: Options(responseType: ResponseType.plain));
              if (context.mounted) {
                await importSourcesText(context, ref, res.data ?? '');
              }
            } catch (e) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(s.ar
                        ? 'تعذر جلب الرابط: $e'
                        : 'Could not fetch URL: $e')));
              }
            }
          }),
          _menuRow(Icons.cloud_download_rounded,
              s.ar
                  ? 'تحديث المصادر من GitHub'
                  : 'Update sources from GitHub', () async {
            Navigator.pop(ctx);
            await updateSourcesFromGithub(context, ref);
          }),
          _menuRow(Icons.ios_share_rounded,
              s.ar ? 'تصدير مصادري JSON' : 'Export my sources JSON',
              () async {
            Navigator.pop(ctx);
            final json = ref.read(userSourcesProvider.notifier).exportJson();
            final ok = await SystemBridge.createTextFile(
                'mangahub-sources.json', json);
            if (!ok) {
              await SystemBridge.shareText(json,
                  subject: 'mangahub-sources.json');
            }
          }),
        ]),
      ),
    ),
  );
}


/// تحديث يدوي من ملف المصادر في GitHub: تنزيل، تحقق شكل،
/// ملخص تغييرات، تطبيق بعد تأكيد. عند الفشل لا يتغير شيء.
Future<void> updateSourcesFromGithub(
    BuildContext context, WidgetRef ref) async {
  final s = S(ref.read(settingsProvider).arabic);
  void snack(String ar, String en) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(s.ar ? ar : en)));
    }
  }

  final SourcesCatalog catalog;
  try {
    catalog =
        await GithubSourcesService.fetchCatalog(ref.read(dioProvider));
  } catch (e) {
    snack('تعذر جلب ملف المصادر من GitHub — لم يتغير شيء',
        'Could not fetch the GitHub sources file — nothing changed');
    return;
  }
  if (!context.mounted) return;
  final mine = ref.read(userSourcesProvider);
  final result = mergeCatalog(mine, catalog.sources,
      languages: ref.read(settingsProvider).sourceLanguageSet);
  if (result.summary.isEmpty) {
    snack('مصادرك محدثة أصلًا (إصدار الملف ${catalog.version})',
        'Already up to date (file version ${catalog.version})');
    return;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (dctx) => AlertDialog(
      title: Text(s.ar
          ? 'تحديث المصادر من GitHub (إصدار ${catalog.version})'
          : 'Update sources from GitHub (v${catalog.version})'),
      content: Text(s.ar ? result.summary.summaryAr() : result.summary.summaryEn()),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(dctx, false),
            child: Text(s.cancel)),
        TextButton(
            onPressed: () => Navigator.pop(dctx, true),
            child: Text(s.ar ? 'تطبيق' : 'Apply')),
      ],
    ),
  );
  if (ok != true) return;
  ref.read(userSourcesProvider.notifier).replaceAll(result.merged);
  snack('تم: ${result.summary.summaryAr()}', 'Done');
}

Widget _menuRow(IconData icon, String label, VoidCallback onTap) {
  return Pressable(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
      child: Row(children: [
        Icon(icon, color: calmBlue, size: 24),
        const SizedBox(width: 16),
        Text(label, style: const TextStyle(fontSize: 16.5)),
      ]),
    ),
  );
}

/// إجراءات مصدر: تعديل/تفعيل/حذف/إبلاغ عن تعطل.
Future<void> showSourceActions(
    BuildContext context, WidgetRef ref, SourceConfig config,
    {Future<void> Function(SourceConfig)? onReport}) async {
  final s = S(ref.read(settingsProvider).arabic);
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Glass(
        radius: 28,
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
            child: Row(children: [
              SourceIcon(config: config, size: 40),
              const SizedBox(width: 12),
              Text(config.name,
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w800)),
            ]),
          ),
          _menuRow(Icons.edit_outlined, s.edit, () {
            Navigator.pop(ctx);
            Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => AddSourceScreen(existing: config)));
          }),
          _menuRow(
              config.enabled
                  ? Icons.toggle_on_rounded
                  : Icons.toggle_off_outlined,
              config.enabled
                  ? (s.ar ? 'تعطيل المصدر' : 'Disable source')
                  : (s.ar ? 'تفعيل المصدر' : 'Enable source'), () {
            ref
                .read(userSourcesProvider.notifier)
                .setEnabled(config.id, !config.enabled);
            Navigator.pop(ctx);
          }),
          if (onReport != null)
            _menuRow(Icons.report_outlined,
                s.ar ? 'الإبلاغ عن مصدر معطل' : 'Report broken source',
                () async {
              Navigator.pop(ctx);
              await onReport(config);
            }),
          _menuRow(Icons.delete_outline_rounded, s.delete, () async {
            Navigator.pop(ctx);
            final ok = await showDialog<bool>(
              context: context,
              builder: (dctx) => AlertDialog(
                title: Text(s.ar ? 'حذف المصدر؟' : 'Delete source?'),
                content: Text(config.name),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dctx, false),
                      child: Text(s.cancel)),
                  TextButton(
                      onPressed: () => Navigator.pop(dctx, true),
                      child: Text(s.delete,
                          style: const TextStyle(color: Colors.redAccent))),
                ],
              ),
            );
            if (ok == true) {
              ref.read(userSourcesProvider.notifier).remove(config.id);
            }
          }),
        ]),
      ),
    ),
  );
}
