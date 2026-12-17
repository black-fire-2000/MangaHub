import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

/// بثّ فصول CBZ (v1.3.2): لا يُحمَّل الفصل كاملًا في الذاكرة.
/// القراءة كسولة صفحةً صفحة من ملف الأرشيف (فهرس مركزي فقط)،
/// والكتابة عبر ملفات مؤقتة لكل صفحة ثم ترميز متدفق للقرص،
/// فالذاكرة تحمل صفحة واحدة + ذاكرة صغيرة للصفحات الأخيرة.

/// صفحات فصل محلي بوصول كسول.
abstract class ChapterPages {
  int get length;
  Uint8List pageAt(int index);
  void close() {}
}

/// ذاكرة LRU صغيرة للصفحات المعروضة أخيرًا.
class _PageCache {
  final int capacity;
  final Map<int, Uint8List> _map = {};
  _PageCache(this.capacity);
  Uint8List get(int index, Uint8List Function() load) {
    final hit = _map.remove(index);
    if (hit != null) {
      _map[index] = hit;
      return hit;
    }
    final bytes = load();
    _map[index] = bytes;
    while (_map.length > capacity) {
      _map.remove(_map.keys.first);
    }
    return bytes;
  }

  void clear() => _map.clear();
}

/// فصل CBZ/ZIP على القرص: يُقرأ الفهرس فقط عند الفتح، وكل
/// صفحة تُفك ضغطها عند طلبها وحده.
class FileCbzPages extends ChapterPages {
  final List<ArchiveFile> _entries;
  final _PageCache _cache = _PageCache(6);
  FileCbzPages._(this._entries);

  /// فتح أرشيف من ملف دون تحميل محتواه. [isImage] يرشّح الصفحات
  /// و[compare] يرتّبها طبيعيًا. حدود zip-bomb كما كانت.
  factory FileCbzPages.open(
    File file, {
    required bool Function(String name) isImage,
    required int Function(String a, String b) compare,
    int maxPages = 2000,
    int maxTotalBytes = 600 * 1024 * 1024,
  }) {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeStream(InputFileStream(file.path));
    } catch (_) {
      throw const FormatException('ملف تالف أو ليس أرشيفًا صالحًا');
    }
    final entries = archive.files
        .where((f) =>
            f.isFile && isImage(f.name) && !p.basename(f.name).startsWith('.'))
        .toList()
      ..sort((a, b) => compare(a.name, b.name));
    if (entries.isEmpty) {
      throw const FormatException('لا صور داخل الملف');
    }
    final totalBytes = entries.fold<int>(0, (a, f) => a + f.size);
    if (entries.length > maxPages || totalBytes > maxTotalBytes) {
      throw const FormatException('ملف الفصل ضخم بشكل غير طبيعي');
    }
    return FileCbzPages._(entries);
  }

  @override
  int get length => _entries.length;

  @override
  Uint8List pageAt(int index) =>
      _cache.get(index, () => Uint8List.fromList(_entries[index].content));

  @override
  void close() => _cache.clear();
}

/// فصل مجلد صور: كل صفحة ملف يُقرأ عند طلبه وحده.
class DirectoryPages extends ChapterPages {
  final List<File> _files;
  final _PageCache _cache = _PageCache(6);
  DirectoryPages(this._files);

  @override
  int get length => _files.length;

  @override
  Uint8List pageAt(int index) =>
      _cache.get(index, () => _files[index].readAsBytesSync());

  @override
  void close() => _cache.clear();
}

/// كاتب CBZ متدفق: الصفحات تُكتب ملفاتٍ مؤقتة فور وصولها،
/// ثم يُرمَّز الأرشيف بثًّا إلى ملف الإخراج. الذاكرة: صفحة واحدة.
class CbzWriter {
  final Directory _tempDir;
  final List<File> _pageFiles = [];
  CbzWriter._(this._tempDir);

  static Future<CbzWriter> create(Directory parent) async {
    final dir = Directory(p.join(parent.path,
        'cbz-write-${DateTime.now().microsecondsSinceEpoch}'));
    await dir.create(recursive: true);
    return CbzWriter._(dir);
  }

  int get pageCount => _pageFiles.length;

  Future<void> addPage(Uint8List bytes, {String ext = '.jpg'}) async {
    final name =
        '${(_pageFiles.length + 1).toString().padLeft(5, '0')}$ext';
    final file = File(p.join(_tempDir.path, name));
    await file.writeAsBytes(bytes, flush: true);
    _pageFiles.add(file);
  }

  /// ترميز الأرشيف إلى [out] بثًّا (دون تجميعه في الذاكرة)،
  /// ثم حذف الصفحات المؤقتة.
  Future<File> finish(File out) async {
    if (_pageFiles.isEmpty) {
      await _cleanup();
      throw StateError('no pages to write');
    }
    final archive = Archive();
    for (final file in _pageFiles) {
      archive.addFile(
          ArchiveFile.stream(p.basename(file.path), InputFileStream(file.path)));
    }
    final output = OutputFileStream(out.path);
    try {
      ZipEncoder(streamed: true).encodeStream(archive, output);
    } finally {
      await output.close();
      await _cleanup();
    }
    return out;
  }

  Future<void> abort() => _cleanup();

  Future<void> _cleanup() async {
    try {
      if (await _tempDir.exists()) {
        await _tempDir.delete(recursive: true);
      }
    } catch (_) {}
  }
}
