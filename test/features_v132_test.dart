import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mangahub/core/network_limits.dart';
import 'package:mangahub/core/settings.dart';
import 'package:mangahub/data/app_lock.dart';
import 'package:mangahub/data/backup_crypto.dart';
import 'package:mangahub/data/backup_rotation.dart';
import 'package:mangahub/data/cbz_stream.dart';
import 'package:mangahub/data/local_import.dart';
import 'package:mangahub/data/reader_position.dart';
import 'package:mangahub/sources/engine.dart';

class _ChunkAdapter implements HttpClientAdapter {
  final List<Uint8List> chunks;
  final Map<String, List<String>> headers;
  _ChunkAdapter(this.chunks, {this.headers = const {}});
  @override
  Future<ResponseBody> fetch(RequestOptions options,
          Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async =>
      ResponseBody(Stream.fromIterable(chunks), 200, headers: headers);
  @override
  void close({bool force = false}) {}
}

void main() {
  group('تشفير النسخة الاحتياطية', () {
    const plain = '{"app":"mangahub","manga":[{"title":"عمل سري"}]}';
    test('تشفير وفك بكلمة المرور الصحيحة', () {
      final envelope = BackupCrypto.encrypt(plain, 'كلمة-مرور-طويلة-123');
      expect(BackupCrypto.isEncrypted(envelope), isTrue);
      expect(envelope.contains('عمل سري'), isFalse);
      expect(BackupCrypto.decrypt(envelope, 'كلمة-مرور-طويلة-123'), plain);
    });
    test('كلمة مرور خاطئة تُرفض', () {
      final envelope = BackupCrypto.encrypt(plain, 'correct-password');
      expect(() => BackupCrypto.decrypt(envelope, 'wrong-password'),
          throwsFormatException);
    });
    test('العبث بالنص المشفر يُكتشف (GCM)', () {
      final envelope = BackupCrypto.encrypt(plain, 'correct-password');
      final data = jsonDecode(envelope) as Map<String, dynamic>;
      final bytes = base64Decode(data['data'] as String);
      bytes[0] ^= 0xff;
      data['data'] = base64Encode(bytes);
      expect(() => BackupCrypto.decrypt(jsonEncode(data), 'correct-password'),
          throwsFormatException);
    });
    test('النسخة القديمة غير المشفرة لا تُعد مشفرة', () {
      expect(BackupCrypto.isEncrypted(plain), isFalse);
      expect(BackupCrypto.isEncrypted('not json'), isFalse);
    });
    test('كل تشفير بملح وnonce مختلفين', () {
      final a = jsonDecode(BackupCrypto.encrypt(plain, 'pw123456'))
          as Map<String, dynamic>;
      final b = jsonDecode(BackupCrypto.encrypt(plain, 'pw123456'))
          as Map<String, dynamic>;
      expect(a['salt'], isNot(b['salt']));
      expect(a['nonce'], isNot(b['nonce']));
      expect(a['cipher'], 'AES-256-GCM');
    });
  });

  group('تدوير النسخ الاحتياطية', () {
    final names = [
      'mangahub-backup-20261217-1200.json',
      'mangahub-backup-20261216-1200.json',
      'mangahub-backup-20261215-1200-encrypted.json',
      'mangahub-backup-20261214-1200.json',
      'ملف-المستخدم.json',
    ];
    test('حذف الأقدم فوق العدد المحتفظ به فقط', () {
      final sorted = sortBackupsNewestFirst(names);
      expect(backupsToDelete(sorted, 2), [
        'mangahub-backup-20261215-1200-encrypted.json',
        'mangahub-backup-20261214-1200.json',
      ]);
    });
    test('بلا حد لا حذف، وملفات المستخدم لا تُمس', () {
      final sorted = sortBackupsNewestFirst(names);
      expect(backupsToDelete(sorted, 0), isEmpty);
      expect(sorted.contains('ملف-المستخدم.json'), isFalse);
      expect(backupsToDelete(sorted, 10), isEmpty);
    });
  });

  group('سقوف حجم الشبكة', () {
    test('السقف حسب النوع والامتداد', () {
      RequestOptions opts(String url, ResponseType type) =>
          RequestOptions(path: url, responseType: type);
      expect(NetworkCaps.capFor(opts('https://x.test/page', ResponseType.plain)),
          NetworkCaps.textBytes);
      expect(
          NetworkCaps.capFor(opts('https://x.test/img.jpg', ResponseType.bytes)),
          NetworkCaps.imageBytes);
      expect(
          NetworkCaps.capFor(
              opts('https://x.test/MangaHub.apk', ResponseType.stream)),
          NetworkCaps.updateBytes);
      expect(
          NetworkCaps.capFor(
              opts('https://x.test/update.json', ResponseType.plain)),
          NetworkCaps.manifestBytes);
    });
    test('يُقطع البث فور تجاوز السقف', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://x.test'))
        ..httpClientAdapter = CappedHttpClientAdapter(_ChunkAdapter([
          Uint8List(600 * 1024),
          Uint8List(600 * 1024),
        ]));
      await expectLater(
        dio.get<List<int>>('/img.jpg',
            options: Options(
                responseType: ResponseType.bytes,
                extra: {'maxBytes': 1024 * 1024})),
        throwsA(anything),
      );
    });
    test('استجابة ضمن السقف تمر', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://x.test'))
        ..httpClientAdapter =
            CappedHttpClientAdapter(_ChunkAdapter([Uint8List(100)]));
      final res = await dio.get<List<int>>('/img.jpg',
          options: Options(responseType: ResponseType.bytes));
      expect(res.data!.length, 100);
    });
    test('content-length معلن فوق السقف يُرفض فورًا', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://x.test'))
        ..httpClientAdapter = CappedHttpClientAdapter(_ChunkAdapter(
            [Uint8List(10)],
            headers: {
              'content-length': ['999999999']
            }));
      await expectLater(
        dio.get<String>('/page',
            options: Options(responseType: ResponseType.plain)),
        throwsA(isA<DioException>()),
      );
    });
  });

  group('بثّ CBZ', () {
    test('كتابة متدفقة وقراءة كسولة صفحة صفحة', () async {
      final dir = await Directory.systemTemp.createTemp('cbz-test-');
      addTearDown(() => dir.delete(recursive: true));
      final writer = await CbzWriter.create(dir);
      for (var i = 0; i < 5; i++) {
        await writer.addPage(Uint8List.fromList(List.filled(1000, i)));
      }
      final out = File('${dir.path}/chapter.cbz');
      await writer.finish(out);
      expect(await out.length(), greaterThan(0));
      final pages = FileCbzPages.open(out,
          isImage: LocalImport.isImage, compare: LocalImport.naturalCompare);
      expect(pages.length, 5);
      expect(pages.pageAt(3).every((b) => b == 3), isTrue);
      expect(pages.pageAt(0).length, 1000);
      pages.close();
    });
    test('أرشيف تالف يُرفض برسالة صريحة', () async {
      final dir = await Directory.systemTemp.createTemp('cbz-test-');
      addTearDown(() => dir.delete(recursive: true));
      final bad = File('${dir.path}/bad.cbz')
        ..writeAsBytesSync([1, 2, 3, 4, 5]);
      expect(
          () => FileCbzPages.open(bad,
              isImage: LocalImport.isImage,
              compare: LocalImport.naturalCompare),
          throwsFormatException);
    });
  });

  group('بحث متشابه بعنوان مختصر', () {
    test('حذف الأقواس والعنوان الفرعي والموسم', () {
      expect(
          shortenTitleForSearch(
              'Solo Leveling: Ragnarok (Season 2) [Official]'),
          'Solo Leveling');
      expect(shortenTitleForSearch('The Beginning After the End'),
          'Beginning After End');
    });
    test('عنوان قصير يبقى كما هو', () {
      expect(shortenTitleForSearch('ون بيس'), 'ون بيس');
    });
    test('أول أربع كلمات ذات معنى', () {
      expect(
          shortenTitleForSearch(
              'Reincarnated as the Seventh Prince So I Can Take My Time'),
          'Reincarnated Seventh Prince So');
    });
  });

  group('موضع الويبتون الدقيق', () {
    test('صفحة وإزاحة داخلها من الأبعاد', () {
      final pos = positionFromExtents(
        tops: {0: 0, 1: 1000, 2: 2500},
        heights: {0: 1000, 1: 1500, 2: 1000},
        scrollOffset: 1750,
      );
      expect(pos!.page, 1);
      expect(pos.offsetInPage, closeTo(0.5, 0.001));
    });
    test('مقدار تصحيح الاستعادة', () {
      expect(
          restoreDelta(
              pageTopOnScreen: -300, pageHeight: 1000, offsetInPage: 0.5),
          200);
      expect(
          restoreDelta(
              pageTopOnScreen: 0, pageHeight: 1000, offsetInPage: 0),
          0);
    });
    test('بلا صفحات مبنية لا موضع', () {
      expect(
          positionFromExtents(tops: {}, heights: {}, scrollOffset: 0),
          isNull);
    });
  });

  group('PIN من 4 إلى 8', () {
    test('صيغة صالحة وغير صالحة', () {
      expect(AppLockService.isValidPinFormat('1234'), isTrue);
      expect(AppLockService.isValidPinFormat('12345678'), isTrue);
      expect(AppLockService.isValidPinFormat('123'), isFalse);
      expect(AppLockService.isValidPinFormat('123456789'), isFalse);
      expect(AppLockService.isValidPinFormat('12a4'), isFalse);
    });
    test('PIN قديم 4 أرقام يبقى صالحًا وطوله معروف', () async {
      SharedPreferences.setMockInitialValues({});
      await AppLockService.setPin('1234');
      expect(await AppLockService.verifyPin('1234'), isTrue);
      expect(await AppLockService.pinLength(), 4);
    });
    test('PIN أطول يُحفظ طوله ويتحقق', () async {
      SharedPreferences.setMockInitialValues({});
      await AppLockService.setPin('123456');
      expect(await AppLockService.pinLength(), 6);
      expect(await AppLockService.verifyPin('123456'), isTrue);
      expect(await AppLockService.verifyPin('1234'), isFalse);
    });
  });

  group('إعدادات ومانيفست الخصوصية', () {
    test('افتراضيات: حماية شاشة مطفية واحتفاظ بخمس نسخ', () {
      const s = AppSettings();
      expect(s.secureScreen, isFalse);
      expect(s.backupKeepCount, 5);
    });
    test('allowBackup مطفي وcleartext مطفي في المانيفست', () {
      final manifest =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest.contains('android:allowBackup="false"'), isTrue);
      expect(manifest.contains('android:usesCleartextTraffic="false"'),
          isTrue);
      expect(manifest.contains('network_security_config'), isTrue);
      expect(manifest.contains('data_extraction_rules'), isTrue);
      final config = File(
              'android/app/src/main/res/xml/network_security_config.xml')
          .readAsStringSync();
      expect(config.contains('cleartextTrafficPermitted="false"'), isTrue);
      expect(config.contains('domain-config'), isFalse);
    });
    test('كل مصادر JSON تعمل بـ HTTPS', () {
      final text = File('sources/mangahub-sources.json').readAsStringSync();
      expect(text.contains('http://'), isFalse);
    });
  });
}
