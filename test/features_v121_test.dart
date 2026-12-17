import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangahub/data/app_lock.dart';
import 'package:mangahub/data/db.dart';
import 'package:mangahub/data/stats_logic.dart';

ReadingDayRow day(String d, {int seconds = 0, int chapters = 0}) =>
    ReadingDayRow(day: d, seconds: seconds, chaptersRead: chapters);

MangaRow manga(String sourceId, int seconds, {String genres = ''}) =>
    MangaRow(
      key: '$sourceId|u',
      sourceId: sourceId,
      url: 'u',
      title: 't',
      favourite: true,
      totalReadingSeconds: seconds,
      addedAt: 0,
      hidden: false,
      genres: genres,
      personalRating: 0,
      personalReview: '',
      lastKnownChapterAt: 0,
    );

void main() {
  group('SHA-256', () {
    test('متجهات معروفة', () {
      expect(sha256Hex(utf8.encode('')),
          'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
      expect(sha256Hex(utf8.encode('abc')),
          'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
      expect(
          sha256Hex(utf8.encode(
              'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq')),
          '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1');
    });

    test('كود الاسترجاع: شكل وتطبيع', () {
      final code = AppLockService.generateRecoveryCode();
      expect(code, matches(RegExp(r'^[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4}$')));
      expect(AppLockService.normalizeRecoveryCode(' abcd-efgh '), 'ABCDEFGH');
    });
  });

  group('إحصائيات أعمق', () {
    test('سلسلة أيام تنتهي اليوم', () {
      final now = DateTime(2026, 12, 17);
      final days = [
        day('2026-12-17', seconds: 60),
        day('2026-12-16', chapters: 2),
        day('2026-12-15', seconds: 10),
        day('2026-12-13', seconds: 10),
      ];
      expect(readingStreak(days, now), 3);
    });

    test('سلسلة تنتهي أمس لا تنكسر قبل قراءة اليوم', () {
      final now = DateTime(2026, 12, 17);
      final days = [day('2026-12-16', seconds: 5), day('2026-12-15', seconds: 5)];
      expect(readingStreak(days, now), 2);
      expect(readingStreak(const [], now), 0);
    });

    test('فصول الأسبوع من الاثنين', () {
      // 2026-12-17 خميس؛ الاثنين 2026-12-14.
      final now = DateTime(2026, 12, 17);
      final days = [
        day('2026-12-13', chapters: 9), // أحد قبل الأسبوع
        day('2026-12-14', chapters: 3),
        day('2026-12-17', chapters: 4),
        day('2026-12-20', chapters: 9), // مستقبل
      ];
      expect(chaptersThisWeek(days, now), 7);
    });

    test('أكثر مصدر وتصنيف', () {
      final rows = [
        manga('a', 100, genres: '["أكشن","خيال"]'),
        manga('b', 300, genres: '["أكشن"]'),
        manga('a', 50),
      ];
      expect(topSource(rows), ('b', 300));
      List<String> genresOf(MangaRow r) => r.genres.isEmpty
          ? const []
          : (jsonDecode(r.genres) as List).map((e) => e.toString()).toList();
      expect(topGenre(rows, genresOf)?.$1, 'أكشن');
      expect(topSource(const []), isNull);
    });
  });
}
