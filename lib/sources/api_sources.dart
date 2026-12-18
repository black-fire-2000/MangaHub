import 'dart:convert';

import 'package:dio/dio.dart';

import '../core/models.dart';
import 'html_source.dart';
import 'source.dart';

/// محرك API عام: البروتوكول ونقاط النهاية تأتي من تعريف المصدر
/// الذي أضافه المستخدم (api في JSON)، لا من الكود.
/// البروتوكولات المدعومة: appswat | trpc | publicSeries | seriesRest.
/// seriesRest بروتوكول REST عام تُعرَّف نقاط نهايته في JSON المصدر:
/// listPath/searchPath/detailPath/pagesPath/pageImagePath بقوالب
/// {q} {slug} {id} {page} {offset} {position}، وحقول العمل
/// slug/title/description/genre/status وchapterList{items,pages}.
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
  bool get _isSeriesRest => _protocol == 'seriesRest';
  bool get _isSeoLogin => _protocol == 'seoLogin';
  bool get _isMangaDex => _protocol == 'mangadex';

  // ── seriesRest (REST عام من JSON) ──
  String _tpl(String key, String fallback, Map<String, String> vars) {
    var path = _apiStr(key, fallback);
    vars.forEach((k, v) => path = path.replaceAll('{$k}', v));
    return path.startsWith('http') ? path : '${config.baseUrl}$path';
  }

  MangaItem _restItem(Map<String, dynamic> j) {
    final slug = (j['slug'] ?? j['id'] ?? '').toString();
    final genres = (j['genre'] ?? j['genres'] ?? '')
        .toString()
        .split(',')
        .map((g) => g.trim())
        .where((g) => g.isNotEmpty)
        .toList();
    final coverPath = _apiStr('coverPath', '');
    return MangaItem(
      sourceId: config.id,
      url: '${config.baseUrl}${config.mangaPrefix}$slug',
      title: (j['title'] ?? slug).toString(),
      coverUrl: coverPath.isEmpty
          ? (j['coverUrl'] ?? j['cover'])?.toString()
          : _tpl('coverPath', '', {
              'id': (j['id'] ?? '').toString(),
              'slug': slug,
            }),
      status: j['status']?.toString(),
      description: j['description']?.toString(),
      genres: genres,
      latestChapter: j['latest_number'] != null
          ? 'فصل ${j['latest_number']}'
          : null,
      adult: looksAdult(genres.join(' ')),
    );
  }

  Future<List<MangaItem>> _restList(String url) async {
    final data = await _getJson(url);
    final list = _maps(data is Map ? (data['data'] ?? data['items']) : data);
    return list
        .map(_restItem)
        .where((i) => i.title.isNotEmpty)
        .toList();
  }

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


  // ── MangaDex (API رسمي، إنجليزي) ──
  MangaItem _dexItem(Map<String, dynamic> j) {
    final id = (j['id'] ?? '').toString();
    final attrs = j['attributes'] is Map
        ? Map<String, dynamic>.from(j['attributes'] as Map)
        : const <String, dynamic>{};
    String titleOf(dynamic v) {
      if (v is Map) {
        return (v['en'] ?? v.values.firstOrNull ?? '').toString();
      }
      return '';
    }
    var title = titleOf(attrs['title']);
    if (title.isEmpty) {
      for (final alt in _maps(attrs['altTitles'])) {
        title = titleOf(alt);
        if (title.isNotEmpty) break;
      }
    }
    String? cover;
    for (final rel in _maps(j['relationships'])) {
      if (rel['type'] == 'cover_art' && rel['attributes'] is Map) {
        final file = (rel['attributes'] as Map)['fileName'];
        if (file != null) {
          cover = 'https://uploads.mangadex.org/covers/$id/$file.256.jpg';
        }
      }
    }
    final tags = _maps(attrs['tags'])
        .map((t) => t['attributes'] is Map
            ? titleOf((t['attributes'] as Map)['name'])
            : '')
        .where((e) => e.isNotEmpty)
        .toList();
    return MangaItem(
      sourceId: config.id,
      url: '${config.baseUrl}/title/$id',
      title: title.isEmpty ? id : title,
      coverUrl: cover,
      status: attrs['status']?.toString(),
      description: titleOf(attrs['description']),
      genres: tags,
      language: 'en',
    );
  }

  Future<List<MangaItem>> _dexList(String extra) async {
    final data = await _getJson('$_apiBase/manga?limit=30'
        '&availableTranslatedLanguage[]=en&includes[]=cover_art'
        '&contentRating[]=safe&contentRating[]=suggestive$extra');
    return _maps(data is Map ? data['data'] : null)
        .map(_dexItem)
        .where((i) => i.title.isNotEmpty)
        .toList();
  }

  @override
  Future<List<MangaItem>> latest({int page = 1}) async {
    if (_isMangaDex) {
      return _dexList(
          '&offset=${(page - 1) * 30}&order[latestUploadedChapter]=desc');
    }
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
    if (_isSeoLogin) {
      return HtmlSource(
              config.copyWith(engine: SourceEngineType.generic), dio,
              cookie: cookie)
          .latest(page: page);
    }
    if (_isSeriesRest) {
      return _restList(_tpl('listPath', '/api/series?published=1', {
        'page': '$page',
        'offset': '${(page - 1) * 20}',
      }));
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
    if (_isMangaDex) {
      return _dexList(
          '&title=${Uri.encodeQueryComponent(query)}&order[followedCount]=desc');
    }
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
    if (_isSeoLogin) {
      final all = await HtmlSource(
              config.copyWith(engine: SourceEngineType.generic), dio,
              cookie: cookie)
          .latest();
      final q = query.toLowerCase();
      return all.where((i) => i.title.toLowerCase().contains(q)).toList();
    }
    if (_isSeriesRest) {
      return _restList(_tpl('searchPath', '/api/series?published=1&q={q}',
          {'q': Uri.encodeQueryComponent(query)}));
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
    if (_isMangaDex) {
      final id = Uri.parse(item.url).pathSegments.last;
      final chapters = <ChapterItem>[];
      final seenNumbers = <double>{};
      var offset = 0;
      while (offset < 10000) {
        final data = await _getJson('$_apiBase/manga/$id/feed'
            '?translatedLanguage[]=en&order[chapter]=asc'
            '&limit=500&offset=$offset'
            '&contentRating[]=safe&contentRating[]=suggestive');
        final list = _maps(data is Map ? data['data'] : null);
        if (list.isEmpty) break;
        for (final c in list) {
          final attrs = c['attributes'] is Map
              ? Map<String, dynamic>.from(c['attributes'] as Map)
              : const <String, dynamic>{};
          final pages = (attrs['pages'] as num?)?.toInt() ?? 0;
          if (pages <= 0 || attrs['externalUrl'] != null) continue;
          final number =
              double.tryParse((attrs['chapter'] ?? '').toString()) ?? 0;
          if (!seenNumbers.add(number)) continue;
          final title = (attrs['title'] ?? '').toString().trim();
          chapters.add(ChapterItem(
            url: '${config.baseUrl}/chapter/${c['id']}',
            title: title.isNotEmpty
                ? 'Chapter ${number.toStringAsFixed(number % 1 == 0 ? 0 : 1)}: $title'
                : 'Chapter ${number.toStringAsFixed(number % 1 == 0 ? 0 : 1)}',
            number: number,
          ));
        }
        offset += list.length;
        final total = (data is Map ? (data['total'] as num?)?.toInt() : null) ?? 0;
        if (offset >= total) break;
      }
      chapters.sort((a, b) => b.number.compareTo(a.number));
      return MangaDetails(item, chapters);
    }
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
    if (_isSeoLogin) {
      // طبقة SEO عامة (عنوان/قصة/غلاف/عدد فصول/معرّف داخلي) بينما
      // القراءة خلف تسجيل دخول المستخدم نفسه وحصته اليومية.
      final html = HtmlSource(
          config.copyWith(engine: SourceEngineType.generic), dio,
          cookie: cookie);
      final base = await html.details(item);
      if (base.chapters.isNotEmpty) return base;
      String body = '';
      try {
        final res = await dio.get<String>(item.url,
            options: Options(
                headers: _headers, responseType: ResponseType.plain));
        body = res.data ?? '';
      } catch (_) {}
      final wid =
          RegExp(r'#/browse/w/(\d+)').firstMatch(body)?.group(1) ?? '';
      final count = int.tryParse(
              RegExp(r'(\d+)\s*فصل').firstMatch(body)?.group(1) ?? '') ??
          0;
      if (wid.isEmpty || count <= 0) return base;
      return MangaDetails(base.item, [
        for (var n = count; n >= 1; n--)
          ChapterItem(
            url: '${item.url}?wid=$wid&n=$n',
            title: 'فصل $n',
            number: n.toDouble(),
          ),
      ], related: base.related);
    }
    if (_isSeriesRest) {
      final slug = Uri.decodeComponent(Uri.parse(item.url).pathSegments.last);
      Future<Map<String, dynamic>> fetchPage(int page) async {
        final data = await _getJson(_tpl(
            'detailPath', '/api/series/{slug}?chapterPage={page}',
            {'slug': Uri.encodeComponent(slug), 'page': '$page'}));
        if (data is! Map) {
          throw SourceFailure(config.id, 'bad series response');
        }
        return Map<String, dynamic>.from(data);
      }

      final first = await fetchPage(1);
      final detailed = _restItem(first);
      final chapterList = first['chapterList'] is Map
          ? Map<String, dynamic>.from(first['chapterList'] as Map)
          : const <String, dynamic>{};
      final totalPages = (chapterList['pages'] as num?)?.toInt() ?? 1;
      final rawChapters = <Map<String, dynamic>>[
        ..._maps(chapterList['items'] ?? first['chapters']),
      ];
      // كل صفحات قائمة الفصول (50 في الصفحة) بدفعات متوازية.
      for (var start = 2; start <= totalPages && start <= 400; start += 4) {
        final batch = await Future.wait([
          for (var p = start; p < start + 4 && p <= totalPages; p++)
            fetchPage(p),
        ]);
        for (final data in batch) {
          final cl = data['chapterList'] is Map
              ? Map<String, dynamic>.from(data['chapterList'] as Map)
              : const <String, dynamic>{};
          rawChapters.addAll(_maps(cl['items'] ?? data['chapters']));
        }
      }
      final seen = <String>{};
      final chapters = <ChapterItem>[];
      for (final c in rawChapters) {
        final cid = (c['id'] ?? '').toString();
        if (cid.isEmpty || !seen.add(cid)) continue;
        final number = (c['number'] as num?)?.toDouble() ?? 0;
        final title = (c['title'] ?? '').toString().trim();
        chapters.add(ChapterItem(
          url: '${config.baseUrl}${config.mangaPrefix}$slug'
              '/chapter-$number?cid=${Uri.encodeQueryComponent(cid)}',
          title: title.isNotEmpty
              ? title
              : 'فصل ${number.toStringAsFixed(number % 1 == 0 ? 0 : 1)}',
          number: number,
        ));
      }
      chapters.sort((a, b) => b.number.compareTo(a.number));
      return MangaDetails(
          item.copyWith(
              title: detailed.title,
              coverUrl: detailed.coverUrl,
              description: detailed.description,
              status: detailed.status,
              genres: detailed.genres,
              adult: detailed.adult),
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
    if (_isMangaDex) {
      final id = Uri.parse(chapter.url).pathSegments.last;
      final data = await _getJson('$_apiBase/at-home/server/$id');
      if (data is! Map) throw SourceFailure(config.id, 'no pages');
      final base = (data['baseUrl'] ?? '').toString();
      final ch = data['chapter'] is Map
          ? Map<String, dynamic>.from(data['chapter'] as Map)
          : const <String, dynamic>{};
      final hash = (ch['hash'] ?? '').toString();
      final files = ((ch['dataSaver'] ?? ch['data']) as List? ?? const [])
          .map((e) => e.toString())
          .where((e) => e.isNotEmpty)
          .toList();
      if (base.isEmpty || hash.isEmpty || files.isEmpty) {
        throw SourceFailure(config.id, 'no pages');
      }
      return [for (final f in files) '$base/data-saver/$hash/$f'];
    }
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
    if (_isSeoLogin) {
      // لا قراءة دون جلسة المستخدم: نطلب تسجيل الدخول داخل التطبيق
      // (شارة تحقق) بدل ادعاء صفحات غير موجودة.
      if (cookie == null || cookie!.isEmpty) {
        throw SourceFailure(config.id, 'login required', captcha: true);
      }
      final q = Uri.parse(chapter.url).queryParameters;
      final wid = q['wid'] ?? '';
      final n = q['n'] ?? '${chapter.number.toInt()}';
      // نقاط نهاية مرشحة من JSON المصدر، تُجرَّب بجلسة المستخدم فقط
      // ويُستخرج منها أي روابط صور بعمق.
      final candidates = (config.api['pageCandidates'] as List? ?? const [])
          .map((e) => e.toString())
          .toList();
      for (final tpl in candidates) {
        try {
          final url = tpl
              .replaceAll('{wid}', wid)
              .replaceAll('{n}', n)
              .replaceAll('{base}', config.baseUrl);
          final data = await _getJson(url);
          final urls = <String>[];
          void walk(dynamic v) {
            if (v is String) {
              if (RegExp(r'^https?://.+\.(jpg|jpeg|png|webp)(\?.*)?$',
                      caseSensitive: false)
                  .hasMatch(v)) {
                if (!urls.contains(v)) urls.add(v);
              }
            } else if (v is List) {
              v.forEach(walk);
            } else if (v is Map) {
              v.values.forEach(walk);
            }
          }

          walk(data);
          if (urls.length >= 2) return urls;
        } catch (_) {
          // مرشح فاشل: جرّب التالي.
        }
      }
      throw SourceFailure(config.id, 'login session pages unavailable',
          captcha: true);
    }
    if (_isSeriesRest) {
      final cid = Uri.parse(chapter.url).queryParameters['cid'] ?? '';
      if (cid.isEmpty) {
        throw SourceFailure(config.id, 'chapter id missing');
      }
      final data = await _getJson(_tpl(
          'pagesPath', '/api/chapters/{id}/pages',
          {'id': Uri.encodeComponent(cid)}));
      final positions = _maps(data)
          .map((p) => (p['position'] as num?)?.toInt())
          .whereType<int>()
          .toList()
        ..sort();
      if (positions.isEmpty) throw SourceFailure(config.id, 'no pages');
      return [
        for (final pos in positions)
          _tpl('pageImagePath', '/api/chapters/{id}/pages/{position}', {
            'id': Uri.encodeComponent(cid),
            'position': '$pos',
          }),
      ];
    }
    if (_isProComic) {
      // القراءة الكاملة خلف Turnstile بعد 3 صفحات — نعرض شارة تحقق
      // بدل ادعاء أن الفصل كامل.
      throw SourceFailure(config.id, 'turnstile reader', captcha: true);
    }
    throw SourceFailure(config.id, 'unsupported');
  }
}
