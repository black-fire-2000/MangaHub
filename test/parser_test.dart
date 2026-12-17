import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangahub/data/local_import.dart';
import 'dart:convert';

import 'package:mangahub/core/models.dart';
import 'package:mangahub/data/cloud.dart';
import 'package:mangahub/data/import_other.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mangahub/sources/html_source.dart';
import 'package:mangahub/sources/sources_store.dart';
import 'package:mangahub/sources/source.dart';

class FakeAdapter implements HttpClientAdapter {
  final Map<String, String> routes;
  FakeAdapter(this.routes);

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final url = options.uri.toString();
    for (final e in routes.entries) {
      if (url.contains(e.key)) {
        return ResponseBody.fromString(e.value, 200, headers: {
          Headers.contentTypeHeader: ['text/html; charset=utf-8'],
        });
      }
    }
    return ResponseBody.fromString('not found', 404);
  }

  @override
  void close({bool force = false}) {}
}

HtmlSource sourceWith(SourceConfig config, Map<String, String> routes) {
  final dio = Dio()..httpClientAdapter = FakeAdapter(routes);
  return HtmlSource(config, dio);
}

void main() {
  localImportTests();
  test('parseChapterNumber', () {
    expect(parseChapterNumber('الفصل 123'), 123);
    expect(parseChapterNumber('Chapter 45.5'), 45.5);
    expect(parseChapterNumber('https://x.com/manga/berserk/386/'), 386);
  });

  test('لا مصادر مدمجة: تحليل JSON المستخدم فقط', () {
    final sources = parseSourcesJson(
        '{"schemaVersion":1,"sources":[{"id":"x","name":"مصدر","baseUrl":"https://example.com","engine":"madara","version":2}]}');
    expect(sources.length, 1);
    expect(sources.first.engine, SourceEngineType.madara);
    expect(sources.first.version, 2);
    expect(() => parseSourcesJson('{"schemaVersion":99,"sources":[]}'),
        throwsFormatException);
    expect(() => parseSourcesJson('{"schemaVersion":1,"sources":[]}'),
        throwsFormatException);
  });

  test('استيراد JSON: إضافة وتحديث بنفس id مع الحفاظ على التعطيل', () {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(userSourcesProvider.notifier);
    final first = parseSourcesJson(
        '{"schemaVersion":1,"sources":[{"id":"a","name":"أ","baseUrl":"https://a.example","engine":"generic"}]}');
    var summary = notifier.applyImport(first);
    expect(summary.added, ['أ']);
    notifier.setEnabled('a', false);
    final second = parseSourcesJson(
        '{"schemaVersion":1,"sources":[{"id":"a","name":"أ","baseUrl":"https://new.example","engine":"generic","version":2},{"id":"b","name":"ب","baseUrl":"https://b.example","engine":"iken"}]}');
    summary = notifier.applyImport(second);
    expect(summary.added, ['ب']);
    expect(summary.updated, ['أ']);
    expect(notifier.byId('a')!.baseUrl, 'https://new.example');
    expect(notifier.byId('a')!.enabled, isFalse);
    expect(notifier.current.length, 2);
  });

  test('Madara: قائمة + فصول + صفحات', () async {
    const config = SourceConfig(
      id: 'asq', name: 'العاشق', baseUrl: 'https://3asq.online',
      engine: SourceEngineType.madara, latestPath: '/manga/?m_orderby=latest',
      searchTemplate: '/?s={q}&post_type=wp-manga', mangaPrefix: '/manga/',
    );
    final src = sourceWith(config, {
      'm_orderby=latest': '''
        <div class="page-item-detail"><a href="https://3asq.online/manga/berserk/">
        <img data-src="https://3asq.online/cover.jpg" alt="Berserk"></a>
        <div class="post-title"><h3><a href="https://3asq.online/manga/berserk/">Berserk</a></h3></div>
        <a href="https://3asq.online/manga/berserk/386/">الفصل 386</a></div>''',
      '/manga/berserk/386': '''
        <div class="reading-content">
        <img data-src="https://3asq.online/p1.jpg">
        <img data-src="https://3asq.online/p2.jpg">
        <img src="https://3asq.online/logo.png">
        </div>''',
      '/manga/berserk/': '''
        <h1>Berserk</h1>
        <meta property="og:image" content="https://3asq.online/big.jpg">
        <div class="summary__content">وصف العمل</div>
        <a href="https://3asq.online/manga/berserk/386/">الفصل 386</a>
        <a href="https://3asq.online/manga/berserk/385/">الفصل 385</a>''',
    });
    final latest = await src.latest();
    expect(latest.length, 1);
    expect(latest.first.title, 'Berserk');
    expect(latest.first.coverUrl, 'https://3asq.online/cover.jpg');
    final details = await src.details(latest.first);
    expect(details.chapters.length, 2);
    expect(details.chapters.first.number, 386);
    final pages = await src.pages(details.chapters.first);
    expect(pages.length, 2);
    expect(pages.first, endsWith('p1.jpg'));
  });

  test('Iken/عام: سلسلة وفصول مرقمة', () async {
    const config = SourceConfig(
      id: 'teamx', name: 'تيم إكس', baseUrl: 'https://fareeqx.com',
      engine: SourceEngineType.generic, latestPath: '/',
      searchTemplate: '/search?keyword={q}', mangaPrefix: '/series/',
    );
    final src = sourceWith(config, {
      'fareeqx.com/series/martial-peak': '''
        <h1>Martial Peak</h1>
        <a href="https://fareeqx.com/series/martial-peak/22">الفصل 22</a>
        <a href="https://fareeqx.com/series/martial-peak/21">الفصل 21</a>''',
      'fareeqx.com/': '''
        <a href="https://fareeqx.com/series/martial-peak">
        <img src="https://cdn.fareeqx.com/c.jpg" alt="Martial Peak"></a>''',
    });
    final latest = await src.latest();
    expect(latest.first.title, 'Martial Peak');
    final details = await src.details(latest.first);
    expect(details.chapters.map((c) => c.number), [22, 21]);
  });

  test('كابتشا تُكتشف وتُرمى كـ SourceFailure', () async {
    const config = SourceConfig(
      id: 'starz', name: 'ستارز', baseUrl: 'https://starzmanga.org',
      engine: SourceEngineType.madara, mangaPrefix: '/manga/',
    );
    final src = sourceWith(config, {
      'starzmanga.org': '<title>Just a moment...</title>cf-challenge',
    });
    expect(() => src.latest(),
        throwsA(isA<SourceFailure>().having((e) => e.captcha, 'captcha', true)));
  });

  group('تدفق رابط الموقع ← قاعدة البيانات', () {
    test('normalizeDomain يوحّد النطاق', () {
      expect(CloudService.normalizeDomain('https://www.Example.com/x'),
          'example.com');
      expect(CloudService.normalizeDomain('example.com'), 'example.com');
      expect(CloudService.normalizeDomain('https://ar.site.org/'),
          'ar.site.org');
    });

    test('البحث بالرابط يجد المصدر من الكاش أوفلاين بلا سحابة', () async {
      const cfg = SourceConfig(
        id: 'x', name: 'موقع', baseUrl: 'https://example.com',
        engine: SourceEngineType.madara,
        selectors: {'chapterLink': '.wp-manga-chapter a'},
      );
      SharedPreferences.setMockInitialValues({
        'cloudCatalogCache': jsonEncode({
          'schemaVersion': 1,
          'sources': [cfg.toJson()],
        }),
      });
      final found = await CloudService.lookupSourceByUrl(
          const CloudConfig(), 'https://www.example.com/manga/foo');
      expect(found?.id, 'x');
      expect(found?.selectors['chapterLink'], '.wp-manga-chapter a');
    });

    test('موقع غير موجود = null صريح بلا تخمين', () async {
      SharedPreferences.setMockInitialValues({});
      final found = await CloudService.lookupSourceByUrl(
          const CloudConfig(), 'https://unknown-site.example');
      expect(found, isNull);
    });
  });

  group('استيراد من تطبيقات أخرى', () {
    test('Kotatsu ZIP: مفضلة وسجل وفئات', () {
      final archive = Archive()
        ..addFile(ArchiveFile.string('categories.json',
            '[{"id":1,"title":"أقرأها"}]'))
        ..addFile(ArchiveFile.string('favourites.json',
            '[{"manga":{"title":"عمل أ","url":"/manga/a","publicUrl":"https://x.example/manga/a","coverUrl":"https://x.example/c.jpg","source":"X"},"categoryId":1}]'))
        ..addFile(ArchiveFile.string('history.json',
            '[{"manga":{"title":"عمل أ","url":"/manga/a","publicUrl":"https://x.example/manga/a","source":"X"},"page":7,"percent":0.5,"chaptersCount":40,"updatedAt":123}]'));
      final bytes = Uint8List.fromList(ZipEncoder().encode(archive));
      final preview = parseOtherAppBackup(bytes);
      expect(preview.format, contains('Kotatsu'));
      expect(preview.items.length, 1);
      expect(preview.items.first.favourite, isTrue);
      expect(preview.items.first.categories, ['أقرأها']);
      expect(preview.items.first.chapterNumber, 20);
      expect(preview.items.first.page, 7);
    });

    test('Tachiyomi JSON قديم', () {
      final preview = parseOtherAppBackup(Uint8List.fromList(utf8.encode(
          '{"mangas":[{"manga":["/manga/b","عمل ب",123],"history":[["/manga/b/chapter-9",999,3]],"categories":[0]}],"categories":[["مفضلتي"]]}')));
      expect(preview.items.first.title, 'عمل ب');
      expect(preview.items.first.chapterNumber, 9);
      expect(preview.items.first.categories, ['مفضلتي']);
    });

    test('tachibk يرفض صراحة بلا ادعاء دعم', () {
      final gz = GZipEncoder().encode([0x08, 0x01, 0x12, 0x03, 1, 2, 3]);
      expect(() => parseOtherAppBackup(Uint8List.fromList(gz)),
          throwsFormatException);
    });
  });
}

void localImportTests() {
  test('natural sort 1 2 10', () {
    final names = ['10.jpg', '2.jpg', '1.jpg']
      ..sort(LocalImport.naturalCompare);
    expect(names, ['1.jpg', '2.jpg', '10.jpg']);
  });
  test('archive images ordered, corrupt throws', () {
    final a = Archive()
      ..addFile(ArchiveFile('10.png', 1, [1]))
      ..addFile(ArchiveFile('2.jpg', 1, [2]))
      ..addFile(ArchiveFile('notes.txt', 1, [3]));
    final zip = Uint8List.fromList(ZipEncoder().encode(a));
    final imgs = LocalImport.archiveImages('x.cbz', zip);
    expect(imgs.map((e) => e.$1).toList(), ['2.jpg', '10.png']);
    expect(
        () => LocalImport.archiveImages(
            'bad.cbz', Uint8List.fromList([1, 2, 3])),
        throwsFormatException);
  });
}
