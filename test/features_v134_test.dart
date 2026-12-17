import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangahub/core/models.dart';
import 'package:mangahub/sources/api_sources.dart';
import 'package:mangahub/sources/html_source.dart';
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
        final isJson = e.value.trimLeft().startsWith('{') ||
            e.value.trimLeft().startsWith('[');
        return ResponseBody.fromString(e.value, 200, headers: {
          Headers.contentTypeHeader: [
            isJson ? 'application/json' : 'text/html; charset=utf-8'
          ],
        });
      }
    }
    return ResponseBody.fromString('not found', 404);
  }

  @override
  void close({bool force = false}) {}
}

Dio dioWith(Map<String, String> routes) =>
    Dio()..httpClientAdapter = FakeAdapter(routes);

void main() {
  test('DAO: روابط صور API مضمّنة تُستخرج بترتيبها دون preload', () async {
    const config = SourceConfig(
      id: 'daoscans',
      name: 'داو سكانز',
      baseUrl: 'https://daoscans.com',
      engine: SourceEngineType.generic,
      mangaPrefix: '/manga/',
      selectors: {
        'pageUrlPattern': r'(/api/chapter-pages/[0-9a-f-]+\?part=\d+)',
      },
    );
    const body = '<link rel="preload" as="image" '
        'href="/api/chapter-pages/bbbb?part=0"/>'
        '<script>self.__next_f.push([1,"/api/chapter-pages/aaaa?part=0 '
        '/api/chapter-pages/aaaa?part=1 /api/chapter-pages/bbbb?part=0 '
        '/api/chapter-pages/bbbb?part=1"])</script>';
    final src = HtmlSource(config, dioWith({'chapter-1': body}));
    final pages = await src.pages(const ChapterItem(
        url: 'https://daoscans.com/manga/x/chapter/chapter-1',
        title: 'فصل 1',
        number: 1));
    expect(pages, [
      'https://daoscans.com/api/chapter-pages/aaaa?part=0',
      'https://daoscans.com/api/chapter-pages/aaaa?part=1',
      'https://daoscans.com/api/chapter-pages/bbbb?part=0',
      'https://daoscans.com/api/chapter-pages/bbbb?part=1',
    ]);
  });

  test('seriesRest: قائمة وبحث وتفاصيل بكل صفحات الفصول وصفحات',
      () async {
    const config = SourceConfig(
      id: 'arabicmanga',
      name: 'مانجا عربية',
      baseUrl: 'https://arabicmangaa.com',
      engine: SourceEngineType.api,
      mangaPrefix: '/manga/',
      api: {
        'type': 'seriesRest',
        'listPath': '/api/series?published=1&sort=latest&offset={offset}',
        'searchPath': '/api/series?published=1&q={q}',
        'detailPath': '/api/series/{slug}?chapterPage={page}',
        'pagesPath': '/api/chapters/{id}/pages',
        'pageImagePath': '/api/chapters/{id}/pages/{position}',
        'coverPath': '/api/covers/{id}?w=480',
      },
    );
    Map<String, dynamic> series(int page) => {
          'id': 'sid',
          'slug': 'one-piece',
          'title': 'One Piece',
          'description': 'وصف',
          'genre': 'Fantasy,Action',
          'status': 'Ongoing',
          'chapterList': {
            'pages': 2,
            'items': page == 1
                ? [
                    {'id': 'c2', 'number': 2, 'title': ''}
                  ]
                : [
                    {'id': 'c1', 'number': 1, 'title': 'البداية'}
                  ],
          },
        };
    final src = ApiSource(
        config,
        dioWith({
          'q=one': jsonEncode([series(1)]),
          'offset=0': jsonEncode([series(1)]),
          'chapterPage=2': jsonEncode(series(2)),
          'chapterPage=1': jsonEncode(series(1)),
          '/api/chapters/c2/pages': jsonEncode([
            {'position': 1},
            {'position': 0},
          ]),
        }));
    final latest = await src.latest();
    expect(latest.single.title, 'One Piece');
    expect(latest.single.coverUrl,
        'https://arabicmangaa.com/api/covers/sid?w=480');
    final found = await src.search('one');
    expect(found.single.url, 'https://arabicmangaa.com/manga/one-piece');
    final details = await src.details(found.single);
    expect(details.chapters.map((c) => c.number), [2, 1]);
    final pages = await src.pages(details.chapters.first);
    expect(pages, [
      'https://arabicmangaa.com/api/chapters/c2/pages/0',
      'https://arabicmangaa.com/api/chapters/c2/pages/1',
    ]);
  });

  test('seoLogin: فصول من العدد المعلن وصفحات تتطلب دخولًا', () async {
    const config = SourceConfig(
      id: 'madox',
      name: 'مادوكس',
      baseUrl: 'https://madoxmanga.com',
      engine: SourceEngineType.api,
      latestPath: '/manga',
      mangaPrefix: '/manga/',
      api: {'type': 'seoLogin'},
    );
    const detail = '<html><body><h1>مانهوا سولو ليفيلنغ</h1>'
        '<p>مكتمل · 3 فصل · 2018</p>'
        '<a class="cta" href="/#/browse/w/105398">اقرأ الآن</a>'
        '</body></html>';
    final src = ApiSource(config, dioWith({'/manga/uuid-solo': detail}));
    final details = await src.details(const MangaItem(
        sourceId: 'madox',
        url: 'https://madoxmanga.com/manga/uuid-solo',
        title: 'Solo Leveling'));
    expect(details.chapters.map((c) => c.number), [3, 2, 1]);
    expect(details.chapters.first.url, contains('wid=105398'));
    await expectLater(
      src.pages(details.chapters.first),
      throwsA(isA<SourceFailure>()
          .having((e) => e.captcha, 'captcha', isTrue)),
    );
  });
}
