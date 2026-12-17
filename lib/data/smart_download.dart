import 'package:dio/dio.dart';

import '../core/models.dart';
import '../core/settings.dart';
import '../sources/engine.dart';
import 'db.dart';
import 'downloads.dart';
import 'local_import.dart';
import 'services.dart';

/// التنزيل الذكي: على الواي فاي فقط، يُبقي الفصول التالية لموضع القراءة
/// منزّلة مسبقًا بعدد يختاره المستخدم، ويحذف المقروء إن فعّله.
/// إيقاف الميزة من الإعدادات يوقف أي تنزيل جديد فورًا.
class SmartDownload {
  static final Set<String> _running = {};

  /// يُستدعى من القارئ/صفحة العمل مع قائمة فصول العمل (تنازليًا).
  /// [currentIndex] موضع الفصل الحالي في القائمة التنازلية.
  static Future<void> maybePrefetch({
    required AppDb db,
    required SourceEngine engine,
    required Dio dio,
    required AppSettings Function() readSettings,
    required MangaItem item,
    required List<ChapterItem> chaptersDesc,
    required int currentIndex,
  }) async {
    final settings = readSettings();
    if (!settings.smartDownload || settings.batterySaver) return;
    if (item.sourceId == LocalImport.sourceId) return;
    if (_running.contains(item.key)) return;
    if (!await SystemBridge.isWifi()) return;
    _running.add(item.key);
    try {
      // الفصول التالية في القراءة هي الأقل فهرسًا في القائمة التنازلية.
      final ahead = settings.smartDownloadAhead.clamp(1, 20);
      var downloaded = 0;
      for (var i = currentIndex - 1;
          i >= 0 && downloaded < ahead;
          i--) {
        // إيقاف فوري: إطفاء الميزة يوقف الحلقة قبل الفصل التالي.
        if (!readSettings().smartDownload || readSettings().batterySaver) return;
        if (!await SystemBridge.isWifi()) return;
        final chapter = chaptersDesc[i];
        final existing = await db.chapterRow(item.key, chapter.url);
        if (existing?.downloadPath != null) {
          downloaded++;
          continue;
        }
        try {
          final pages = await engine.pages(item, chapter);
          final service = DownloadService(dio,
              storageLocation: settings.storageLocation,
              downloadFolderUri: settings.downloadFolderUri,
          quality: settings.downloadQuality);
          final path = await service.downloadChapter(
            mangaTitle: item.title,
            chapterTitle: chapter.title,
            chapterNumber: chapter.number,
            pageUrls: pages,
            headers: engine.imageHeaders(item.sourceId),
          );
          await db.upsertManga(
              key: item.key, sourceId: item.sourceId, url: item.url,
              title: item.title, coverUrl: item.coverUrl,
              genres: item.genres);
          await db.setDownloadPath(
              item.key, chapter.url, chapter.title, chapter.number, path);
          downloaded++;
        } catch (e) {
          ErrorLog.log('smart download ${item.title}: $e');
          return; // مصدر متعثر: لا إلحاح
        }
      }
    } finally {
      _running.remove(item.key);
    }
  }

  /// حذف ملفات الفصول المقروءة لتوفير المساحة (إن فعّله المستخدم).
  /// يرجع عدد الملفات المحذوفة.
  static Future<int> deleteReadDownloads(AppDb db) async {
    final all = await (db.select(db.chapterRows)
          ..where((t) => t.downloadPath.isNotNull()))
        .get();
    final rows = all.where((r) => r.read).toList();
    var deleted = 0;
    for (final row in rows) {
      final ok = await SystemBridge.deleteUri(row.downloadPath!);
      if (ok) {
        await db.setDownloadPath(
            row.mangaKey, row.url, row.title, row.number, null);
        deleted++;
      }
    }
    return deleted;
  }
}
