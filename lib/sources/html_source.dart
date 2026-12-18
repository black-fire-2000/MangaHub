import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import '../core/models.dart';
import 'source.dart';

const kUserAgent =
    'Mozilla/5.0 (Linux; Android 14; Infinix HOT 50) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

/// دمج ترويستي كوكيز: الأخيرة تكسب عند تكرار الاسم.
/// كوكيز CookieManager الأصلية (تشمل HttpOnly) تُمرَّر أخيرة.
String mergeCookieHeaders(String a, String b) {
  final map = <String, String>{};
  for (final part in [...a.split(';'), ...b.split(';')]) {
    final kv = part.trim();
    final eq = kv.indexOf('=');
    if (eq <= 0) continue;
    map[kv.substring(0, eq).trim()] = kv.substring(eq + 1).trim();
  }
  return map.entries.map((e) => '${e.key}=${e.value}').join('; ');
}

/// محلل HTML عام يغطي Madara وIken وThemesia والمواقع المخصصة
/// عبر إعدادات المصدر، بدل نسخ محلل لكل موقع.
class HtmlSource implements MangaSource {
  @override
  final SourceConfig config;
  final Dio dio;
  final String? cookie;
  final Map<String, Future<dynamic>> _inflight = {};
  DateTime? _cooldownUntil;

  HtmlSource(this.config, this.dio, {this.cookie});

  Map<String, String> get _headers => {
        'User-Agent': kUserAgent,
        'Accept-Language': 'ar,en;q=0.8',
        'Referer': '${config.baseUrl}/',
        ...config.headers,
        if (cookie != null && cookie!.isNotEmpty) 'Cookie': cookie!,
      };

  @override
  Map<String, String> get imageHeaders => {
        // الكوكيز لا تذهب لخوادم الصور (CDN غالبًا نطاق آخر):
        // تسريب جلسة التحقق لطرف ثالث. UA وReferer يكفيان عادة.
        'User-Agent': kUserAgent,
        'Referer': '${config.baseUrl}/',
      };

  Future<String> _get(String url, {CancelToken? cancel}) async {
    final now = DateTime.now();
    if (_cooldownUntil != null && now.isBefore(_cooldownUntil!)) {
      throw SourceFailure(config.id, 'cooldown', captcha: true);
    }
    // قفل طلبات متزامنة لنفس الرابط (Mutex بسيط).
    final existing = _inflight[url];
    if (existing != null) return await existing as String;
    final future = () async {
      try {
        final res = await dio.get<String>(url,
            cancelToken: cancel,
            options: Options(
              headers: _headers,
              responseType: ResponseType.plain,
              followRedirects: true,
              validateStatus: (s) => s != null && s < 500,
              sendTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(seconds: 25),
            ));
        final body = res.data ?? '';
        if (res.statusCode == 403 || res.statusCode == 503 ||
            _isCaptchaPage(body)) {
          _cooldownUntil = DateTime.now().add(const Duration(minutes: 2));
          throw SourceFailure(config.id, 'captcha/http ${res.statusCode}',
              captcha: true);
        }
        if ((res.statusCode ?? 0) >= 400) {
          throw SourceFailure(config.id, 'http ${res.statusCode}');
        }
        return body;
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel) rethrow;
        throw SourceFailure(config.id, e.message ?? 'network');
      } finally {
        _inflight.remove(url);
      }
    }();
    _inflight[url] = future;
    return future;
  }

  bool _isCaptchaPage(String body) {
    final head = body.length > 6000 ? body.substring(0, 6000) : body;
    return head.contains('Just a moment') ||
        head.contains('cf-challenge') ||
        head.contains('Attention Required') ||
        head.contains('لحظة واحدة من فضلك') && head.contains('challenge');
  }

  String _abs(String? href, String pageUrl) {
    if (href == null || href.isEmpty) return '';
    var h = href.trim();
    if (h.startsWith('//')) h = 'https:$h';
    try {
      return Uri.parse(pageUrl).resolve(h).toString();
    } catch (_) {
      return h;
    }
  }

  String? _imgSrc(Element img, String pageUrl) {
    for (final attr in ['data-src', 'data-lazy-src', 'data-original', 'src']) {
      final v = img.attributes[attr];
      if (v != null && v.isNotEmpty && !v.startsWith('data:') &&
          !v.startsWith('#') && !v.startsWith('javascript:') &&
          !v.contains('dflazy') && !v.contains('placeholder') &&
          !v.contains('nocover')) {
        return _abs(v, pageUrl);
      }
    }
    final srcset = img.attributes['data-srcset'] ?? img.attributes['srcset'];
    if (srcset != null && srcset.isNotEmpty) {
      final first = srcset.split(',').first.trim().split(' ').first;
      if (first.isNotEmpty && !first.startsWith('data:')) {
        return _abs(first, pageUrl);
      }
    }
    return null;
  }

  static const _knownPrefixes = [
    '/manga/', '/series/', '/comic/', '/manhwa/', '/manhua/', '/title/',
  ];

  bool _isMangaLink(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final path = uri.path;
    String? prefix;
    if (path.startsWith(config.mangaPrefix)) {
      prefix = config.mangaPrefix;
    } else {
      for (final k in _knownPrefixes) {
        if (path.startsWith(k)) { prefix = k; break; }
      }
    }
    if (prefix == null) return false;
    final rest = path.substring(prefix.length);
    if (rest.isEmpty || rest == '/') return false;
    // رابط عمل = مقطع واحد؛ رابط فصل = مقطعان أو فيه chapter/رقم أخير.
    final segments = rest.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.length != 1) return false;
    const bad = {'feed', 'page', 'genre', 'type', 'status', 'author', 'list-mode', 'grid-mode', 'search', 'latest', 'popular'};
    return !bad.contains(segments.first);
  }

  /// قوائم Next.js RSC: الأعمال داخل ssrItems JSON مضمّن بلا روابط
  /// HTML (Comizy). يُفعَّل بـ selectors.listMode = rscItems.
  List<MangaItem> _parseListRsc(String body, String pageUrl) {
    // فك سلاسل RSC نفسها أولًا (push([1,"..."])) حتى لا تكسر
    // علامات تنصيص داخل الوصف بنية JSON.
    final decoded = StringBuffer();
    for (final m in RegExp(r'self\.__next_f\.push\(\[\d+,"').allMatches(body)) {
      var i = m.end;
      final buf = StringBuffer('"');
      var esc = false;
      for (; i < body.length; i++) {
        final ch = body[i];
        buf.write(ch);
        if (esc) { esc = false; continue; }
        if (ch == r'\') { esc = true; continue; }
        if (ch == '"') break;
      }
      try {
        decoded.write(jsonDecode(buf.toString()));
      } catch (_) {}
    }
    final unescaped = body.contains('"ssrItems":[')
        ? body
        : (decoded.isEmpty
            ? body.replaceAll(r'\"', '"')
            : decoded.toString());
    final start = unescaped.indexOf('"ssrItems":[');
    if (start < 0) return [];
    final arrStart = unescaped.indexOf('[', start);
    var depth = 0;
    var inStr = false;
    var esc = false;
    int? arrEnd;
    for (var i = arrStart; i < unescaped.length; i++) {
      final ch = unescaped[i];
      if (esc) { esc = false; continue; }
      if (ch == r'\') { esc = true; continue; }
      if (ch == '"') inStr = !inStr;
      if (inStr) continue;
      if (ch == '[' || ch == '{') depth++;
      if (ch == ']' || ch == '}') {
        depth--;
        if (depth == 0) { arrEnd = i; break; }
      }
    }
    if (arrEnd == null) return [];
    try {
      final list = jsonDecode(unescaped.substring(arrStart, arrEnd + 1));
      if (list is! List) return [];
      return [
        for (final e in list)
          if (e is Map && (e['url'] ?? e['slug']) != null)
            MangaItem(
              sourceId: config.id,
              url: _abs((e['url'] ?? '/${e['slug']}').toString(), pageUrl),
              title: (e['name'] ?? e['title'] ?? e['slug']).toString(),
              coverUrl: e['cover']?.toString(),
              status: e['status']?.toString(),
              latestChapter: e['displayChapters']?.toString(),
              adult: looksAdult((e['name'] ?? '').toString()),
            ),
      ];
    } catch (_) {
      return [];
    }
  }

  List<MangaItem> _parseList(String body, String pageUrl) {
    if (config.selectors['listMode'] == 'rscItems') {
      final rsc = _parseListRsc(body, pageUrl);
      if (rsc.isNotEmpty) return rsc;
    }
    final doc = html_parser.parse(body);
    final custom = _parseListCustom(doc, pageUrl);
    if (custom.isNotEmpty) return custom;
    // Madara بلا محددات مخصصة: بطاقات النتائج/الأحدث القياسية، وإلا
    // التقط المحلل العام روابط الشريط الجانبي وعناوين أغلفة غريبة.
    if (config.engine == SourceEngineType.madara) {
      for (final itemSel in ['.c-tabs-item', '.page-item-detail']) {
        final madara = _parseListCustomInner(doc, pageUrl,
            {'link': '.post-title a', 'title': '.post-title'}, itemSel);
        if (madara.isNotEmpty) return madara;
      }
    }
    final seen = <String>{};
    final items = <MangaItem>[];
    for (final a in doc.querySelectorAll('a[href]')) {
      final url = _abs(a.attributes['href'], pageUrl).split('#').first;
      if (!_isMangaLink(url) || seen.contains(url)) continue;
      // العنوان: title attr أو نص الرابط أو alt الصورة أو عنوان قريب.
      var title = (a.attributes['title'] ?? '').trim();
      final img = a.querySelector('img');
      if (title.isEmpty) title = (img?.attributes['alt'] ?? '').trim();
      // أغلفة بلا عنوان حقيقي (MangaKatana: alt="[Cover]") لا تُحتسب.
      if (title == '[Cover]' || title == 'Cover') title = '';
      if (title.startsWith('Cover for ')) title = title.substring(10);
      if (title.isEmpty) title = a.text.trim();
      Element? scope = a;
      for (var i = 0; i < 4 && scope != null; i++) {
        scope = scope.parent;
        if (scope == null) break;
        if (title.isEmpty) {
          final h = scope.querySelector('h2, h3, h4, .post-title, .title');
          title = h?.text.trim() ?? '';
        }
      }
      title = title.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (title.length < 2) continue;
      // الغلاف: صورة داخل الرابط أو في الحاوية القريبة.
      String? cover = img == null ? null : _imgSrc(img, pageUrl);
      if (cover == null) {
        Element? s2 = a;
        for (var i = 0; i < 4 && s2 != null && cover == null; i++) {
          s2 = s2.parent;
          final im = s2?.querySelector('img');
          if (im != null) cover = _imgSrc(im, pageUrl);
        }
      }
      // آخر فصل من الحاوية.
      String? latest;
      Element? s3 = a;
      for (var i = 0; i < 4 && s3 != null && latest == null; i++) {
        s3 = s3.parent;
        if (s3 == null) break;
        for (final ca in s3.querySelectorAll('a[href]')) {
          final t = ca.text.trim();
          if (RegExp(r'(فصل|chapter|ch\.?)\s*\d', caseSensitive: false)
              .hasMatch(t)) {
            latest = t.replaceAll(RegExp(r'\s+'), ' ');
            break;
          }
        }
      }
      seen.add(url);
      items.add(MangaItem(
        sourceId: config.id, url: url, title: title, coverUrl: cover,
        latestChapter: latest, adult: looksAdult(title),
      ));
    }
    return items;
  }


  /// قائمة بمحددات CSS مخصصة من تعريف المصدر (selectors في JSON):
  /// listItem, title, cover, link.
  List<MangaItem> _parseListCustom(Document doc, String pageUrl) {
    final sel = config.selectors;
    final itemSel = sel['listItem'];
    if (itemSel == null || itemSel.isEmpty) return [];
    try {
      return _parseListCustomInner(doc, pageUrl, sel, itemSel);
    } catch (_) {
      // محدد CSS فاسد في JSON مستورد لا يسقط المصدر كله:
      // نرجع للمحلل العام.
      return [];
    }
  }

  List<MangaItem> _parseListCustomInner(Document doc, String pageUrl,
      Map<String, String> sel, String itemSel) {
    final items = <MangaItem>[];
    final seen = <String>{};
    for (final el in doc.querySelectorAll(itemSel)) {
      final linkEl = sel['link'] != null
          ? el.querySelector(sel['link']!)
          : (el.localName == 'a' ? el : el.querySelector('a[href]'));
      final href = linkEl?.attributes['href'];
      if (href == null) continue;
      final url = _abs(href, pageUrl).split('#').first;
      if (seen.contains(url)) continue;
      var title = sel['title'] != null
          ? (el.querySelector(sel['title']!)?.text.trim() ?? '')
          : (linkEl?.attributes['title'] ??
              linkEl?.attributes['aria-label']?.replaceFirst('Open ', '') ??
              linkEl?.text.trim() ??
              '');
      title = title.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (title.startsWith('Cover for ')) title = title.substring(10);
      if (title.length < 2) continue;
      final img = sel['cover'] != null
          ? el.querySelector(sel['cover']!)
          : el.querySelector('img');
      seen.add(url);
      items.add(MangaItem(
        sourceId: config.id, url: url, title: title,
        coverUrl: img == null ? null : _imgSrc(img, pageUrl),
        adult: looksAdult(title),
      ));
    }
    return items;
  }

  @override
  Future<List<MangaItem>> latest({int page = 1}) async {
    var path = config.latestPath;
    if (page > 1) {
      path = path.contains('?')
          ? '$path&paged=$page'
          : '${path.endsWith('/') ? path : '$path/'}page/$page/';
    }
    final url = '${config.baseUrl}$path';
    final body = await _get(url);
    final items = _parseList(body, url);
    if (items.isEmpty) {
      throw SourceFailure(config.id, 'no items parsed');
    }
    return items;
  }

  @override
  Future<List<MangaItem>> search(String query) async {
    // مواقع تعرض كل أعمالها في صفحة قائمة واحدة والبحث فيها عند العميل
    // (Vortex/HiveToons): اجلب القائمة ورشّح بالعنوان محليًا.
    if (config.selectors['searchMode'] == 'clientFilter') {
      final url = '${config.baseUrl}${config.searchTemplate}';
      final body = await _get(url);
      final words = query
          .toLowerCase()
          .split(RegExp(r'\s+'))
          .where((w) => w.isNotEmpty)
          .toList();
      return _parseList(body, url)
          .where((item) {
            final hay =
                '${item.title} ${item.url}'.toLowerCase().replaceAll('-', ' ');
            return words.every(hay.contains);
          })
          .toList();
    }
    // قالب بحث معرّف فيه {q} يُوثق به وحده: تجربة قوالب أخرى عند
    // صفر نتائج كانت ترجع أحدث الأعمال كأنها نتائج بحث (تضليل).
    final templates = <String>[
      config.searchTemplate,
      if (!config.searchTemplate.contains('{q}')) ...[
        '/?s={q}&post_type=wp-manga',
        '/search?keyword={q}',
        '/search?q={q}',
        '/?s={q}',
        '/browse?search={q}',
      ],
    ];
    final seenTemplates = <String>{};
    for (final template in templates) {
      if (!seenTemplates.add(template)) continue;
      final path = template.replaceAll(
          '{q}', Uri.encodeQueryComponent(_transformQuery(query)));
      final url = '${config.baseUrl}$path';
      try {
        final body = await _get(url);
        final items = _parseList(body, url);
        if (items.isNotEmpty) return items;
      } on SourceFailure catch (e) {
        if (e.captcha) rethrow;
      }
    }
    return [];
  }

  /// تحويل صيغة الاستعلام لمواقع تطلب slug في مسار البحث
  /// (selectors.searchCase: underscore | titleUnderscore).
  String _transformQuery(String query) {
    final words = query.trim().split(RegExp(r'\s+'));
    return switch (config.selectors['searchCase']) {
      'underscore' => words.join('_').toLowerCase(),
      'titleUnderscore' => words
          .map((w) => w.isEmpty
              ? w
              : '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}')
          .join('_'),
      _ => query,
    };
  }

  @override
  Future<MangaDetails> details(MangaItem item) async {
    final body = await _get(item.url);
    final doc = html_parser.parse(body);
    var title = doc.querySelector('h1')?.text.trim() ?? item.title;
    title = title.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (title.isEmpty) title = item.title;
    String? cover = item.coverUrl;
    final og = doc.querySelector('meta[property="og:image"]');
    if (og != null) cover = _abs(og.attributes['content'], item.url);
    String? desc;
    final ogd = doc.querySelector('meta[property="og:description"]');
    desc = ogd?.attributes['content']?.trim();
    final descEl = doc.querySelector(
        '.summary__content, .description, .entry-content p, .synopsis, '
        '[class*="description"] p, [class*="synopsis"]');
    if (descEl != null && descEl.text.trim().length > (desc?.length ?? 0)) {
      desc = descEl.text.trim();
    }
    final genres = <String>[];
    for (final a in doc.querySelectorAll(
        'a[href*="/genre/"], a[href*="/genres/"], .genres a, .genre a')) {
      final t = a.text.trim();
      if (t.isNotEmpty && t.length < 40 && !genres.contains(t)) genres.add(t);
    }
    var chapters = _parseChapters(doc, item.url);
    // بعض المواقع ترقّم قائمة الفصول (40 في الصفحة مثلًا) — اجلب كل
    // الصفحات حتى النهاية وإلا ظهرت أحدث الفصول فقط.
    chapters = await _allChapterPages(doc, item.url, chapters);
    // Madara: الفصول الكاملة تُجلب بـ AJAX (الصفحة قد تعرض الأحدث فقط).
    if (config.engine == SourceEngineType.madara) {
      final ajax = await _madaraAjaxChapters(item.url);
      if (ajax.length > chapters.length) chapters = ajax;
    }
    final adult = item.adult || looksAdult(genres.join(' ')) ||
        looksAdult(desc ?? '');
    return MangaDetails(
      item.copyWith(
          title: title,
          coverUrl: cover,
          description: desc,
          genres: genres,
          adult: adult,
          status: _parseStatus(doc, body) ?? item.status,
          rating: _parseRating(doc, body),
          year: _parseYear(body),
          language: config.language == 'en' ? 'English' : 'العربية'),
      chapters,
      related: _parseRelated(doc, item),
    );
  }

  /// يجلب بقية صفحات قائمة الفصول إن كانت مرقّمة (?page=N أو /page/N/
  /// أو rel=next)، بدمج وإزالة تكرار وحماية من الحلقات وحد أقصى للصفحات.
  Future<List<ChapterItem>> _allChapterPages(
      Document firstDoc, String mangaUrl, List<ChapterItem> first) async {
    final pageUrls = _chapterPageUrls(firstDoc, mangaUrl);
    if (pageUrls.isEmpty) return first;
    final byUrl = {for (final c in first) c.url: c};
    // جلب متوازٍ محدود (4 دفعات) حتى لا تستغرق 97 صفحة دهرًا.
    for (var i = 0; i < pageUrls.length; i += 4) {
      final batch = pageUrls.skip(i).take(4);
      final bodies = await Future.wait(batch.map((u) async {
        try {
          return await _get(u);
        } catch (_) {
          return '';
        }
      }));
      var added = 0;
      for (var j = 0; j < bodies.length; j++) {
        if (bodies[j].isEmpty) continue;
        final doc = html_parser.parse(bodies[j]);
        for (final c in _parseChapters(doc, mangaUrl)) {
          if (!byUrl.containsKey(c.url)) {
            byUrl[c.url] = c;
            added++;
          }
        }
      }
      if (added == 0 && i > 8) break; // حماية من حلقات ترقيم وهمية
    }
    final out = byUrl.values.toList()
      ..sort((a, b) => b.number.compareTo(a.number));
    return out;
  }

  List<String> _chapterPageUrls(Document doc, String mangaUrl) {
    final base = Uri.parse(mangaUrl);
    final pages = <int, String>{};
    var maxPage = 1;
    for (final a in doc.querySelectorAll('a[href]')) {
      final url = _abs(a.attributes['href'], mangaUrl).split('#').first;
      final uri = Uri.tryParse(url);
      if (uri == null || uri.host != base.host) continue;
      int? n;
      final qp = uri.queryParameters['page'];
      if (qp != null && uri.path == base.path) n = int.tryParse(qp);
      final m = RegExp(r'/page/(\d+)/?$').firstMatch(uri.path);
      if (m != null &&
          uri.path.replaceAll(RegExp(r'page/\d+/?$'), '') ==
              (base.path.endsWith('/') ? base.path : '${base.path}/')) {
        n = int.tryParse(m.group(1)!);
      }
      if (n != null && n > 1 && n <= 400) {
        pages[n] = url;
        if (n > maxPage) maxPage = n;
      }
    }
    if (maxPage <= 1) return const [];
    // روابط الترقيم قد تعرض أول صفحات وآخر صفحة فقط — ولّد الكل بنفس النمط.
    final template = pages[pages.keys.reduce((a, b) => a < b ? a : b)]!;
    return [
      for (var n = 2; n <= maxPage; n++)
        pages[n] ??
            (template.contains('page=')
                ? template.replaceAll(RegExp(r'page=\d+'), 'page=$n')
                : template.replaceAll(RegExp(r'/page/\d+'), '/page/$n')),
    ];
  }

  String? _parseStatus(Document doc, String body) {
    final text = doc.body?.text ?? '';
    if (RegExp(r'مكتملة|مكتمل|Completed|Complete\b', caseSensitive: false)
        .hasMatch(text)) {
      // لا نعلن اكتمالًا إن وُجدت «مستمرة» صراحة أيضًا.
      if (!text.contains('مستمرة') && !text.contains('Ongoing')) {
        return config.language == 'en' ? 'Completed' : 'مكتملة';
      }
    }
    if (text.contains('مستمرة') || text.contains('Ongoing')) {
      return config.language == 'en' ? 'Ongoing' : 'مستمرة';
    }
    return null;
  }

  int? _parseYear(String body) {
    final m = RegExp(r'(?:سنة|عام|إصدار|year|released?)\D{0,20}((?:19|20)\d{2})',
            caseSensitive: false)
        .firstMatch(body);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  double? _parseRating(Document doc, String body) {
    final m = RegExp(
            r'"ratingValue"\s*:\s*"?([0-9]+(?:\.[0-9]+)?)')
        .firstMatch(body);
    if (m != null) {
      final v = double.tryParse(m.group(1)!);
      if (v != null && v > 0 && v <= 10) return v > 5 ? v / 2 : v;
    }
    for (final el in doc.querySelectorAll(
        '[class*="rating"], [class*="score"], .rate')) {
      final v = double.tryParse(
          RegExp(r'([0-9]+(?:\.[0-9]+)?)').firstMatch(el.text)?.group(1) ??
              '');
      if (v != null && v > 0 && v <= 5) return v;
      if (v != null && v > 5 && v <= 10) return v / 2;
    }
    return null;
  }

  List<MangaItem> _parseRelated(Document doc, MangaItem item) {
    final out = <MangaItem>[];
    final seen = <String>{item.url};
    for (final section in doc.querySelectorAll(
        '[class*="related"], [id*="related"], [class*="similar"], '
        '[class*="recommend"]')) {
      for (final a in section.querySelectorAll('a[href]')) {
        final url = _abs(a.attributes['href'], item.url).split('#').first;
        if (!_isMangaLink(url) || !seen.add(url)) continue;
        final img = a.querySelector('img');
        var title = (a.attributes['title'] ?? img?.attributes['alt'] ?? '')
            .trim();
        if (title.isEmpty) title = a.text.trim();
        title = title.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (title.length < 2) continue;
        out.add(MangaItem(
          sourceId: config.id,
          url: url,
          title: title,
          coverUrl: img == null ? null : _imgSrc(img, item.url),
          adult: looksAdult(title),
        ));
        if (out.length >= 18) return out;
      }
    }
    return out;
  }

  List<ChapterItem> _parseChapters(Document doc, String mangaUrl) {
    final chapterSel = config.selectors['chapterLink'];
    if (chapterSel != null && chapterSel.isNotEmpty) {
      try {
        final custom = _parseChaptersCustom(doc, mangaUrl, chapterSel);
        if (custom.isNotEmpty) {
          // محدد مخصص قد يلتقط جزءًا صغيرًا فقط إن تغيّرت بنية الموقع
          // (تيم إكس: روابط الفصول رقمية /series/{slug}/{n} بلا كلمة
          // chapter فكان المحدد يرجع فارغًا ولا تظهر فصول أبدًا).
          // إن وجد المحلل العام أضعافًا، فهو الأصح.
          final generic = _parseChaptersGeneric(doc, mangaUrl);
          return generic.length > custom.length * 2 ? generic : custom;
        }
      } catch (_) {
        // محدد فاسد: أكمل بالمحلل العام أسفل.
      }
    }
    return _parseChaptersGeneric(doc, mangaUrl);
  }

  bool _isShortcutChapterLink(String text) {
    final t = text.toLowerCase();
    return t == 'first chapter' ||
        t == 'last chapter' ||
        t == 'read first' ||
        t == 'read last' ||
        t == 'الفصل الأول' ||
        t == 'الفصل الأخير';
  }

  List<ChapterItem> _parseChaptersCustom(
      Document doc, String mangaUrl, String chapterSel) {
    {
      final seenC = <String>{};
      final out = <ChapterItem>[];
      for (final a in doc.querySelectorAll(chapterSel)) {
        final href = a.attributes['href'];
        if (href == null) continue;
        final url = _abs(href, mangaUrl).split('#').first;
        if (!seenC.add(url)) continue;
        var text = a.text.replaceAll(RegExp(r'\s+'), ' ').trim();
        // عنوان الفصل في عنصر داخلي محدد (Comizy: [data-chapter-name])
        // وإلا اختلط برقم الصف والتاريخ بلا فواصل.
        final titleSel = config.selectors['chapterTitle'];
        if (titleSel != null && titleSel.isNotEmpty) {
          final el = a.querySelector(titleSel);
          if (el != null && el.text.trim().isNotEmpty) {
            text = el.text.replaceAll(RegExp(r'\s+'), ' ').trim();
          }
        }
        if (_isShortcutChapterLink(text)) continue;
        var number = parseChapterNumber(text);
        if (number == 0) {
          number = parseChapterNumber(Uri.parse(url).pathSegments.lastOrNull ?? '');
        }
        final dateEl = a.parent?.querySelector(
            '[class*="date"], time, [data-date]');
        out.add(ChapterItem(
            url: url,
            title: text.isEmpty
                ? '${config.language == 'en' ? 'Chapter' : 'فصل'} ${number.toStringAsFixed(0)}'
                : text,
            number: number,
            dateText: dateEl?.attributes['data-date'] ??
                dateEl?.text.trim()));
      }
      if (out.isNotEmpty) {
        out.sort((a, b) => b.number.compareTo(a.number));
        return out;
      }
    }
    return const [];
  }

  List<ChapterItem> _parseChaptersGeneric(Document doc, String mangaUrl) {
    final seen = <String>{};
    final chapters = <ChapterItem>[];
    final mangaPath = Uri.parse(mangaUrl).path;
    for (final a in doc.querySelectorAll('a[href]')) {
      final url = _abs(a.attributes['href'], mangaUrl).split('#').first;
      if (url == mangaUrl || seen.contains(url)) continue;
      final path = Uri.tryParse(url)?.path ?? '';
      final text = a.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (_isShortcutChapterLink(text)) continue;
      final isChapter = path.startsWith(mangaPath) &&
              path.length > mangaPath.length ||
          RegExp(r'/(chapter|ch)[-_/]', caseSensitive: false).hasMatch(path) ||
          RegExp(r'^/chapters?/', caseSensitive: false).hasMatch(path) ||
          RegExp(r'^/Read\d*_', caseSensitive: false).hasMatch(path) ||
          RegExp(r'-(chapter|ch)-\d', caseSensitive: false).hasMatch(path);
      if (!isChapter) continue;
      if (path.contains('/genre/') || path.contains('/author/')) continue;
      var number = parseChapterNumber(text);
      if (number == 0) {
        number = parseChapterNumber(path.split('/').where((s) => s.isNotEmpty).lastOrNull ?? '');
      }
      if (number == 0 && !RegExp(r'فصل|chapter', caseSensitive: false)
          .hasMatch(text)) {
        continue;
      }
      seen.add(url);
      chapters.add(ChapterItem(
        url: url,
        title: text.isEmpty
            ? '${config.language == 'en' ? 'Chapter' : 'فصل'} ${number.toStringAsFixed(number % 1 == 0 ? 0 : 1)}'
            : text,
        number: number,
      ));
    }
    chapters.sort((a, b) => b.number.compareTo(a.number));
    // إزالة تكرار الرقم نفسه (روابط مكررة).
    final dedup = <ChapterItem>[];
    final nums = <double>{};
    for (final c in chapters) {
      if (c.number > 0 && nums.contains(c.number)) continue;
      nums.add(c.number);
      dedup.add(c);
    }
    return dedup;
  }

  Future<List<ChapterItem>> _madaraAjaxChapters(String mangaUrl) async {
    try {
      final ajaxUrl = '${mangaUrl.endsWith('/') ? mangaUrl : '$mangaUrl/'}ajax/chapters/';
      final res = await dio.post<String>(ajaxUrl,
          data: <String, String>{},
          options: Options(
              headers: {..._headers, 'X-Requested-With': 'XMLHttpRequest'},
              contentType: Headers.formUrlEncodedContentType,
              responseType: ResponseType.plain,
              validateStatus: (s) => s != null && s < 500));
      if ((res.statusCode ?? 0) >= 400) return [];
      final doc = html_parser.parse(res.data ?? '');
      return _parseChapters(doc, mangaUrl);
    } catch (_) {
      return [];
    }
  }

  @override
  Future<List<String>> pages(ChapterItem chapter) async {
    var url = chapter.url;
    // مواقع تجلب صور الفصل من نقطة نهاية فرعية (WeebCentral:
    // /chapters/{id}/images?reading_style=long_strip).
    final pagesSuffix = config.selectors['pagesSuffix'];
    if (pagesSuffix != null && pagesSuffix.isNotEmpty) {
      url = '$url$pagesSuffix';
    }
    if (config.engine == SourceEngineType.madara &&
        !url.contains('style=list')) {
      url = url.contains('?') ? '$url&style=list' : '$url?style=list';
    }
    final body = await _get(url);
    final pages = _parsePages(body, url);
    if (pages.isEmpty) {
      throw SourceFailure(config.id, 'no pages parsed');
    }
    return pages;
  }

  List<String> _parsePages(String body, String pageUrl) {
    final doc = html_parser.parse(body);
    final urls = <String>[];
    final seen = <String>{};
    void add(String? u) {
      if (u == null || u.isEmpty) return;
      final abs = _abs(u.replaceAll(r'\/', '/'), pageUrl);
      if (seen.contains(abs)) return;
      final low = abs.toLowerCase();
      if (low.contains('logo') || low.contains('icon') ||
          low.contains('avatar') || low.contains('banner') ||
          low.contains('dflazy') || low.endsWith('.svg') ||
          low.contains('gravatar') || low.contains('favicon') ||
          low.contains('/static/img/') || low.contains('detail-btn') ||
          low.contains('/icons/') || low.contains('default.png') ||
          low.contains('nocover') || low.contains('ocover') ||
          low.contains('/thumbnails/')) {
        return;
      }
      seen.add(abs);
      urls.add(abs);
    }

    // 0) نمط روابط صور في نص الصفحة من تعريف المصدر
    // (selectors.pageUrlPattern): مواقع Next.js تعرض الصور عبر
    // روابط API مضمّنة في RSC لا كوسوم img (مثل DAO Scans:
    // /api/chapter-pages/{id}?part=N). الترتيب = ترتيب الظهور.
    final pattern = config.selectors['pageUrlPattern'];
    if (pattern != null && pattern.isNotEmpty) {
      try {
        // روابط <link rel=preload> تسبق جسم القارئ وتخلّ بالترتيب.
        final stripped =
            body.replaceAll(RegExp(r'<link[^>]*rel="preload"[^>]*>'), '');
        for (final m in RegExp(pattern).allMatches(stripped)) {
          add((m.group(1) ?? m.group(0) ?? '').replaceAll(r'\/', '/'));
        }
      } catch (_) {
        // نمط فاسد في JSON مستورد: أكمل بالطرق التالية.
      }
      if (urls.isNotEmpty) return urls;
    }
    // 0ب) محدد صور مخصص من تعريف المصدر.
    final pageSel = config.selectors['pageImage'];
    if (pageSel != null && pageSel.isNotEmpty) {
      try {
        for (final img in doc.querySelectorAll(pageSel)) {
          add(_imgSrc(img, pageUrl));
        }
      } catch (_) {
        // محدد فاسد: أكمل بالحاويات المعروفة.
      }
      if (urls.isNotEmpty) return urls;
    }
    // 1) حاويات القراءة المعروفة.
    const containers = [
      '.reading-content', '#readerarea', '.chapter-content', '#chapter-content',
      '.reader-area', '[class*="reader"]', '[id*="reader"]', 'article',
    ];
    for (final sel in containers) {
      final el = doc.querySelector(sel);
      if (el == null) continue;
      for (final img in el.querySelectorAll('img')) {
        add(_imgSrc(img, pageUrl));
      }
      if (urls.length >= 4) return urls;
    }
    // 2) JSON مضمّن (Next.js RSC / ts_reader): قد يحمل كل الصفحات
    // بينما DOM يعرض أول صورتين فقط (Rocks).
    final jsonUrls = <String>[];
    final jsonSeen = <String>{};
    final imgRe = RegExp(
        r'https?:\\?/\\?/[^"\\ ]+?\.(?:jpg|jpeg|png|webp)(?:\?[^"\\ ]*)?',
        caseSensitive: false);
    for (final m in imgRe.allMatches(body)) {
      final u = _abs((m.group(0) ?? '').replaceAll(r'\/', '/'), pageUrl);
      final low = u.toLowerCase();
      if (jsonSeen.contains(u) || low.contains('logo') ||
          low.contains('cover') || low.contains('avatar') ||
          low.contains('banner') || low.contains('favicon') ||
          low.contains('/static/img/') || low.contains('detail-btn') ||
          low.contains('/icons/') || low.contains('default.png') ||
          low.contains('nocover') || low.contains('ocover') ||
          low.contains('/thumbnails/')) {
        continue;
      }
      jsonSeen.add(u);
      jsonUrls.add(u);
    }
    if (jsonUrls.length > urls.length) return jsonUrls;
    if (urls.isNotEmpty) return urls;
    // 3) كل صور الصفحة.
    for (final img in doc.querySelectorAll('img')) {
      final cls = (img.attributes['class'] ?? '').toLowerCase();
      if (cls.contains('logo') || cls.contains('avatar')) continue;
      add(_imgSrc(img, pageUrl));
    }
    return urls.isNotEmpty ? urls : jsonUrls;
  }

  /// فك JSON مضمّن عند الحاجة (مصادر Next.js).
  static dynamic extractNextData(String body) {
    final m = RegExp(r'<script id="__NEXT_DATA__"[^>]*>(.*?)</script>',
            dotAll: true)
        .firstMatch(body);
    if (m == null) return null;
    try {
      return jsonDecode(m.group(1)!);
    } catch (_) {
      return null;
    }
  }
}
