import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models.dart';
import '../core/settings.dart';
import '../data/db.dart';
import '../data/services.dart';
import 'api_sources.dart';
import 'html_source.dart';
import 'sources_store.dart';
import 'source.dart';

final dioProvider = Provider<Dio>((ref) {
  return Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 15),
    headers: {'User-Agent': kUserAgent},
  ));
});

/// محرك المصادر: كل عملية داخل مصدر واحد اختاره المستخدم.
/// لا بحث موحّد، لا وضع تلقائي، لا دمج ولا استبدال مصادر.
class SourceEngine {
  final Dio dio;
  final AppSettings settings;
  final List<SourceConfig> userSources;
  final void Function(String sourceId, String health) onHealth;
  final Map<String, MangaSource> _cache = {};

  SourceEngine(this.dio, this.settings, this.userSources, this.onHealth);

  MangaSource source(SourceConfig c) {
    return _cache.putIfAbsent(
        c.id,
        () => c.engine == SourceEngineType.api
            ? ApiSource(c, dio)
            : HtmlSource(c, dio, cookie: settings.sourceCookies[c.id]));
  }

  MangaSource byId(String id) {
    for (final c in userSources) {
      if (c.id == id) return source(c);
    }
    throw SourceFailure(id, 'المصدر غير موجود — أضفه من الاستكشاف');
  }

  List<MangaItem> _filter(List<MangaItem> items) => settings.hideAdult
      ? items.where((it) => !it.adult).toList()
      : items;

  Future<T> _guard<T>(String sourceId, Future<T> Function() run) async {
    try {
      final result = await run();
      onHealth(sourceId, 'ok');
      return result;
    } catch (e) {
      final captcha = e is SourceFailure && e.captcha;
      onHealth(sourceId, captcha ? 'captcha' : 'down');
      ErrorLog.log('source $sourceId: $e');
      rethrow;
    }
  }

  /// أحدث أعمال مصدر بعينه.
  Future<List<MangaItem>> latestOf(SourceConfig config, {int page = 1}) =>
      _guard(config.id,
          () async => _filter(await source(config).latest(page: page)));

  /// بحث داخل مصدر بعينه فقط.
  Future<List<MangaItem>> searchIn(SourceConfig config, String query) =>
      _guard(config.id,
          () async => _filter(await source(config).search(query)));

  Future<MangaDetails> details(MangaItem item) =>
      _guard(item.sourceId, () => byId(item.sourceId).details(item));

  Future<List<String>> pages(MangaItem item, ChapterItem chapter) =>
      _guard(item.sourceId, () => byId(item.sourceId).pages(chapter));

  Map<String, String> imageHeaders(String sourceId) =>
      byId(sourceId).imageHeaders;
}

final engineProvider = Provider<SourceEngine>((ref) {
  final settings = ref.watch(settingsProvider);
  return SourceEngine(
    ref.watch(dioProvider),
    settings,
    ref.watch(userSourcesProvider),
    (id, health) =>
        ref.read(settingsProvider.notifier).setHealth(id, health),
  );
});

/// فحص فصول جديدة لأعمال المكتبة، كل عمل من مصدره نفسه فقط.
/// يرجع قائمة (عنوان العمل، عدد الفصول الجديدة).
Future<List<(String, int)>> checkNewChapters(
    AppDb db, SourceEngine engine, SettingsNotifier notifier) async {
  final settings = notifier.current;
  final favourites = (await (db.select(db.mangaRows)
            ..where((t) => t.favourite.equals(true)))
          .get())
      .where((m) => !m.hidden)
      .toList();
  final found = <(String, int)>[];
  for (final row in favourites) {
    final cfg = engine.userSources
        .where((c) => c.id == row.sourceId && c.enabled)
        .firstOrNull;
    if (cfg == null) continue;
    try {
      final item = MangaItem(
          sourceId: row.sourceId, url: row.url, title: row.title,
          coverUrl: row.coverUrl);
      final details = await engine.details(item);
      final count = details.chapters.length;
      final known = settings.knownChapters[row.key];
      if (known != null && count > known) {
        found.add((row.title, count - known));
      }
      notifier.setKnownChapters(row.key, count);
    } catch (_) {
      // مصدر متعثر لا يوقف فحص الباقي.
    }
  }
  notifier.update((s) => s.copyWith(
      lastNewChaptersCheck: DateTime.now().millisecondsSinceEpoch));
  return found;
}
