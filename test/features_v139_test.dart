import 'package:cupertino_ui/cupertino_ui.dart' as cup;
import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalMaterialLocalizations, GlobalCupertinoLocalizations;
import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mangahub/core/models.dart';
import 'package:mangahub/core/settings.dart';
import 'package:mangahub/sources/html_source.dart';
import 'package:mangahub/sources/source.dart';
import 'package:mangahub/ui/settings_screens.dart';

void main() {
  sourceEngineTests();
  group('اكتشاف لغة الجهاز (v1.3.9)', () {
    test('تلقائي: عربي الجهاز -> واجهة عربية', () {
      expect(resolveArabic(AppLanguage.system, ['ar', 'en']), isTrue);
      expect(resolveArabic(AppLanguage.system, ['ar']), isTrue);
    });
    test('تلقائي: إنجليزي الجهاز -> واجهة إنجليزية', () {
      expect(resolveArabic(AppLanguage.system, ['en', 'ar']), isFalse);
    });
    test('تلقائي: لغة غير مدعومة -> إنجليزية', () {
      expect(resolveArabic(AppLanguage.system, ['fr']), isFalse);
      expect(resolveArabic(AppLanguage.system, ['de', 'es']), isFalse);
      expect(resolveArabic(AppLanguage.system, const []), isFalse);
    });
    test('تلقائي: أول لغة مدعومة في تفضيلات الجهاز تكسب', () {
      expect(resolveArabic(AppLanguage.system, ['fr', 'ar']), isTrue);
      expect(resolveArabic(AppLanguage.system, ['fr', 'en', 'ar']), isFalse);
    });
    test('الاختيار الصريح يغلب لغة الجهاز', () {
      expect(resolveArabic(AppLanguage.arabic, ['en']), isTrue);
      expect(resolveArabic(AppLanguage.english, ['ar']), isFalse);
    });
    test('ترحيل v1.3.8: إنجليزي صريح يُحترم، والافتراضي يصبح تلقائيًا', () {
      expect(migrateAppLanguage(null, false), AppLanguage.english);
      expect(migrateAppLanguage(null, true), AppLanguage.system);
      expect(migrateAppLanguage(null, null), AppLanguage.system);
      expect(migrateAppLanguage(1, false), AppLanguage.arabic);
      expect(migrateAppLanguage(99, null), AppLanguage.english);
    });
  });

  group('تبديل فوري وحفظ (v1.3.9)', () {
    test('setAppLanguage يطبق فورًا ولا يمس لغات المصادر', () async {
      SharedPreferences.setMockInitialValues({
        'sourceLanguages': 'ar',
        'sourceLanguagesChosen': true,
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      // انتظر تحميل الإعدادات.
      for (var i = 0; i < 50 && !container.read(settingsProvider).loaded; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final notifier = container.read(settingsProvider.notifier);
      notifier.setAppLanguage(AppLanguage.english);
      var s = container.read(settingsProvider);
      expect(s.appLanguage, AppLanguage.english);
      expect(s.arabic, isFalse);
      expect(s.sourceLanguages, 'ar'); // لغة المصادر لم تتغير
      notifier.setAppLanguage(AppLanguage.arabic);
      s = container.read(settingsProvider);
      expect(s.arabic, isTrue);
      expect(s.sourceLanguages, 'ar');
      // الحفظ الفعلي في التخزين.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('appLanguage'), AppLanguage.arabic.index);
    });

    testWidgets('من الإعدادات: اختيار English يقلب الواجهة LTR فورًا',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'appLanguage': AppLanguage.arabic.index,
        'sourceLanguages': 'ar,en',
        'sourceLanguagesChosen': true,
      });
      await tester.pumpWidget(ProviderScope(
        child: Consumer(builder: (context, ref, _) {
          final settings = ref.watch(settingsProvider);
          return MaterialApp(
            locale: Locale(settings.arabic ? 'ar' : 'en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              cup.GlobalCupertinoLocalizations.delegate,
            ],
            home: const AppearanceSettingsPage(),
          );
        }),
      ));
      await tester.pumpAndSettle();
      expect(find.text('لغة التطبيق'), findsOneWidget);
      expect(find.text('لغات المصادر'), findsOneWidget);
      expect(Directionality.of(tester.element(find.text('لغة التطبيق'))),
          TextDirection.rtl);

      await tester.tap(find.text('لغة التطبيق'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('English'));
      await tester.pumpAndSettle();

      expect(find.text('App language'), findsOneWidget);
      expect(find.text('Source languages'), findsOneWidget);
      expect(Directionality.of(tester.element(find.text('App language'))),
          TextDirection.ltr);
    });
  });
}

// ── محركات المصادر الإنجليزية (v1.3.9) ──
class _FakeAdapter implements HttpClientAdapter {
  final Map<String, String> routes;
  final List<String> requested = [];
  _FakeAdapter(this.routes);
  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final url = options.uri.toString();
    requested.add(url);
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

void sourceEngineTests() {
  test('رقم الفصل: كلمة مفتاحية قبل التاريخ، وبداية Mgeko', () {
    expect(parseChapterNumber('Chapter 75 03 Dec 2026'), 75);
    expect(parseChapterNumber('31-eng-li 2 days, 21 hours'), 31);
    expect(parseChapterNumber('Chapter 200 Last Read 2024-09-07'), 200);
  });

  test('بحث clientFilter يرشح قائمة الأعمال محليًا', () async {
    const html = '<a href="/series/solo-farming" title="Solo Farming">x</a>'
        '<a href="/series/other" title="Other Thing">y</a>';
    final dio = Dio()..httpClientAdapter = _FakeAdapter({'/series': html});
    final src = HtmlSource(
        const SourceConfig(
            id: 'v', name: 'V', baseUrl: 'https://v.example',
            engine: SourceEngineType.generic, language: 'en',
            searchTemplate: '/series', mangaPrefix: '/series/',
            selectors: {'searchMode': 'clientFilter'}),
        dio);
    final r = await src.search('solo');
    expect(r.map((e) => e.title), ['Solo Farming']);
  });

  test('قائمة RSC ssrItems (Comizy)', () async {
    const html = '<script>{"ssrItems":[{"url":"/solo-play",'
        '"name":"Solo Play","cover":"https://x/c.webp"}]}</script>';
    final dio = Dio()..httpClientAdapter = _FakeAdapter({'/search': html});
    final src = HtmlSource(
        const SourceConfig(
            id: 'c', name: 'C', baseUrl: 'https://c.example',
            engine: SourceEngineType.generic, language: 'en',
            searchTemplate: '/search?q={q}', mangaPrefix: '/',
            selectors: {'listMode': 'rscItems'}),
        dio);
    final r = await src.search('solo');
    expect(r.single.title, 'Solo Play');
    expect(r.single.url, 'https://c.example/solo-play');
  });

  test('قالب بحث معرّف لا يرجع أحدث الأعمال عند صفر نتائج', () async {
    final adapter = _FakeAdapter({'/search': '<html>no results</html>'});
    final dio = Dio()..httpClientAdapter = adapter;
    final src = HtmlSource(
        const SourceConfig(
            id: 'x', name: 'X', baseUrl: 'https://x.example',
            engine: SourceEngineType.generic, language: 'en',
            searchTemplate: '/search?q={q}'),
        dio);
    expect(await src.search('zzz'), isEmpty);
    expect(adapter.requested.length, 1);
  });

  test('pagesSuffix يجلب صور الفصل من نقطة فرعية (WeebCentral)', () async {
    final adapter = _FakeAdapter({
      '/images': '<section id="chapter-images">'
          '<img src="https://cdn.example/1.jpg">'
          '<img src="https://cdn.example/2.jpg"></section>',
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final src = HtmlSource(
        const SourceConfig(
            id: 'w', name: 'W', baseUrl: 'https://w.example',
            engine: SourceEngineType.generic, language: 'en',
            selectors: {
              'pagesSuffix': '/images?reading_style=long_strip',
              'pageImage': '#chapter-images img',
            }),
        dio);
    final pages = await src.pages(const ChapterItem(
        url: 'https://w.example/chapters/ABC', title: 'Chapter 1', number: 1));
    expect(pages.length, 2);
    expect(adapter.requested.single, contains('/chapters/ABC/images'));
  });
}
