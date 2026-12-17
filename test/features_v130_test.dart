import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangahub/core/models.dart';
import 'package:mangahub/data/chapter_analysis.dart';
import 'package:mangahub/data/import_other.dart';
import 'package:mangahub/data/pdf_export.dart';

ChapterItem ch(double n) =>
    ChapterItem(url: 'u$n', title: 'الفصل $n', number: n);

void main() {
  group('كشف الفصول الناقصة والمكررة', () {
    test('ناقص ومكرر', () {
      final a = analyzeChapters([ch(5), ch(4), ch(4), ch(2), ch(1)]);
      expect(a.missing, [3]);
      expect(a.duplicates, [4]);
      expect(a.hasIssues, isTrue);
    });
    test('سليم', () {
      final a = analyzeChapters([ch(3), ch(2.5), ch(2), ch(1)]);
      expect(a.hasIssues, isFalse);
    });
  });

  group('تقدير وقت الإنهاء', () {
    test('بسرعته', () {
      final e = estimateFinish(
          totalChapters: 100, currentChapter: 40, chaptersReadRecent: 28);
      expect(e?.remainingChapters, 60);
      expect(e?.chaptersPerDay, 2);
      expect(e?.days, 30);
    });
    test('بلا سرعة معروفة = null صريح', () {
      expect(
          estimateFinish(
              totalChapters: 10, currentChapter: 1, chaptersReadRecent: 0),
          isNull);
    });
  });

  group('تصدير PDF', () {
    test('بنية PDF صالحة البداية والنهاية', () {
      final jpg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]);
      final pdf = buildPdf([(jpg, 800, 1200), (jpg, 800, 1000)]);
      final text = ascii.decode(pdf, allowInvalid: true);
      expect(text.startsWith('%PDF-1.4'), isTrue);
      expect(text.contains('/Count 2'), isTrue);
      expect(text.trimRight().endsWith('%%EOF'), isTrue);
    });
  });

  group('استيراد أوسع', () {
    test('Mangayomi', () {
      final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
        'manga': [
          {'name': 'عمل أ', 'link': 'https://x.test/a', 'sourceId': 's1'}
        ]
      })));
      final preview = parseOtherAppBackup(bytes);
      expect(preview.format, contains('Mangayomi'));
      expect(preview.items.single.title, 'عمل أ');
    });
    test('Aidoku', () {
      final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
        'library': [
          {'title': 'عمل ب', 'url': 'https://y.test/b', 'sourceId': 's2'}
        ]
      })));
      final preview = parseOtherAppBackup(bytes);
      expect(preview.format, contains('Aidoku'));
      expect(preview.items.single.favourite, isTrue);
    });
    test('قائمة CSV وروابط', () {
      final bytes = Uint8List.fromList(utf8.encode(
          'عمل ج,https://z.test/c,مصدر\nhttps://z.test/d\n'));
      final preview = parseOtherAppBackup(bytes);
      expect(preview.items.length, 2);
      expect(preview.items.first.title, 'عمل ج');
    });
  });
}
