import 'dart:convert';

import 'package:dio/dio.dart';

import '../core/models.dart';
import 'html_source.dart';
import 'source.dart';

/// محرك API عام: البروتوكول ونقاط النهاية تأتي من تعريف المصدر
/// الذي أضافه المستخدم (api في JSON)، لا من الكود.
/// البروتوكولات المدعومة: appswat | trpc | publicSeries.
class ApiSource implements MangaSource {
  @override
  final SourceConfig config;
  final Dio dio;
  final String? cookie;
  ApiSource(this.config, this.dio, {this.cookie});

  Map<String, String> get _headers => {
        'User-Agent': kUserAgent,
        'Accept': 'application/json',
        'Accept-Language': 'ar,en;q=0.8',
        'Referer': '${config.baseUrl}${_apiStr('refererPath', '/')}',
        ...config.headers,
        if (cookie != null && cookie!.isNotEmpty) 'Cookie': cookie!,
      };

  @override
  Map<String, String> get imageHeaders => {
        'User-Agent': kUserAgent,
        'Referer': '${config.baseUrl}/',
      };

  Future<dynamic> _getJson(String url) async {
    try {
      final res = await dio.get<dynamic>(url,
          options: Options(headers: _headers,
              responseType: ResponseType.json,
              validateStatus: (s) => s != null && s < 500));
      if ((res.statusCode ?? 0) >= 400) {
        throw SourceFailure(config.id, 'http ${res.statusCode}',
            captcha: res.statusCode == 403);
      }
      return res.data;
    } on DioException catch (e) {
      throw SourceFailure(config.id, e.message ?? 'network');
    } catch (e) {
      throw SourceFailure(config.id, 'bad response: $e');
    }
  }

  /// قائمة خرائط آمنة: عنصر غير خريطة يُتخطى بدل إسقاط المصدر.
  List<Map<String, dynamic>> _maps(dynamic v) => v is List
      ? [
          for (final e in v)
            if (e is Map) Map<String, dynamic>.from(e)
        ]
      : const [];

  String get _protocol => _apiStr('type', '');
  String _apiStr(String k, String d) =>
      (config.api[k]?.toString().trim().isNotEmpty ?? false)
          ? config.api[k].toString().trim()
          : d;
  String get _apiBase =>
      _apiStr('apiBase', config.baseUrl).replaceAll(RegExp(r'/+$'), '');
  bool get _isSwat => _protocol == 'appswat';
  bool get _isMangaTime => _protocol == 'trpc';
  bool get _isProComic => _protocol == 'publicSeries';

  // ── Swat (appswat.com/v2/api/v2) ──
  MangaItem _swatItem(Map<String, dynamic> j) {
    final id = j['serie_id'] ?? j['id'];
    final title = (j['title'] ?? '').toString();
    final genres = (j['genres'] as List? ?? [])
        .map((g) => g is Map ? (g['name'] ?? '').toString() : g.toString())
        .where((g) => g.isNotEmpty)
        .toList();
    return MangaItem(
      sourceId: config.id,
      url: '${config.baseUrl}${config.mangaPrefix}$id',
      title: title,
      coverUrl: j['poster']?.toString(),
      status: j['status']?.toString(),
      description: j['story']?.toString(),
      genres: genres,
      adult: looksAdult(genres.join(' ')) || j['is_adult'] == true,
    );
  }

  String _swatId(MangaItem item) =>
      Uri.parse(item.url).pathSegments.last;

  // ── MangaTime tRPC ──
  Future<dynamic> _trpc(String procedure, Map<String, dynamic> input) async {
    final encoded = Uri.encodeQueryComponent(jsonEncode({
      '0': {'json': input}
    }));
    final data = await _getJson(
        '${config.baseUrl}/api/trpc/$procedure?batch=1&input=$encoded');
    try {
      return (data as List).first['result']['data']['json'];
    } catch (_) {
      throw SourceFailure(config.id, 'bad trpc response');
    }
  }

  MangaItem _mtItem(Map<String, dynamic> j) {
    final slug = (j['slug'] ?? '').toString();
    final title = (j['nameAr'] ?? j['name'] ?? j['title'] ?? slug).toString();
    return MangaItem(
      sourceId: config.id,
      url: '${config.baseUrl}/series/$slug',
      title: title,
      coverUrl: (j['coverUrl'] ?? j['cover'] ?? j['poster'] ?? j['image'])?.toString(),
      description: j['descriptionAr']?.toString() ?? j['description']?.toString(),
      adult: j['isAdult'] == true,
    );
  }

  String _mtSlug(MangaItem item) => Uri.parse(item.url).pathSegments.last;

  @override
  Future<List<MangaItem>> latest({int page = 1}) async {
    if (_isSwat) {
      final data = await _getJson(
          '$_apiBase/series/releases?page_size=30&page=$page');
      final results = _maps(data is Map ? data['results'] : null);
      return results.map(_swatItem).where((i) => i.title.isNotEmpty).toList();
    }
    if (_isMangaTime) {
      final data = await _trpc('homepage.getLatestReleases', {});
      final items = _maps(
          data is Map ? (data['items'] ?? data['results']) : data);
      return items
          .map(_mtItem)
          .where((i) => i.title.isNotEmpty)
          .toList();
    }
    if (_isProComic) {
      final data = await _getJson(
          '${config.baseUrl}/api/public/series/search?status=approved&limit=18&page=$page&sort=latest');
      final list = _maps(data is Map ? data['data'] : null);
      return list.map(_proItem).toList();
    }
    throw SourceFailure(config.id, 'unsupported');
  }

  MangaItem _proItem(Map<String, dynamic> j) {
    final slug = (j['slug'] ?? '').toString();
    final id = j['id'];
    return MangaItem(
      sourceId: config.id,
      url: '${config.baseUrl}${config.mangaPrefix}$slug-$id',
      title: (j['titleAr'] ?? j['title'] ?? slug).toString(),
      coverUrl: (j['coverUrl'] ?? j['cover'] ?? j['poster'] ?? j['image'])?.toString(),
      description: j['descriptionAr']?.toString(),
      adult: j['isAdult'] == true || looksAdult((j['genres'] ?? '').toString()),
    );
  }

  @override
  Future<List<MangaItem>> search(String query) async {
    if (_isSwat) {
      final data = await _getJson(
          '$_apiBase/series/?search=${Uri.encodeQueryComponent(query)}&page_size=30');
      final results = _maps(data is Map ? data['results'] : null);
      return results.map(_swatItem).where((i) => i.title.isNotEmpty).toList();
    }
    if (_isMangaTime) {
      final data = await _trpc('search.searchSeries', {
        'query': query, 'filters': {},
        'limit': 30, 'page': 1, 'sortBy': 'popularity', 'sortOrder': 'desc',
      });
      final items = _maps(
          data is Map ? (data['results'] ?? data['items']) : data);
      var list = items
          .map(_mtItem)
          .where((i) => i.title.isNotEmpty)
          .toList();
      // إن تجاهل الخادم مرشح النص، صفِّ محليًا.
      final q = query.toLowerCase();
      final filtered =
          list.where((i) => i.title.toLowerCase().contains(q)).toList();
      if (filtered.isNotEmpty) list = filtered;
      return list;
    }
    if (_isProComic) {
      final data = await _getJson(
          '${config.baseUrl}/api/public/series/search?status=approved&limit=18&page=1&search=${Uri.encodeQueryComponent(query)}&sort=latest');
      final list = _maps(data is Map ? data['data'] : null);
      return list.map(_proItem).toList();
    }
    throw SourceFailure(config.id, 'unsupported');
  }

  @override
  Future<MangaDetails> details(MangaItem item) async {
    if (_isSwat) {
      final id = _swatId(item);
      final work = await _getJson('$_apiBase/series/$id/');
      final detailed = work is Map<String, dynamic>
          ? _swatItem({...work, 'serie_id': id})
          : item;
      final chapters = <ChapterItem>[];
      var url =
          '$_apiBase/chapters/?serie=$id&page_size=200';
      var guard = 0;
      while (url.isNotEmpty && guard++ < 60) {
        final data = await _getJson(url);
        for (final c in _maps(data is Map ? data['results'] : null)) {
          final number = (c['number'] as num?)?.toDouble() ??
              parseChapterNumber((c['title'] ?? '').toString());
          chapters.add(ChapterItem(
            url: '${config.baseUrl}/chapter/${c['id']}',
            title: (c['title'] ?? 'فصل ${number.toStringAsFixed(0)}').toString(),
            number: number,
          ));
        }
        final nextUrl =
            (data is Map ? data['next'] : null)?.toString() ?? '';
        // لا نتبع رابط ترقيم لنطاق غريب يرسله الخادم.
        url = Uri.tryParse(nextUrl)?.host ==
                Uri.tryParse(_apiBase)?.host
            ? nextUrl
            : '';
      }
      chapters.sort((a, b) => b.number.compareTo(a.number));
      return MangaDetails(
          item.copyWith(
              coverUrl: detailed.coverUrl,
              description: detailed.description,
              genres: detailed.genres, adult: detailed.adult),
          chapters);
    }
    if (_isMangaTime) {
      final slug = _mtSlug(item);
      final work = await _trpc('content.getSeriesBySlug', {'slug': slug});
      final seriesId = work is Map ? work['id'] : null;
      var detailed = item;
      if (work is Map<String, dynamic>) {
        detailed = _mtItem({...work, 'slug': slug});
      }
      final chapters = <ChapterItem>[];
      if (seriesId != null) {
        final data = await _trpc(
            'content.getChapters', {'seriesId': seriesId, 'limit': -1});
        final list =
            _maps(data is Map ? data['chapters'] : data);
        for (final c in list) {
          final number = (c['number'] as num?)?.toDouble() ?? 0;
          chapters.add(ChapterItem(
            url: '${config.baseUrl}/read/$slug/$number',
            title: (c['title'] ?? 'فصل ${number.toStringAsFixed(number % 1 == 0 ? 0 : 1)}')
                .toString(),
            number: number,
          ));
        }
      }
      chapters.sort((a, b) => b.number.compareTo(a.number));
      return MangaDetails(
          item.copyWith(
              coverUrl: detailed.coverUrl,
              description: detailed.description, adult: detailed.adult),
          chapters);
    }
    if (_isProComic) {
      // صفحة العمل SSR فيها روابط الفصول العربية.
      final html = HtmlSource(
          config.copyWith(engine: SourceEngineType.generic),
          dio);
      return html.details(item);
    }
    throw SourceFailure(config.id, 'unsupported');
  }

  @override
  Future<List<String>> pages(ChapterItem chapter) async {
    if (_isSwat) {
      final id = Uri.parse(chapter.url).pathSegments.last;
      final data = await _getJson('$_apiBase/chapters/$id/');
      final images = _maps(data is Map ? data['images'] : null)
        ..sort((a, b) =>
            ((a['order'] as num?) ?? 0).compareTo((b['order'] as num?) ?? 0));
      final urls = images
          .map((i) => (i['image'] ?? '').toString())
          .where((u) => u.isNotEmpty)
          .toList();
      if (urls.isEmpty) throw SourceFailure(config.id, 'no pages');
      return urls;
    }
    if (_isMangaTime) {
      final segments = Uri.parse(chapter.url).pathSegments;
      final slug = segments[segments.length - 2];
      final data = await _trpc('content.getChapterPages', {
        'seriesSlug': slug,
        'chapterNumber': chapter.number % 1 == 0
            ? chapter.number.toInt()
            : chapter.number,
      });
      final list = (data is Map ? (data['pages'] ?? []) : data) as List? ?? [];
      final urls = list.map((p) {
        if (p is Map) return (p['url'] ?? p['image'] ?? '').toString();
        return p.toString();
      }).where((u) => u.isNotEmpty).toList();
      if (urls.isEmpty) throw SourceFailure(config.id, 'no pages');
      return urls;
    }
    if (_isProComic) {
      // القراءة الكاملة خلف Turnstile بعد 3 صفحات — نعرض شارة تحقق
      // بدل ادعاء أن الفصل كامل.
      throw SourceFailure(config.id, 'turnstile reader', captcha: true);
    }
    throw SourceFailure(config.id, 'unsupported');
  }
}
