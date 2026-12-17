import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import 'cbz_stream.dart';
import 'local_import.dart';
import 'services.dart';

/// تنزيل فصل كـ CBZ مع قص الصور الطويلة جدًا إلى شرائح
/// حتى لا تنهار الذاكرة عند القراءة دون اتصال.
class DownloadService {
  final Dio _dio;
  final int storageLocation;
  final String downloadFolderUri;
  final int quality; // جودة ضغط JPEG للصور المنزلة 10..100
  DownloadService(this._dio,
      {this.storageLocation = 0,
      this.downloadFolderUri = '',
      this.quality = 85});

  Future<Directory> _dir(String mangaTitle) async {
    final base = await StorageService.downloadsBase(storageLocation);
    final safe = mangaTitle.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    final dir = Directory(p.join(base.path, safe));
    await dir.create(recursive: true);
    return dir;
  }

  Future<String> downloadChapter({
    required String mangaTitle,
    required String chapterTitle,
    required double chapterNumber,
    required List<String> pageUrls,
    required Map<String, String> headers,
    void Function(double progress)? onProgress,
  }) async {
    String safe(String v, String fallback) {
      final s = v
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
          .replaceAll(RegExp(r'^\.+'), '')
          .trim();
      return s.isEmpty ? fallback : s;
    }

    final safeTitle = safe(mangaTitle, 'مانجا');
    final safeChapter = safe(chapterTitle, 'فصل');
    final numberLabel = chapterNumber % 1 == 0
        ? chapterNumber.toInt().toString().padLeft(4, '0')
        : chapterNumber.toString();
    final fileName = '$numberLabel - $safeChapter.cbz';
    // كتابة متدفقة (v1.3.2): كل صفحة تُكتب ملفًا مؤقتًا فور
    // وصولها ويُرمَّز الأرشيف بثًّا للقرص — لا فصل كامل في الذاكرة.
    final tempBase = await Directory.systemTemp.createTemp('mangahub-dl-');
    final writer = await CbzWriter.create(tempBase);
    var index = 0;
    try {
      for (var i = 0; i < pageUrls.length; i++) {
        final res = await _dio.get<List<int>>(pageUrls[i],
            options: Options(
                responseType: ResponseType.bytes, headers: headers));
        final bytes = Uint8List.fromList(res.data ?? []);
        if (bytes.isEmpty) continue;
        final slices = await compute(_sliceTallImage, (bytes, quality));
        for (final slice in slices) {
          index++;
          await writer.addPage(slice);
        }
        onProgress?.call((i + 1) / pageUrls.length);
      }
      if (index == 0) throw StateError('no pages downloaded');
      final tempCbz = File(p.join(tempBase.path, fileName));
      await writer.finish(tempCbz);
      // الافتراضي: Downloads/MangaHub العام؛ أو مجلد اختاره المستخدم.
      // النسخ بثًّا من الملف المؤقت، لا base64 في الذاكرة.
      if (downloadFolderUri.isNotEmpty) {
        final uri = await SystemBridge.writeToChosenFolderFromFile(
            downloadFolderUri, safeTitle, fileName, tempCbz.path);
        if (uri != null) return uri;
      } else {
        final uri = await SystemBridge.writePublicDownloadFromFile(
            safeTitle, fileName, tempCbz.path);
        if (uri != null) return uri;
      }
      // احتياطي أخير داخل التطبيق حتى لا يضيع التنزيل.
      final dir = await _dir(mangaTitle);
      final file = File(p.join(dir.path, fileName));
      await tempCbz.copy(file.path);
      return file.path;
    } finally {
      await writer.abort();
      try {
        await tempBase.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// فتح فصل CBZ منزّل بوصول كسول صفحةً صفحة (v1.3.2).
  /// ملف content:// يُنسخ بثًّا إلى ملف مؤقت أولًا.
  static Future<ChapterPages> openCbz(String path) async {
    File file;
    if (path.startsWith('content://')) {
      final tempDir =
          await Directory.systemTemp.createTemp('mangahub-cbz-');
      file = File(p.join(tempDir.path, 'chapter.cbz'));
      final ok = await SystemBridge.copyUriToFile(path, file.path);
      if (!ok || !await file.exists()) {
        throw const FormatException('ملف الفصل غير موجود');
      }
    } else {
      file = File(path);
      if (!await file.exists()) {
        throw const FormatException('ملف الفصل غير موجود');
      }
    }
    return FileCbzPages.open(file,
        isImage: LocalImport.isImage,
        compare: LocalImport.naturalCompare);
  }

  /// قراءة كل صفحات CBZ (للتصدير القديم فقط؛ القارئ يستخدم
  /// [openCbz] الكسول حتى لا يحمل الفصل كله في الذاكرة).
  static Future<List<Uint8List>> readCbz(String path) async {
    final pages = await openCbz(path);
    try {
      return [for (var i = 0; i < pages.length; i++) pages.pageAt(i)];
    } finally {
      pages.close();
    }
  }
}

/// قص صورة أطول من 3 أضعاف عرضها إلى شرائح ≤ 2400px ارتفاعًا.
List<Uint8List> _sliceTallImage((Uint8List, int) args) {
  final (bytes, quality) = args;
  // GIF متحرك لا يُفلطح إلى JPEG.
  if (bytes.length > 3 &&
      bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46) {
    return [bytes];
  }
  try {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return [bytes];
    const maxSlice = 2400;
    if (decoded.height <= maxSlice) {
      return [Uint8List.fromList(img.encodeJpg(decoded, quality: quality.clamp(10, 100)))];
    }
    final out = <Uint8List>[];
    for (var y = 0; y < decoded.height; y += maxSlice) {
      final h = (decoded.height - y).clamp(0, maxSlice);
      final slice = img.copyCrop(decoded, x: 0, y: y, width: decoded.width, height: h);
      out.add(Uint8List.fromList(img.encodeJpg(slice, quality: quality.clamp(10, 100))));
    }
    return out;
  } catch (_) {
    return [bytes];
  }
}
