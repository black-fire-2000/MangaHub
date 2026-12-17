import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/settings.dart';
import 'db.dart';

/// جسر النظام الأصلي (أندرويد): إشعارات، واي فاي، بطارية، سطوع،
/// إبقاء الشاشة، منتقي ملفات/مجلدات، مشاركة.
class SystemBridge {
  static const _ch = MethodChannel('mangahub/system');

  static Future<bool> notify(String title, String body) async {
    try {
      return await _ch.invokeMethod<bool>(
              'notify', {'title': title, 'body': body}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// إلغاء أي إشعار قائم من نوع «تنبيه مصادر مانجا هاب» أرسلته
  /// نسخة أقدم — أُلغي هذا الإشعار نهائيًا في v1.3.6، ولا يمس
  /// إشعارات الفصول الجديدة.
  static Future<void> cancelSourceAlerts() async {
    try {
      await _ch.invokeMethod('cancelSourceAlerts');
    } catch (_) {}
  }

  /// كوكيز WebView الأصلية لرابط (تشمل HttpOnly مثل cf_clearance).
  static Future<String> cookiesForUrl(String url) async {
    try {
      return await _ch.invokeMethod<String>(
              'cookiesForUrl', {'url': url}) ??
          '';
    } catch (_) {
      return '';
    }
  }

  static Future<bool> isWifi() async {
    try {
      return await _ch.invokeMethod<bool>('isWifi') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<int> batteryLevel() async {
    try {
      return await _ch.invokeMethod<int>('batteryLevel') ?? -1;
    } catch (_) {
      return -1;
    }
  }

  /// value من 0..1، و-1 لاستعادة سطوع النظام.
  static Future<void> setBrightness(double value) async {
    try {
      await _ch.invokeMethod('setBrightness', {'value': value});
    } catch (_) {}
  }

  static Future<void> keepScreenOn(bool on) async {
    try {
      await _ch.invokeMethod('keepScreenOn', {'on': on});
    } catch (_) {}
  }

  static Future<void> playTone() async {
    try {
      await _ch.invokeMethod('playTone');
    } catch (_) {}
  }

  static Future<void> shareText(String text, {String? subject}) async {
    try {
      await _ch.invokeMethod('shareText', {'text': text, 'subject': subject});
    } catch (_) {}
  }

  /// اختيار ملف نسخة احتياطية؛ يرجع محتواه نصيًا أو null عند الإلغاء.
  static Future<String?> pickTextFile() async {
    try {
      final b64 = await _ch.invokeMethod<String>('pickFile');
      if (b64 == null) return null;
      return utf8.decode(base64Decode(b64));
    } catch (_) {
      return null;
    }
  }

  /// اختيار ملف ثنائي (نسخ Kotatsu/Mihon)؛ يرجع بايتاته أو null.
  static Future<Uint8List?> pickBinaryFile() async {
    try {
      final b64 = await _ch.invokeMethod<String>('pickFile');
      if (b64 == null) return null;
      return base64Decode(b64);
    } catch (_) {
      return null;
    }
  }

  /// تحديث ويدجت «أكمل القراءة» على الشاشة الرئيسية.
  static Future<void> updateContinueWidget() async {
    try {
      await _ch.invokeMethod('updateWidget');
    } catch (_) {}
  }

  /// هدف فتح من الويدجت (مفتاح العمل + رابط الفصل) مرة واحدة.
  static Future<Map<String, String>?> widgetTarget() async {
    try {
      final raw = await _ch.invokeMethod<Map>('widgetTarget');
      if (raw == null) return null;
      return raw.map((k, v) => MapEntry(k.toString(), v.toString()));
    } catch (_) {
      return null;
    }
  }

  /// حفظ ملف عبر منتقي النظام؛ true عند النجاح.
  static Future<bool> createTextFile(String name, String content) async {
    try {
      return await _ch.invokeMethod<bool>('createFile', {
            'name': name,
            'base64': base64Encode(utf8.encode(content)),
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// حفظ ملف ثنائي عبر منتقي النظام (PDF/CBZ).
  static Future<bool> createBinaryFile(
      String name, Uint8List bytes, String mime) async {
    try {
      return await _ch.invokeMethod<bool>('createFile', {
            'name': name,
            'base64': base64Encode(bytes),
            'mime': mime,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// تبديل أيقونة التطبيق على الشاشة الرئيسية.
  static Future<bool> setAppIcon(int index) async {
    try {
      return await _ch.invokeMethod<bool>('setAppIcon', {'index': index}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// اختيار مجلد؛ يرجع URI الشجرة أو null.
  static Future<String?> pickFolder() async {
    try {
      return await _ch.invokeMethod<String>('pickFolder');
    } catch (_) {
      return null;
    }
  }

  static Future<bool> writeToFolder(
      String treeUri, String name, String content) async {
    try {
      return await _ch.invokeMethod<bool>('writeToFolder', {
            'treeUri': treeUri,
            'name': name,
            'base64': base64Encode(utf8.encode(content)),
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// ملفات مجلد النسخ: قائمة {name, uri}.
  static Future<List<Map<String, String>>> listFolderFiles(
      String treeUri) async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>(
          'listFolderFiles', {'treeUri': treeUri});
      return (raw ?? [])
          .map((e) => Map<String, String>.from(
              (e as Map).map((k, v) => MapEntry(k.toString(), v.toString()))))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<String?> readUriText(String uri) async {
    try {
      final b64 =
          await _ch.invokeMethod<String>('readUri', {'uri': uri});
      if (b64 == null) return null;
      return utf8.decode(base64Decode(b64));
    } catch (_) {
      return null;
    }
  }

  /// اختيار ملفات متعددة؛ كل عنصر {name, bytes}.
  static Future<List<(String, Uint8List)>> pickFiles() async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>('pickFiles');
      return (raw ?? []).map((e) {
        final m = Map<String, String>.from(
            (e as Map).map((k, v) => MapEntry(k.toString(), v.toString())));
        return (m['name'] ?? 'archive.cbz',
            base64Decode(m['base64'] ?? ''));
      }).toList();
    } catch (_) {
      return [];
    }
  }

  /// شجرة مجلد كاملة من منتقي النظام.
  static Future<List<Map<String, String>>> listTree(String treeUri) async {
    try {
      final raw = await _ch
          .invokeMethod<List<dynamic>>('listTree', {'treeUri': treeUri});
      return (raw ?? [])
          .map((e) => Map<String, String>.from(
              (e as Map).map((k, v) => MapEntry(k.toString(), v.toString()))))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<Uint8List?> readUriBytes(String uri) async {
    try {
      final b64 = await _ch.invokeMethod<String>('readUri', {'uri': uri});
      return b64 == null ? null : base64Decode(b64);
    } catch (_) {
      return null;
    }
  }

  static Future<bool> openUrl(String url) async {
    try {
      return await _ch.invokeMethod<bool>('openUrl', {'url': url}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> createShortcut(String key, String title) async {
    try {
      return await _ch.invokeMethod<bool>(
              'createShortcut', {'key': key, 'title': title}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// كتابة ملف في مجلد التنزيلات العام Downloads/MangaHub/subdir.
  /// يرجع URI المحتوى أو null.
  static Future<String?> writePublicDownload(
      String subdir, String name, Uint8List bytes,
      {String mime = 'application/x-cbz'}) async {
    try {
      return await _ch.invokeMethod<String>('writePublicDownload', {
        'subdir': subdir, 'name': name, 'base64': base64Encode(bytes),
        'mime': mime,
      });
    } catch (_) {
      return null;
    }
  }

  /// بصمة/وجه متاحة ومسجلة على الجهاز؟
  static Future<bool> biometricAvailable() async {
    try {
      return await _ch.invokeMethod<bool>('biometricAvailable') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// مطالبة بصمة النظام؛ true عند النجاح فقط.
  static Future<bool> authenticateBiometric(String title) async {
    try {
      return await _ch.invokeMethod<bool>(
              'authenticateBiometric', {'title': title}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// حذف ملف منزّل (content:// أو مسار عادي).
  static Future<bool> deleteUri(String uri) async {
    try {
      if (!uri.startsWith('content://')) {
        final f = File(uri);
        if (await f.exists()) await f.delete();
        return true;
      }
      return await _ch.invokeMethod<bool>('deleteUri', {'uri': uri}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// نسخ احتياطية في Downloads/MangaHub: قائمة {name, uri} الأحدث أولًا.
  static Future<List<Map<String, String>>> listPublicBackups() async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>('listPublicBackups');
      return (raw ?? [])
          .map((e) => Map<String, String>.from(
              (e as Map).map((k, v) => MapEntry(k.toString(), v.toString()))))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// كتابة ملف داخل مجلد اختاره المستخدم (SAF) مع مجلد فرعي للعمل.
  static Future<String?> writeToChosenFolder(String treeUri, String subdir,
      String name, Uint8List bytes) async {
    try {
      return await _ch.invokeMethod<String>('writeToChosenFolder', {
        'treeUri': treeUri, 'subdir': subdir, 'name': name,
        'base64': base64Encode(bytes),
      });
    } catch (_) {
      return null;
    }
  }

  /// FLAG_SECURE: منع لقطات الشاشة وتسجيلها (اختياري، مطفي افتراضيًا).
  static Future<void> setSecureScreen(bool on) async {
    try {
      await _ch.invokeMethod('setSecureScreen', {'on': on});
    } catch (_) {}
  }

  /// نسخ ملف content:// إلى مسار محلي بثًّا (دون تحميله في الذاكرة).
  static Future<bool> copyUriToFile(String uri, String destPath) async {
    try {
      return await _ch.invokeMethod<bool>(
              'copyUriToFile', {'uri': uri, 'destPath': destPath}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// اختيار ملفات أرشيف ونسخها بثًّا إلى ملفات مؤقتة؛
  /// كل عنصر (الاسم، المسار المحلي) — لا بايتات في الذاكرة.
  static Future<List<(String, String)>> pickArchiveFiles() async {
    try {
      final raw =
          await _ch.invokeMethod<List<dynamic>>('pickArchiveFiles');
      return (raw ?? []).map((e) {
        final m = Map<String, String>.from(
            (e as Map).map((k, v) => MapEntry(k.toString(), v.toString())));
        return (m['name'] ?? 'archive.cbz', m['path'] ?? '');
      }).where((e) => e.$2.isNotEmpty).toList();
    } catch (_) {
      return [];
    }
  }

  /// حفظ ملف محلي عبر منتقي النظام بثًّا (تصدير CBZ/PDF).
  static Future<bool> createFileFromPath(
      String name, String sourcePath, String mime) async {
    try {
      return await _ch.invokeMethod<bool>('createFileFromPath', {
            'name': name,
            'sourcePath': sourcePath,
            'mime': mime,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// نسخ ملف محلي إلى Downloads/MangaHub/subdir بثًّا.
  static Future<String?> writePublicDownloadFromFile(
      String subdir, String name, String sourcePath,
      {String mime = 'application/x-cbz'}) async {
    try {
      return await _ch.invokeMethod<String>('writePublicDownloadFromFile', {
        'subdir': subdir, 'name': name, 'sourcePath': sourcePath,
        'mime': mime,
      });
    } catch (_) {
      return null;
    }
  }

  /// نسخ ملف محلي إلى مجلد SAF اختاره المستخدم بثًّا.
  static Future<String?> writeToChosenFolderFromFile(String treeUri,
      String subdir, String name, String sourcePath) async {
    try {
      return await _ch.invokeMethod<String>('writeToChosenFolderFromFile', {
        'treeUri': treeUri, 'subdir': subdir, 'name': name,
        'sourcePath': sourcePath,
      });
    } catch (_) {
      return null;
    }
  }

  /// مساحة الجهاز: [المتوفرة، الكلية] بالبايت.
  static Future<List<int>> storageSpace() async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>('storageSpace');
      if (raw != null && raw.length == 2) {
        return raw.map((e) => (e as num).toInt()).toList();
      }
    } catch (_) {}
    return [0, 0];
  }
}

/// سجل أخطاء محلي يُشارك عند الإبلاغ عن مشكلة.
class ErrorLog {
  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File(p.join(dir.path, 'error_log.txt'));
  }

  static Future<void> log(String message) async {
    try {
      final f = await _file();
      final line =
          '${DateTime.now().toIso8601String()}  $message\n';
      await f.writeAsString(line, mode: FileMode.append, flush: false);
      // قص السجل عند تجاوز ~200KB.
      if (await f.length() > 200 * 1024) {
        final text = await f.readAsString();
        await f.writeAsString(text.substring(text.length - 100 * 1024));
      }
    } catch (_) {}
  }

  static Future<String> read() async {
    try {
      final f = await _file();
      if (!await f.exists()) return '';
      return await f.readAsString();
    } catch (_) {
      return '';
    }
  }
}

/// مجلدات التخزين وحساب الأحجام الحقيقية.
class StorageService {
  /// قاعدة التنزيلات حسب اختيار المستخدم.
  static Future<Directory> downloadsBase(int location) async {
    Directory base;
    if (location == 1) {
      base = await getApplicationDocumentsDirectory();
    } else {
      try {
        base = await getExternalStorageDirectory() ??
            await getApplicationDocumentsDirectory();
      } catch (_) {
        base = await getApplicationDocumentsDirectory();
      }
    }
    final dir = Directory(p.join(base.path, 'MangaHub'));
    await dir.create(recursive: true);
    return dir;
  }

  static Future<int> dirSize(Directory dir) async {
    var total = 0;
    try {
      if (!await dir.exists()) return 0;
      await for (final e in dir.list(recursive: true, followLinks: false)) {
        if (e is File) {
          try {
            total += await e.length();
          } catch (_) {}
        }
      }
    } catch (_) {}
    return total;
  }

  /// حجم بيانات التطبيق الداخلية (قاعدة البيانات والملفات) لشريط التخزين.
  static Future<int> appDataSize() async {
    var total = 0;
    try {
      total += await dirSize(await getApplicationSupportDirectory());
    } catch (_) {}
    try {
      final docs = await getApplicationDocumentsDirectory();
      // مجلد التنزيلات الداخلي يُحسب ضمن «التنزيلات» لا هنا.
      await for (final e in docs.list(followLinks: false)) {
        if (e is File) {
          try {
            total += await e.length();
          } catch (_) {}
        } else if (e is Directory && !e.path.endsWith('MangaHub')) {
          total += await dirSize(e);
        }
      }
    } catch (_) {}
    return total;
  }

  /// مجلد ذاكرة الصور المؤقتة (flutter_cache_manager).
  static Future<Directory> cacheDir() async {
    final tmp = await getTemporaryDirectory();
    return Directory(p.join(tmp.path, 'libCachedImageData'));
  }

  static String formatBytes(int bytes, bool ar) {
    if (bytes < 1024) return ar ? '$bytes بايت' : '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
}

/// نسخة احتياطية محلية: مكتبة + تقدم + فئات + إعدادات (JSON).
class BackupService {
  static Future<String> exportJson(AppDb db, AppSettings settings,
      {String? sourcesJson}) async {
    final manga = await db.select(db.mangaRows).get();
    final chapters = await db.select(db.chapterRows).get();
    final history = await db.select(db.historyRows).get();
    final cats = await db.select(db.categoryRows).get();
    final links = await db.select(db.categoryMangaRows).get();
    final readingDays = await db.select(db.readingDayRows).get();
    final playlists = await db.select(db.playlistRows).get();
    final playlistItems = await db.select(db.playlistItemRows).get();
    final data = {
      'app': 'mangahub',
      'backupVersion': 2,
      if (sourcesJson != null && sourcesJson.isNotEmpty)
        'sourcesJson': sourcesJson,
      'createdAt': DateTime.now().toIso8601String(),
      'settings': settings.toBackupJson(),
      'manga': [
        for (final m in manga)
          {
            'key': m.key, 'sourceId': m.sourceId, 'url': m.url,
            'title': m.title, 'coverUrl': m.coverUrl,
            'favourite': m.favourite,
            'totalReadingSeconds': m.totalReadingSeconds,
            'addedAt': m.addedAt,
            'hidden': m.hidden,
            'genres': m.genres,
            'personalRating': m.personalRating,
            'personalReview': m.personalReview,
            'lastKnownChapterAt': m.lastKnownChapterAt,
          }
      ],
      'chapters': [
        for (final c in chapters)
          {
            'mangaKey': c.mangaKey, 'url': c.url, 'title': c.title,
            'number': c.number, 'read': c.read, 'lastPage': c.lastPage,
            'lastPageOffset': c.lastPageOffset,
            'totalPages': c.totalPages, 'readAt': c.readAt,
            // مسار التنزيل يعود مع الاستعادة على نفس الجهاز؛ على
            // جهاز جديد الملف غير موجود فيُعامل كغير منزّل عند الفتح.
            'downloadPath': c.downloadPath,
          }
      ],
      'history': [
        for (final h in history)
          {
            'mangaKey': h.mangaKey, 'chapterUrl': h.chapterUrl,
            'chapterTitle': h.chapterTitle,
            'chapterNumber': h.chapterNumber, 'lastPage': h.lastPage,
            'lastPageOffset': h.lastPageOffset,
            'totalPages': h.totalPages, 'lastReadAt': h.lastReadAt,
          }
      ],
      'categories': [
        for (final c in cats) {'id': c.id, 'name': c.name}
      ],
      'categoryLinks': [
        for (final l in links)
          {'categoryId': l.categoryId, 'mangaKey': l.mangaKey}
      ],
      'playlists': [
        for (final pl in playlists)
          {
            'id': pl.id, 'name': pl.name, 'createdAt': pl.createdAt,
            'items': [
              for (final it
                  in playlistItems.where((e) => e.playlistId == pl.id))
                {
                  'mangaKey': it.mangaKey, 'sourceId': it.sourceId,
                  'url': it.url, 'title': it.title,
                  'coverUrl': it.coverUrl, 'position': it.position,
                }
            ],
          }
      ],
      'readingDays': [
        for (final d in readingDays)
          {'day': d.day, 'seconds': d.seconds, 'chaptersRead': d.chaptersRead}
      ],
    };
    return const JsonEncoder.withIndent('  ').convert(data);
  }

  /// استعادة: تستبدل بيانات المكتبة والإعدادات بما في النسخة.
  /// ترجع (عدد الأعمال، JSON المصادر إن وُجد)، وترمي عند ملف غير صالح.
  static Future<(int, String?)> importJson(
      AppDb db, SettingsNotifier notifier, String text) async {
    final data = jsonDecode(text);
    if (data is! Map || data['app'] != 'mangahub') {
      throw const FormatException('not a MangaHub backup');
    }
    final manga = (data['manga'] as List?) ?? [];
    await db.transaction(() async {
      await db.delete(db.categoryMangaRows).go();
      await db.delete(db.categoryRows).go();
      await db.delete(db.historyRows).go();
      await db.delete(db.chapterRows).go();
      await db.delete(db.mangaRows).go();
      await db.delete(db.readingDayRows).go();
      await db.delete(db.playlistItemRows).go();
      await db.delete(db.playlistRows).go();
      for (final m in manga) {
        final j = Map<String, dynamic>.from(m as Map);
        await db.into(db.mangaRows).insert(MangaRowsCompanion.insert(
              key: j['key'] as String,
              sourceId: j['sourceId'] as String,
              url: j['url'] as String,
              title: j['title'] as String,
              coverUrl: Value(j['coverUrl'] as String?),
              favourite: Value(j['favourite'] as bool? ?? false),
              totalReadingSeconds:
                  Value((j['totalReadingSeconds'] as num?)?.toInt() ?? 0),
              addedAt: Value((j['addedAt'] as num?)?.toInt() ?? 0),
              hidden: Value(j['hidden'] as bool? ?? false),
              genres: Value(j['genres'] as String? ?? ''),
              personalRating:
                  Value((j['personalRating'] as num?)?.toDouble() ?? 0),
              personalReview: Value(j['personalReview'] as String? ?? ''),
              lastKnownChapterAt:
                  Value((j['lastKnownChapterAt'] as num?)?.toInt() ?? 0),
            ));
      }
      for (final c in (data['chapters'] as List?) ?? []) {
        final j = Map<String, dynamic>.from(c as Map);
        await db.into(db.chapterRows).insert(ChapterRowsCompanion.insert(
              mangaKey: j['mangaKey'] as String,
              url: j['url'] as String,
              title: j['title'] as String,
              number: Value((j['number'] as num?)?.toDouble() ?? 0),
              read: Value(j['read'] as bool? ?? false),
              lastPage: Value((j['lastPage'] as num?)?.toInt() ?? 0),
              totalPages: Value((j['totalPages'] as num?)?.toInt() ?? 0),
              lastPageOffset: Value(
                  ((j['lastPageOffset'] as num?)?.toDouble() ?? 0)
                      .clamp(0.0, 1.0)),
              readAt: Value((j['readAt'] as num?)?.toInt() ?? 0),
              downloadPath: Value(j['downloadPath'] as String?),
            ));
      }
      for (final d in (data['readingDays'] as List?) ?? []) {
        final j = Map<String, dynamic>.from(d as Map);
        await db.into(db.readingDayRows).insert(
            ReadingDayRowsCompanion.insert(
              day: j['day'] as String,
              seconds: Value((j['seconds'] as num?)?.toInt() ?? 0),
              chaptersRead:
                  Value((j['chaptersRead'] as num?)?.toInt() ?? 0),
            ));
      }
      for (final h in (data['history'] as List?) ?? []) {
        final j = Map<String, dynamic>.from(h as Map);
        await db.into(db.historyRows).insert(HistoryRowsCompanion.insert(
              mangaKey: j['mangaKey'] as String,
              chapterUrl: j['chapterUrl'] as String,
              chapterTitle: Value(j['chapterTitle'] as String? ?? ''),
              chapterNumber:
                  Value((j['chapterNumber'] as num?)?.toDouble() ?? 0),
              lastPage: Value((j['lastPage'] as num?)?.toInt() ?? 0),
              totalPages: Value((j['totalPages'] as num?)?.toInt() ?? 0),
              lastPageOffset: Value(
                  ((j['lastPageOffset'] as num?)?.toDouble() ?? 0)
                      .clamp(0.0, 1.0)),
              lastReadAt: (j['lastReadAt'] as num?)?.toInt() ?? 0,
            ));
      }
      final catIdMap = <int, int>{};
      for (final c in (data['categories'] as List?) ?? []) {
        final j = Map<String, dynamic>.from(c as Map);
        final newId = await db.into(db.categoryRows).insert(
            CategoryRowsCompanion.insert(name: j['name'] as String));
        catIdMap[(j['id'] as num).toInt()] = newId;
      }
      for (final l in (data['categoryLinks'] as List?) ?? []) {
        final j = Map<String, dynamic>.from(l as Map);
        final newId = catIdMap[(j['categoryId'] as num).toInt()];
        if (newId == null) continue;
        await db.into(db.categoryMangaRows).insert(
            CategoryMangaRowsCompanion.insert(
                categoryId: newId, mangaKey: j['mangaKey'] as String));
      }
      for (final pl in (data['playlists'] as List?) ?? []) {
        final j = Map<String, dynamic>.from(pl as Map);
        final newId = await db.into(db.playlistRows).insert(
            PlaylistRowsCompanion.insert(
                name: j['name'] as String? ?? 'قائمة',
                createdAt:
                    Value((j['createdAt'] as num?)?.toInt() ?? 0)));
        for (final it in (j['items'] as List?) ?? []) {
          final ij = Map<String, dynamic>.from(it as Map);
          await db.into(db.playlistItemRows).insert(
              PlaylistItemRowsCompanion.insert(
            playlistId: newId,
            mangaKey: ij['mangaKey'] as String,
            sourceId: ij['sourceId'] as String,
            url: ij['url'] as String,
            title: ij['title'] as String,
            coverUrl: Value(ij['coverUrl'] as String?),
            position: Value((ij['position'] as num?)?.toInt() ?? 0),
          ));
        }
      }
    });
    final settingsJson = data['settings'];
    if (settingsJson is Map) {
      notifier.applyBackupJson(Map<String, dynamic>.from(settingsJson));
    }
    final sourcesJson = data['sourcesJson'];
    return (manga.length, sourcesJson is String ? sourcesJson : null);
  }
}

/// مستوى إنجازات القراءة من وقت القراءة والفصول المقروءة فعليًا.
Future<int> achievementLevel(AppDb db) async {
  final manga = await db.select(db.mangaRows).get();
  final seconds =
      manga.fold<int>(0, (a, m) => a + m.totalReadingSeconds);
  final chapters = await db.select(db.chapterRows).get();
  final read = chapters.where((c) => c.read).length;
  return 1 + (seconds ~/ 1800) + (read ~/ 10);
}
