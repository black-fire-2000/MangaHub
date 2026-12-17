import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangahub/core/models.dart';
import 'package:mangahub/sources/html_source.dart';
import 'package:mangahub/sources/source.dart';

class FakeAdapter implements HttpClientAdapter {
  final String body;
  FakeAdapter(this.body);
  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    return ResponseBody.fromString(body, 200, headers: {
      Headers.contentTypeHeader: ['text/html; charset=utf-8'],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  // تيم إكس (fareeqx.com): روابط الفصول رقمية /series/{slug}/{n}
  // بلا كلمة chapter، والمحدد القديم a[href*='/chapter'] كان يرجع
  // فارغًا فتظهر «الفصول (0)» ولا تظهر فصول أبدًا (فيديو أحمد).
  const page = '''
<html><head><title>Judgment</title></head><body>
<h1>Judgment</h1>
<a href="#chapter-contact">تواصل</a>
<a href="https://fareeqx.com/series/judgment/1">الفصل الاول الفصل 1</a>
<a href="https://fareeqx.com/series/judgment/18">فصل جديد الفصل 18</a>
<a href="https://fareeqx.com/series/judgment/16">الفصل 16 توقف مكانك 2 weeks ago</a>
<a href="https://fareeqx.com/series/other-work">عمل آخر</a>
</body></html>''';

  test('محدد chapterLink فارغ النتائج يرجع للمحلل العام (تيم إكس)',
      () async {
    final config = SourceConfig(
      id: 'teamx',
      name: 'تيم إكس',
      baseUrl: 'https://fareeqx.com',
      engine: SourceEngineType.generic,
      mangaPrefix: '/series/',
      selectors: const {'chapterLink': "a[href*='/chapter']"},
    );
    final dio = Dio()..httpClientAdapter = FakeAdapter(page);
    final details = await HtmlSource(config, dio).details(const MangaItem(
        sourceId: 'teamx',
        url: 'https://fareeqx.com/series/judgment',
        title: 'Judgment'));
    expect(details.chapters.map((c) => c.number), [18, 16, 1]);
  });

  test('بلا محدد مخصص: الفصول الرقمية تُقرأ مباشرة', () async {
    final config = SourceConfig(
      id: 'teamx',
      name: 'تيم إكس',
      baseUrl: 'https://fareeqx.com',
      engine: SourceEngineType.generic,
      mangaPrefix: '/series/',
    );
    final dio = Dio()..httpClientAdapter = FakeAdapter(page);
    final details = await HtmlSource(config, dio).details(const MangaItem(
        sourceId: 'teamx',
        url: 'https://fareeqx.com/series/judgment',
        title: 'Judgment'));
    expect(details.chapters.length, 3);
    expect(details.chapters.first.url,
        'https://fareeqx.com/series/judgment/18');
  });
}
