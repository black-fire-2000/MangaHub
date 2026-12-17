import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangahub/sources/github_sources.dart';
import 'package:mangahub/sources/html_source.dart' show mergeCookieHeaders;
import 'package:mangahub/sources/source.dart';
import 'package:mangahub/sources/sources_store.dart';

SourceConfig cfg(String id, String url, {bool enabled = true, int v = 1}) =>
    SourceConfig(
        id: id, name: id, baseUrl: url, engine: SourceEngineType.generic,
        enabled: enabled, version: v);

void main() {
  group('كتالوج GitHub', () {
    test('تحليل سليم مع الإصدار', () {
      final c = parseSourcesCatalog(
          '{"schemaVersion":1,"version":3,"sources":['
          '{"id":"a","name":"أ","baseUrl":"https://a.com","engine":"generic"}]}');
      expect(c.version, 3);
      expect(c.sources.single.id, 'a');
    });

    test('شكل فاسد يُرفض كاملًا لا جزئيًا', () {
      expect(() => parseSourcesCatalog('{"version":1}'),
          throwsFormatException);
      expect(
          () => parseSourcesCatalog(
              '{"schemaVersion":9,"sources":[]}'),
          throwsFormatException);
    });

    test('دمج: تحديث بالمعرف يحفظ التفعيل ولا يحذف المحلي', () {
      final local = [cfg('a', 'https://old.com', enabled: false),
        cfg('mine', 'https://mine.com')];
      final remote = [cfg('a', 'https://new.com', v: 2),
        cfg('b', 'https://b.com')];
      final r = mergeCatalog(local, remote);
      expect(r.summary.updated, ['a']);
      expect(r.summary.added, ['b']);
      expect(r.merged.length, 3);
      expect(r.merged.first.baseUrl, 'https://new.com');
      expect(r.merged.first.enabled, isFalse);
    });

    test('دمج تلقائي: لا إضافة صامتة لجديد', () {
      final r = mergeCatalog(
          [cfg('a', 'https://a.com')],
          [cfg('a', 'https://a.com'), cfg('b', 'https://b.com')],
          addNew: false);
      expect(r.summary.isEmpty, isTrue);
      expect(r.merged.length, 1);
    });

    test('normalizeDomain', () {
      expect(normalizeDomain('https://www.Example.com/path'),
          'example.com');
      expect(normalizeDomain('example.com'), 'example.com');
      expect(normalizeDomain(''), '');
    });
  });

  group('كوكيز التحقق', () {
    test('دمج الكوكيز: الأصلية تكسب وتشمل cf_clearance', () {
      final merged = mergeCookieHeaders(
          'session=old; theme=dark', 'cf_clearance=abc; session=new');
      expect(merged, contains('cf_clearance=abc'));
      expect(merged, contains('session=new'));
      expect(merged, contains('theme=dark'));
      expect(merged, isNot(contains('session=old')));
    });
  });

  group('README وملف المصادر', () {
    test('كتلة JSON المختصرة في README تُستورد فعلًا', () {
      final readme = File('README.md').readAsStringSync();
      final match =
          RegExp(r'```json\n([\s\S]*?)\n```').firstMatch(readme);
      expect(match, isNotNull, reason: 'لا كتلة json في README');
      final sources = parseSourcesJson(match!.group(1)!);
      expect(sources.length, greaterThanOrEqualTo(2));
      final catalog = parseSourcesCatalog(match.group(1)!);
      expect(catalog.sources.length, sources.length);
    });

    test('ملف sources/mangahub-sources.json صالح كاملًا', () {
      final text =
          File('sources/mangahub-sources.json').readAsStringSync();
      final catalog = parseSourcesCatalog(text);
      expect(catalog.version, greaterThanOrEqualTo(1));
      expect(catalog.sources.length, greaterThanOrEqualTo(10));
      final ids = catalog.sources.map((c) => c.id).toSet();
      expect(ids.length, catalog.sources.length);
    });
  });
}
