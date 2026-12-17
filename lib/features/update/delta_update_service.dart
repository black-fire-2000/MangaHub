import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/network_limits.dart';

/// One release entry from update.json (produced by scripts/release-delta.sh).
class UpdateManifest {
  const UpdateManifest({
    required this.versionName,
    required this.versionCode,
    required this.apkUrl,
    required this.apkSize,
    required this.apkSha256,
    this.patchFromVersionCode,
    this.patchFromSha256,
    this.patchUrl,
    this.patchSize,
    this.patchSha256,
    this.notesAr,
  });

  factory UpdateManifest.fromJson(Map<String, dynamic> json) {
    final rawPatch = json['patch'];
    final patch = rawPatch is Map
        ? Map<String, dynamic>.from(rawPatch)
        : null;
    String str(String k) => json[k]?.toString() ?? '';
    int num_(String k) => json[k] is num ? (json[k] as num).toInt() : 0;
    final manifest = UpdateManifest(
      versionName: str('versionName'),
      versionCode: num_('versionCode'),
      apkUrl: str('apkUrl'),
      apkSize: num_('apkSize'),
      apkSha256: str('apkSha256'),
      patchFromVersionCode:
          patch?['fromVersionCode'] is num
              ? (patch!['fromVersionCode'] as num).toInt()
              : null,
      patchFromSha256: patch?['fromApkSha256']?.toString(),
      patchUrl: patch?['url']?.toString(),
      patchSize: patch?['size'] is num
          ? (patch!['size'] as num).toInt()
          : null,
      patchSha256: patch?['sha256']?.toString(),
      notesAr: json['notesAr']?.toString(),
    );
    // روابط التحديث HTTPS فقط: بيان عبر HTTP قابل للعبث كاملًا.
    bool https(String? u) => u != null && u.startsWith('https://');
    if (manifest.versionCode <= 0 ||
        !https(manifest.apkUrl) ||
        manifest.apkSha256.isEmpty ||
        (manifest.patchUrl != null && !https(manifest.patchUrl))) {
      throw const FormatException('update.json غير صالح أو غير آمن');
    }
    return manifest;
  }

  final String versionName;
  final int versionCode;
  final String apkUrl;
  final int apkSize;
  final String apkSha256;
  final int? patchFromVersionCode;
  final String? patchFromSha256;
  final String? patchUrl;
  final int? patchSize;
  final String? patchSha256;
  final String? notesAr;

  bool get hasPatch => patchUrl != null && patchSha256 != null;
}

class InstalledInfo {
  const InstalledInfo({
    required this.versionName,
    required this.versionCode,
    required this.sha256,
    required this.splitApks,
  });

  final String versionName;
  final int versionCode;
  final String sha256;
  final int splitApks;
}

enum UpdatePlan { none, patch, full }

class UpdateCheck {
  const UpdateCheck(this.plan, this.manifest, this.installed);
  final UpdatePlan plan;
  final UpdateManifest? manifest;
  final InstalledInfo installed;
}

/// Delta self-update for direct/GitHub builds. Every failure path falls back
/// to the full APK; the system installer always asks the user to confirm.
/// قرار خطة التحديث — دالة نقية قابلة للاختبار: Patch فقط لو بصمة
/// المثبت ونسخته مطابقتان تمامًا، وإلا APK كامل.
UpdatePlan decideUpdatePlan(UpdateManifest manifest, InstalledInfo installed) {
  if (manifest.versionCode <= installed.versionCode) return UpdatePlan.none;
  final patchApplies =
      manifest.hasPatch &&
      installed.splitApks == 0 &&
      manifest.patchFromVersionCode == installed.versionCode &&
      manifest.patchFromSha256?.toLowerCase() ==
          installed.sha256.toLowerCase();
  return patchApplies ? UpdatePlan.patch : UpdatePlan.full;
}

class DeltaUpdateService {
  DeltaUpdateService({
    required this.manifestUrl,
    Dio? dio,
    MethodChannel? channel,
    Future<Directory> Function()? updateDirProvider,
  }) : _dio = dio ??
            // سقف حجم: بيان صغير، وAPK/Patch بحد أعلى صريح.
            cappedDio(BaseOptions(
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(minutes: 5),
            )),
       _channel =
           channel ?? const MethodChannel('com.ahmed.mangahub/delta_update'),
       // ignore: prefer_initializing_formals
       _updateDirProvider = updateDirProvider;

  /// رابط update.json — قابل للضبط من الإعدادات. الافتراضي GitHub
  /// Releases لمستودع black-fire-2000/MangaHub.
  final String manifestUrl;
  final Dio _dio;
  final MethodChannel _channel;
  final Future<Directory> Function()? _updateDirProvider;

  bool get hostingConfigured => !manifestUrl.contains('REPO-NAME');

  /// نسخة التوزيع المباشر فقط تحمل صلاحية التثبيت؛ نسخة Play تخفي الزر.
  Future<bool> isDirectBuild() async {
    try {
      return await _channel.invokeMethod<bool>('isDirectBuild') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<InstalledInfo> installedInfo() async {
    final map = await _channel.invokeMapMethod<String, dynamic>(
      'getInstalledInfo',
    );
    return InstalledInfo(
      versionName: map!['versionName'] as String,
      versionCode: (map['versionCode'] as num).toInt(),
      sha256: map['sha256'] as String,
      splitApks: (map['splitApks'] as num).toInt(),
    );
  }

  Future<UpdateCheck> check() async {
    if (!manifestUrl.startsWith('https://')) {
      throw StateError('رابط التحديث يجب أن يكون HTTPS');
    }
    if (!hostingConfigured) {
      throw StateError(
        'استضافة التحديث غير مربوطة بعد: ضع رابط update.json '
        'من إعدادات التحديث وسيعمل الفحص.',
      );
    }
    final installed = await installedInfo();
    final response = await _dio.get<String>(
      manifestUrl,
      options: Options(responseType: ResponseType.plain),
    );
    final manifest = UpdateManifest.fromJson(
      jsonDecode(response.data!) as Map<String, dynamic>,
    );
    return UpdateCheck(
      decideUpdatePlan(manifest, installed),
      manifest,
      installed,
    );
  }

  /// Downloads the patch, verifies it, reconstructs + verifies the new APK
  /// natively, and returns the rebuilt APK path. Throws on any failure so the
  /// caller can fall back to [downloadFullApk].
  Future<String> downloadPatchAndRebuild(
    UpdateManifest manifest, {
    void Function(double progress)? onProgress,
  }) async {
    final dir = await _updateDir();
    final patchFile = File(p.join(dir.path, 'update.patch'));
    await _download(manifest.patchUrl!, patchFile, onProgress);
    if (manifest.patchSize != null &&
        await patchFile.length() != manifest.patchSize) {
      throw StateError('patch size mismatch');
    }
    final patchOk = await _channel.invokeMethod<bool>('verifyFileSha256', {
      'path': patchFile.path,
      'expectedSha256': manifest.patchSha256,
    });
    if (patchOk != true) {
      throw StateError('patch sha256 mismatch');
    }
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'applyPatch',
      {'patchPath': patchFile.path, 'expectedApkSha256': manifest.apkSha256},
    );
    return result!['apkPath'] as String;
  }

  Future<String> downloadFullApk(
    UpdateManifest manifest, {
    void Function(double progress)? onProgress,
  }) async {
    final dir = await _updateDir();
    final apkFile = File(p.join(dir.path, 'rebuilt.apk'));
    await _download(manifest.apkUrl, apkFile, onProgress);
    if (manifest.apkSize > 0 &&
        await apkFile.length() != manifest.apkSize) {
      throw StateError('full APK size mismatch');
    }
    final ok = await _channel.invokeMethod<bool>('verifyFileSha256', {
      'path': apkFile.path,
      'expectedSha256': manifest.apkSha256,
    });
    if (ok != true) {
      throw StateError('full APK sha256 mismatch');
    }
    return apkFile.path;
  }

  Future<bool> canInstall() async =>
      await _channel.invokeMethod<bool>('canInstall') ?? false;

  Future<void> openInstallSettings() =>
      _channel.invokeMethod<void>('openInstallSettings');

  Future<void> install(String apkPath) =>
      _channel.invokeMethod<void>('installApk', {'path': apkPath});

  Future<Directory> _updateDir() async {
    if (_updateDirProvider != null) return _updateDirProvider();
    final cache = await getTemporaryDirectory();
    final dir = Directory(p.join(cache.path, 'delta-update'));
    await dir.create(recursive: true);
    return dir;
  }

  Future<void> _download(
    String url,
    File target,
    void Function(double progress)? onProgress,
  ) async {
    await _dio.download(
      url,
      target.path,
      onReceiveProgress: (received, total) {
        if (total > 0) onProgress?.call(received / total);
      },
    );
  }
}
