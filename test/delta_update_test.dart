import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangahub/core/settings.dart';
import 'package:mangahub/features/update/delta_update_service.dart';

UpdateManifest manifest({String fromSha = 'abc'}) => UpdateManifest(
  versionName: '1.4.0',
  versionCode: 7,
  apkUrl: 'https://example.test/MangaHub.apk',
  apkSize: 32000000,
  apkSha256: 'def',
  patchFromVersionCode: 6,
  patchFromSha256: fromSha,
  patchUrl: 'https://example.test/update.patch',
  patchSize: 2500000,
  patchSha256: 'patchsha',
);

InstalledInfo installed({String sha = 'abc', int splits = 0}) =>
    InstalledInfo(
      versionName: '1.3.0',
      versionCode: 6,
      sha256: sha,
      splitApks: splits,
    );

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);
  final ResponseBody Function(RequestOptions) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => handler(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('قرار خطة التحديث', () {
    test('بصمة مطابقة = Patch صغير', () {
      expect(decideUpdatePlan(manifest(), installed()), UpdatePlan.patch);
    });
    test('بصمة غير مطابقة = رجوع للكامل', () {
      expect(
        decideUpdatePlan(manifest(fromSha: 'zzz'), installed()),
        UpdatePlan.full,
      );
    });
    test('تثبيت مقسّم Split = كامل', () {
      expect(
        decideUpdatePlan(manifest(), installed(splits: 2)),
        UpdatePlan.full,
      );
    });
    test('نسخة ليست أحدث = لا تحديث', () {
      const old = UpdateManifest(
        versionName: '1.3.0',
        versionCode: 6,
        apkUrl: 'u',
        apkSize: 1,
        apkSha256: 'x',
      );
      expect(decideUpdatePlan(old, installed()), UpdatePlan.none);
    });
  });

  group('الاستضافة', () {
    test('رابط قالب محفوظ يُرحَّل للرسمي قبل أي فحص', () {
      expect(
        migrateUpdateManifestUrl(
          'https://github.com/black-fire-2000/REPO-NAME/releases/latest/download/update.json',
        ),
        kUpdateManifestUrl,
      );
    });

    test('فشل شبكة الفحص يرمي خطأ صريحًا', () async {
      final dio = Dio()
        ..httpClientAdapter = _FakeAdapter(
          (options) => throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          ),
        );
      const channel = MethodChannel('test/delta');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'getInstalledInfo') {
              return {
                'versionName': '1.3.0',
                'versionCode': 6,
                'sha256': 'abc',
                'splitApks': 0,
              };
            }
            return null;
          });
      final service = DeltaUpdateService(
        manifestUrl: 'https://example.test/update.json',
        dio: dio,
        channel: channel,
      );
      await expectLater(service.check(), throwsA(isA<DioException>()));
    });
  });

  group('Patch فاسد = فشل آمن يفعّل الرجوع للكامل', () {
    test('بصمة Patch غير مطابقة ترمي قبل التركيب', () async {
      final dir = await Directory.systemTemp.createTemp('delta-test');
      addTearDown(() => dir.delete(recursive: true));
      final dio = Dio()
        ..httpClientAdapter = _FakeAdapter(
          (_) => ResponseBody.fromBytes([1, 2, 3], 200),
        );
      const channel = MethodChannel('test/delta2');
      var applyCalled = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'verifyFileSha256') return false;
            if (call.method == 'applyPatch') applyCalled = true;
            return null;
          });
      final service = DeltaUpdateService(
        manifestUrl: 'https://example.test/update.json',
        dio: dio,
        channel: channel,
        updateDirProvider: () async => dir,
      );
      await expectLater(
        service.downloadPatchAndRebuild(manifest()),
        throwsA(isA<StateError>()),
      );
      expect(applyCalled, isFalse);
    });

    test('فحص ناجح من update.json حقيقي الشكل', () async {
      final body = jsonEncode({
        'versionName': '1.4.0',
        'versionCode': 7,
        'apkUrl': 'https://example.test/MangaHub.apk',
        'apkSize': 32000000,
        'apkSha256': 'def',
        'patch': {
          'fromVersionCode': 6,
          'fromApkSha256': 'abc',
          'url': 'https://example.test/update.patch',
          'size': 2500000,
          'sha256': 'patchsha',
        },
        'notesAr': '',
      });
      final dio = Dio()
        ..httpClientAdapter = _FakeAdapter(
          (_) => ResponseBody.fromString(body, 200),
        );
      const channel = MethodChannel('test/delta3');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'getInstalledInfo') {
              return {
                'versionName': '1.3.0',
                'versionCode': 6,
                'sha256': 'abc',
                'splitApks': 0,
              };
            }
            return null;
          });
      final service = DeltaUpdateService(
        manifestUrl: 'https://example.test/update.json',
        dio: dio,
        channel: channel,
      );
      final check = await service.check();
      expect(check.plan, UpdatePlan.patch);
      expect(check.manifest!.patchSize, 2500000);
    });
  });

  group('رابط التحديث المدمج (v1.3.3)', () {
    test('أي رابط قالب/قديم/فارغ يُرحَّل تلقائيًا للرسمي', () {
      for (final saved in <String?>[
        null,
        '',
        'https://github.com/REPO-NAME/MangaHub/releases/latest/download/update.json',
        'https://example.test/old/update.json',
      ]) {
        expect(migrateUpdateManifestUrl(saved), kUpdateManifestUrl);
      }
      expect(
        kUpdateManifestUrl,
        'https://github.com/black-fire-2000/MangaHub/releases/latest/download/update.json',
      );
    });

    test('الخدمة بلا وسيط تستخدم الرابط المدمج', () {
      expect(DeltaUpdateService().manifestUrl, kUpdateManifestUrl);
      expect(const AppSettings().updateManifestUrl, kUpdateManifestUrl);
    });
  });
}
