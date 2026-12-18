import 'package:flutter_test/flutter_test.dart';
import 'package:mangahub/core/settings.dart';
import 'package:mangahub/sources/github_sources.dart';
import 'package:mangahub/sources/source.dart';

void main() {
  test('لغة المصدر من JSON والافتراضي عربي', () {
    final en = SourceConfig.fromJson({
      'id': 'x', 'name': 'X', 'baseUrl': 'https://x.example',
      'engine': 'generic', 'language': 'en',
    });
    final ar = SourceConfig.fromJson({
      'id': 'y', 'name': 'Y', 'baseUrl': 'https://y.example',
      'engine': 'generic',
    });
    expect(en.language, 'en');
    expect(ar.language, 'ar');
    expect(en.toJson()['language'], 'en');
  });

  test('دمج الكتالوج يضيف لغات المستخدم فقط', () {
    SourceConfig cfg(String id, String lang) => SourceConfig(
        id: id, name: id, baseUrl: 'https://$id.example',
        engine: SourceEngineType.generic, language: lang);
    final r = mergeCatalog([], [cfg('a', 'ar'), cfg('b', 'en')],
        languages: {'en'});
    expect(r.merged.map((c) => c.id), ['b']);
  });

  test('لغات المصادر منفصلة عن لغة الواجهة', () {
    const s = AppSettings(arabic: true, sourceLanguages: 'en');
    expect(s.arabic, isTrue);
    expect(s.sourceLanguageSet, {'en'});
    expect(s.toBackupJson()['sourceLanguages'], 'en');
  });
}
