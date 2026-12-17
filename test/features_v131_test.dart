import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mangahub/core/models.dart';
import 'package:mangahub/core/settings.dart';
import 'package:mangahub/data/app_lock.dart';
import 'package:mangahub/data/db.dart';
import 'package:mangahub/features/update/delta_update_service.dart';
import 'package:mangahub/sources/engine.dart';
import 'package:mangahub/sources/source.dart';
import 'package:mangahub/ui/continue_reading.dart';
import 'package:mangahub/ui/cover_palette.dart';

MangaRow manga(String key, {bool hidden = false}) => MangaRow(
      key: key,
      sourceId: key.split('|').first,
      url: 'https://example.com/$key',
      title: 'عمل $key',
      coverUrl: null,
      favourite: true,
      totalReadingSeconds: 0,
      addedAt: 0,
      hidden: hidden,
      genres: '',
      personalRating: 0,
      personalReview: '',
      lastKnownChapterAt: 0,
    );

HistoryRow history(String key, int at,
        {double chapter = 12, int page = 4, int total = 20}) =>
    HistoryRow(
      mangaKey: key,
      chapterUrl: 'https://example.com/$key/ch$chapter',
      chapterTitle: 'فصل $chapter',
      chapterNumber: chapter,
      lastPage: page,
      totalPages: total,
      lastPageOffset: 0,
      lastReadAt: at,
    );

List<int> rgba(int r, int g, int b, int count) => [
      for (var i = 0; i < count; i++) ...[r, g, b, 255]
    ];

class _FakeAdapter implements HttpClientAdapter {
  final Map<String, String> routes;
  final Set<String> failHosts;
  _FakeAdapter(this.routes, {this.failHosts = const {}});

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final url = options.uri.toString();
    if (failHosts.any(url.contains)) {
      return ResponseBody.fromString('blocked', 403);
    }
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

String listHtml(String slug, String title) =>
    '<html><body><a href="/manga/$slug/" title="$title">'
    '<img src="/c.jpg" alt="$title"></a></body></html>';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('زر المتابعة: اختيار آخر ثلاثة بلا مخفي', () {
    test('الأحدث أولًا والمخفي والمحذوف مستبعدان', () {
      final byKey = {
        'a|1': manga('a|1'),
        'b|2': manga('b|2', hidden: true),
        'c|3': manga('c|3'),
        'd|4': manga('d|4'),
      };
      final entries = pickContinueEntries(
        [
          history('a|1', 100),
          history('b|2', 400),
          history('c|3', 300),
          history('d|4', 200),
          history('x|9', 500), // محذوف من المكتبة
        ],
        byKey,
      );
      expect(entries.map((e) => e.manga.key), ['c|3', 'd|4', 'a|1']);
    });

    test('نسبة التقدم ووصف الموضع', () {
      final e = ContinueEntry(
          manga('a|1'), history('a|1', 1, chapter: 12, page: 4, total: 20));
      expect(e.pageProgress, closeTo(0.25, 0.001));
      expect(e.positionLabel(true), contains('فصل 12'));
      expect(e.positionLabel(true), contains('صفحة 5 من 20'));
    });

    test('لا سجل = لا زر', () {
      expect(pickContinueEntries(const [], const {}), isEmpty);
    });
  });

  group('لون الغلاف الديناميكي', () {
    test('غلاف أحمر يعطي بذرة حمراء وزرًا ورديًا فاتحًا في الداكن', () {
      final picked = dominantCoverColor(rgba(200, 30, 30, 400));
      expect(picked, isNotNull);
      expect(picked!.$2, isFalse);
      final palette =
          CoverPalette.fromSeed(picked.$1, true, neutral: picked.$2);
      final accentHsl = HSLColor.fromColor(palette.accent);
      expect(accentHsl.hue, anyOf(lessThan(25), greaterThan(335)));
      expect(accentHsl.lightness, greaterThan(0.65)); // باستيل
      // نص داكن فوق الزر الفاتح لقابلية القراءة
      expect(HSLColor.fromColor(palette.onAccent).lightness,
          lessThan(0.3));
      // الخلفية داكنة ملوّنة لا سوداء صرفة
      expect(HSLColor.fromColor(palette.backgroundTop).lightness,
          lessThan(0.2));
    });

    test('غلاف أزرق يعطي زرًا أزرق فاتحًا', () {
      final picked = dominantCoverColor(rgba(30, 80, 220, 400))!;
      final palette =
          CoverPalette.fromSeed(picked.$1, true, neutral: picked.$2);
      expect(HSLColor.fromColor(palette.accent).hue,
          inInclusiveRange(200, 240));
    });

    test('غلاف محايد يعطي زرًا أبيض في الداكن', () {
      final picked = dominantCoverColor(rgba(120, 110, 100, 400))!;
      expect(picked.$2, isTrue);
      final palette =
          CoverPalette.fromSeed(picked.$1, true, neutral: picked.$2);
      expect(HSLColor.fromColor(palette.accent).lightness,
          greaterThan(0.9));
    });

    test('بكسلات غير كافية = null فيرجع الأزرق الهوية', () {
      expect(dominantCoverColor(rgba(200, 30, 30, 5)), isNull);
      final fallback = CoverPalette.fallback(true);
      expect(fallback.fromCover, isFalse);
    });
  });

  group('البحث عن متشابه في كل المصادر', () {
    test('نتائج مجمعة وفشل مصدر لا يسقط الباقي والمعطّل مستبعد',
        () async {
      final dio = Dio()
        ..httpClientAdapter = _FakeAdapter(
          {
            'one.example': listHtml('villain', 'Villain Is Here'),
            'two.example': listHtml('villain2', 'Villain Is Here'),
          },
          failHosts: {'bad.example'},
        );
      const configs = [
        SourceConfig(
            id: 'one',
            name: 'مصدر واحد',
            baseUrl: 'https://one.example',
            engine: SourceEngineType.generic),
        SourceConfig(
            id: 'two',
            name: 'مصدر اثنان',
            baseUrl: 'https://two.example',
            engine: SourceEngineType.generic),
        SourceConfig(
            id: 'bad',
            name: 'مصدر محجوب',
            baseUrl: 'https://bad.example',
            engine: SourceEngineType.generic),
        SourceConfig(
            id: 'off',
            name: 'معطّل',
            baseUrl: 'https://one.example',
            engine: SourceEngineType.generic,
            enabled: false),
      ];
      final engine = SourceEngine(
          dio, const AppSettings(), configs, (_, _) {});
      final groups = await engine
          .searchSimilarAll('Villain Is Here',
              excludeKey: 'one|https://one.example/manga/villain/')
          .toList();
      expect(groups.length, 3); // المعطّل لا يُبحث فيه
      final ok = groups.where((g) => g.items.isNotEmpty).toList();
      final failed = groups.where((g) => g.failed).toList();
      expect(ok.length, 1); // نفسه مستبعد من مصدره، ويظهر في الآخر
      expect(ok.single.config.id, 'two');
      expect(failed.single.config.id, 'bad');
      expect(failed.single.failure, 'captcha');
    });

    test('ترتيب النتائج: التطابق التام أولًا', () {
      final items = [
        const MangaItem(
            sourceId: 's', url: 'u1', title: 'Villain Returns'),
        const MangaItem(
            sourceId: 's', url: 'u2', title: 'Villain Is Here'),
      ];
      final ranked = rankSimilar(items, 'Villain Is Here');
      expect(ranked.first.url, 'u2');
    });
  });

  group('إصلاحات التدقيق', () {
    test('حد محاولات PIN يتصاعد', () {
      expect(AppLockService.lockoutSecondsFor(4), 0);
      expect(AppLockService.lockoutSecondsFor(5), 30);
      expect(AppLockService.lockoutSecondsFor(8), 60);
      expect(AppLockService.lockoutSecondsFor(12), 300);
    });

    test('قفل مؤقت بعد 5 محاولات فاشلة حتى مع الرقم الصحيح',
        () async {
      SharedPreferences.setMockInitialValues({});
      await AppLockService.setPin('1234');
      for (var i = 0; i < 5; i++) {
        expect(await AppLockService.verifyPin('9999'), isFalse);
      }
      expect(await AppLockService.verifyPin('1234'), isFalse);
    });

    test('بيان تحديث برابط HTTP يُرفض', () {
      expect(
        () => UpdateManifest.fromJson({
          'versionName': '9.9.9',
          'versionCode': 99,
          'apkUrl': 'http://evil.example/app.apk',
          'apkSize': 1,
          'apkSha256': 'a' * 64,
          'patch': null,
        }),
        throwsFormatException,
      );
    });

    test('بيان تحديث سليم يُقبل وبيان ناقص يرمي بوضوح', () {
      final m = UpdateManifest.fromJson({
        'versionName': '1.3.1',
        'versionCode': 7,
        'apkUrl': 'https://github.com/x/y/app.apk',
        'apkSize': 10,
        'apkSha256': 'b' * 64,
        'patch': {
          'fromVersionCode': 6,
          'fromApkSha256': 'c' * 64,
          'url': 'https://github.com/x/y/app.patch',
          'size': 5,
          'sha256': 'd' * 64,
        },
      });
      expect(m.hasPatch, isTrue);
      expect(() => UpdateManifest.fromJson({'versionCode': 'x'}),
          throwsFormatException);
    });
  });
}
