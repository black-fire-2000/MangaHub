import 'dart:io';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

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
    final archive = Archive();
    var index = 0;
    for (var i = 0; i < pageUrls.length; i++) {
      final res = await _dio.get<List<int>>(pageUrls[i],
          options: Options(
              responseType: ResponseType.bytes, headers: headers));
      final bytes = Uint8List.fromList(res.data ?? []);
      if (bytes.isEmpty) continue;
      final slices = await compute(_sliceTallImage, (bytes, quality));
      for (final slice in slices) {
        index++;
        final name = '${index.toString().padLeft(4, '0')}.jpg';
        archive.addFile(ArchiveFile(name, slice.length, slice));
      }
      onProgress?.call((i + 1) / pageUrls.length);
    }
    if (index == 0) throw StateError('no pages downloaded');
    final zip = Uint8List.fromList(ZipEncoder().encode(archive));
    // الافتراضي: Downloads/MangaHub العام؛ أو مجلد اختاره المستخدم.
    if (downloadFolderUri.isNotEmpty) {
      final uri = await SystemBridge.writeToChosenFolder(
          downloadFolderUri, safeTitle, fileName, zip);
      if (uri != null) return uri;
    } else {
      final uri =
          await SystemBridge.writePublicDownload(safeTitle, fileName, zip);
      if (uri != null) return uri;
    }
    // احتياطي أخير داخل التطبيق حتى لا يضيع التنزيل.
    final dir = await _dir(mangaTitle);
    final file = File(p.join(dir.path, fileName));
    await file.writeAsBytes(zip, flush: true);
    return file.path;
  }

  /// قراءة صفحات CBZ منزّل (بايتات مرتبة).
  static Future<List<Uint8List>> readCbz(String path) async {
    final bytes = path.startsWith('content://')
        ? await SystemBridge.readUriBytes(path)
        : await File(path).readAsBytes();
    if (bytes == null) throw const FormatException('ملف الفصل غير موجود');
    final archive = ZipDecoder().decodeBytes(bytes);
    // حماية من أرشيفات مضخمة (zip bomb): حد لعدد الصفحات وحجمها.
    final imageFiles = archive.files
        .where((f) => f.isFile && LocalImport.isImage(f.name))
        .toList();
    final totalBytes =
        imageFiles.fold<int>(0, (a, f) => a + f.size);
    if (imageFiles.length > 2000 || totalBytes > 600 * 1024 * 1024) {
      throw const FormatException('ملف الفصل ضخم بشكل غير طبيعي');
    }
    final files = imageFiles
      ..sort((a, b) => LocalImport.naturalCompare(a.name, b.name));
    return files
        .map((f) => Uint8List.fromList(f.content as List<int>))
        .toList();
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
