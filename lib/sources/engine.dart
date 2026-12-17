import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models.dart';
import '../core/network_limits.dart';
import '../core/settings.dart';
import '../data/db.dart';
import '../data/services.dart';
import 'api_sources.dart';
import 'html_source.dart';
import 'sources_store.dart';
import 'source.dart';

final dioProvider = Provider<Dio>((ref) {
  // سقف حجم مفروض أثناء البثّ على كل طلبات المصادر والصور.
  return cappedDio(BaseOptions(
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
    // مفتاح الكاش يشمل الكوكي: بعد تحقق ناجح تتغير الكوكي فتُبنى
    // نسخة جديدة بلا تهدئة captcha القديمة — وإلا بقي المصدر
    // «يحتاج تحقق» دقيقتين رغم نجاح التحقق.
    final cookie = settings.sourceCookies[c.id] ?? '';
    return _cache.putIfAbsent(
        '${c.id}|${cookie.hashCode}',
        () => c.engine == SourceEngineType.api
            ? ApiSource(c, dio, cookie: cookie)
            : HtmlSource(c, dio, cookie: cookie));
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
      final details = await engine
          .details(item)
          .timeout(const Duration(seconds: 30));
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

/// نتيجة بحث «متشابه» في مصدر واحد: نتائج أو سبب فشل صريح،
/// حتى لا يُسقط فشل مصدر بقية المصادر.
class SimilarGroup {
  final SourceConfig config;
  final List<MangaItem> items;
  final String? failure; // captcha | down | timeout
  /// العنوان المختصر الذي نجح البحث به بعد فشل/فراغ الكامل.
  final String? shortenedQuery;
  const SimilarGroup(this.config, this.items,
      {this.failure, this.shortenedQuery});
  bool get failed => failure != null;
}

/// عنوان مختصر للبحث الاحتياطي (v1.3.2): حذف ما بين الأقواس
/// والعنوان الفرعي بعد : أو - أو | ولواحق الموسم/الجزء، ثم
/// أول أربع كلمات ذات معنى. دالة نقية قابلة للاختبار.
String shortenTitleForSearch(String title) {
  var s = title
      .replaceAll(RegExp(r'\([^)]*\)'), ' ')
      .replaceAll(RegExp(r'\[[^\]]*\]'), ' ')
      .replaceAll(RegExp(r'【[^】]*】'), ' ');
  // العنوان الفرعي بعد فاصل واضح.
  s = s.split(RegExp(r'\s*[:|~]\s+|\s[-–—]\s')).first;
  s = s.replaceAll(
      RegExp(
          r'\b(season|part|vol\.?|volume|chapter|الموسم|الجزء|الفصل)\s*\d+.*$',
          caseSensitive: false),
      ' ');
  const stop = {'the', 'a', 'an', 'of', 'and', 'as', 'to', 'in', 'في', 'من', 'إلى', 'على'};
  final words = s
      .split(RegExp(r'\s+'))
      .map((w) => w.trim())
      .where((w) => w.length > 1 && !stop.contains(w.toLowerCase()))
      .toList();
  if (words.length <= 4) return words.join(' ');
  return words.take(4).join(' ');
}

/// ترتيب نتائج مصدر: التطابق التام للعنوان أولًا ثم الاحتواء.
/// دالة نقية قابلة للاختبار.
List<MangaItem> rankSimilar(List<MangaItem> items, String title,
    {String? excludeKey}) {
  final q = title.trim().toLowerCase();
  int score(MangaItem it) {
    final t = it.title.trim().toLowerCase();
    if (t == q) return 0;
    if (t.contains(q) || q.contains(t)) return 1;
    return 2;
  }

  final out = items.where((it) => it.key != excludeKey).toList()
    ..sort((a, b) => score(a).compareTo(score(b)));
  return out;
}

extension SimilarSearch on SourceEngine {
  /// «البحث عن متشابه»: يبحث باسم العمل في كل المصادر المفعّلة
  /// (لا مصدر العمل وحده) بتوازٍ محدود ومهلة لكل مصدر، ويبث
  /// كل مجموعة فور وصولها. فشل مصدر يُسجَّل ولا يوقف الباقي.
  Stream<SimilarGroup> searchSimilarAll(
    String title, {
    String? excludeKey,
    int concurrency = 4,
    Duration perSourceTimeout = const Duration(seconds: 20),
  }) async* {
    final sources = userSources.where((c) => c.enabled).toList();
    if (sources.isEmpty) return;
    Future<SimilarGroup> runOne(SourceConfig config) async {
      final shortened = shortenTitleForSearch(title);
      final canShorten = shortened.isNotEmpty &&
          shortened.toLowerCase() != title.trim().toLowerCase();
      Future<List<MangaItem>> search(String q) =>
          searchIn(config, q).timeout(perSourceTimeout);
      try {
        var items = await search(title);
        String? usedShortened;
        if (items.isEmpty && canShorten) {
          // العنوان الكامل فارغ النتائج: جرّب المختصر (v1.3.2).
          items = await search(shortened);
          if (items.isNotEmpty) usedShortened = shortened;
        }
        return SimilarGroup(
            config, rankSimilar(items, title, excludeKey: excludeKey),
            shortenedQuery: usedShortened);
      } on SourceFailure catch (e) {
        if (e.captcha || !canShorten) {
          return SimilarGroup(config, const [],
              failure: e.captcha ? 'captcha' : 'down');
        }
        // فشل العنوان الكامل: محاولة واحدة بالمختصر قبل الإعلان.
        try {
          final items = await search(shortened);
          return SimilarGroup(
              config, rankSimilar(items, title, excludeKey: excludeKey),
              shortenedQuery: items.isEmpty ? null : shortened);
        } catch (_) {
          return SimilarGroup(config, const [], failure: 'down');
        }
      } catch (e) {
        if (canShorten) {
          try {
            final items = await search(shortened);
            return SimilarGroup(
                config, rankSimilar(items, title, excludeKey: excludeKey),
                shortenedQuery: items.isEmpty ? null : shortened);
          } catch (_) {}
        }
        final timeout = e.toString().contains('TimeoutException');
        return SimilarGroup(config, const [],
            failure: timeout ? 'timeout' : 'down');
      }
    }

    var next = 0;
    // كل مستقبل يغلّف نتيجته بهويته حتى نعرف أيّها انتهى.
    final pending = <int, Future<(int, SimilarGroup)>>{};
    while (next < sources.length || pending.isNotEmpty) {
      while (next < sources.length && pending.length < concurrency) {
        final i = next++;
        pending[i] = runOne(sources[i]).then((g) => (i, g));
      }
      final (doneIndex, group) = await Future.any(pending.values);
      pending.remove(doneIndex);
      yield group;
    }
  }
}
