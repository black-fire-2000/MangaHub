import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/models.dart';
import 'cbz_stream.dart';
import 'db.dart';
import 'services.dart';

/// استيراد محلي: أرشيفات CBZ/ZIP ومجلدات صور من جهاز المستخدم.
/// كل ملف أرشيف = مانجا منفصلة، وكل أرشيف/مجلد فرعي داخل مجلد = فصل.
/// تُنسخ الملفات إلى تخزين التطبيق حتى تعمل دون أذونات لاحقة.
class LocalImport {
  static const sourceId = 'local';
  static const _imageExts = {
    '.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp', '.avif',
  };
  static const _archiveExts = {'.cbz', '.zip'};

  static bool isImage(String name) =>
      _imageExts.contains(p.extension(name).toLowerCase());
  static bool isArchive(String name) =>
      _archiveExts.contains(p.extension(name).toLowerCase());

  /// ترتيب طبيعي: 1، 2، 10 لا 1، 10، 2.
  static int naturalCompare(String a, String b) {
    final ra = RegExp(r'\d+|\D+').allMatches(a).map((m) => m.group(0)!).toList();
    final rb = RegExp(r'\d+|\D+').allMatches(b).map((m) => m.group(0)!).toList();
    for (var i = 0; i < ra.length && i < rb.length; i++) {
      final na = int.tryParse(ra[i]);
      final nb = int.tryParse(rb[i]);
      final c = (na != null && nb != null)
          ? na.compareTo(nb)
          : ra[i].toLowerCase().compareTo(rb[i].toLowerCase());
      if (c != 0) return c;
    }
    return ra.length.compareTo(rb.length);
  }

  static Future<Directory> _base() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'imported'));
    await dir.create(recursive: true);
    return dir;
  }

  static String _safe(String name) =>
      name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();

  static String _titleOf(String fileName) =>
      p.basenameWithoutExtension(fileName).replaceAll('_', ' ').trim();

  /// صور أرشيف مرتبة طبيعيًا؛ يرمي FormatException إن كان تالفًا/فارغًا.
  static List<(String, Uint8List)> archiveImages(
      String name, Uint8List bytes) {
    Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      throw FormatException('ملف تالف أو ليس أرشيفًا صالحًا: $name');
    }
    final files = archive.files
        .where((f) => f.isFile && isImage(f.name) &&
            !p.basename(f.name).startsWith('.'))
        .toList()
      ..sort((a, b) => naturalCompare(a.name, b.name));
    if (files.isEmpty) {
      throw FormatException('لا صور داخل الملف: $name');
    }
    final totalBytes = files.fold<int>(0, (a, f) => a + f.size);
    if (files.length > 3000 || totalBytes > 800 * 1024 * 1024) {
      throw FormatException('الأرشيف ضخم بشكل غير طبيعي: $name');
    }
    return files
        .map((f) => (f.name, Uint8List.fromList(f.content as List<int>)))
        .toList();
  }

  /// استيراد ملفات أرشيف مختارة (مسارات محلية مؤقتة من منتقي
  /// النظام)؛ كل ملف مانجا بفصل واحد. النسخ والتحقق بثًّا:
  /// لا يُحمَّل الأرشيف في الذاكرة (v1.3.2).
  /// يرجع (عدد المستورد، أخطاء لكل ملف تالف).
  static Future<(int, List<String>)> importArchiveFiles(
      AppDb db, List<(String, String)> files) async {
    var ok = 0;
    final errors = <String>[];
    final base = await _base();
    for (final (name, path) in files) {
      try {
        if (!isArchive(name)) {
          throw FormatException('صيغة غير مدعومة (CBZ أو ZIP فقط): $name');
        }
        final source = File(path);
        if (!await source.exists()) {
          throw FormatException('تعذر قراءة الملف: $name');
        }
        // تحقق كسول: الفهرس فقط + أول صفحة للغلاف.
        final pages = FileCbzPages.open(source,
            isImage: isImage,
            compare: naturalCompare,
            maxPages: 3000,
            maxTotalBytes: 800 * 1024 * 1024);
        final coverBytes = pages.pageAt(0);
        pages.close();
        final title = _titleOf(name);
        final id = '${DateTime.now().millisecondsSinceEpoch}-$ok';
        final dir = Directory(p.join(base.path, id));
        await dir.create(recursive: true);
        final archiveFile =
            File(p.join(dir.path, '001 - ${_safe(title)}.cbz'));
        await source.copy(archiveFile.path);
        final cover = File(p.join(dir.path, 'cover.jpg'));
        await cover.writeAsBytes(coverBytes, flush: true);
        await db.upsertManga(
          key: '$sourceId|${dir.path}',
          sourceId: sourceId,
          url: dir.path,
          title: title.isEmpty ? name : title,
          coverUrl: cover.path,
          favourite: true,
        );
        ok++;
      } on FormatException catch (e) {
        errors.add(e.message);
      } catch (e) {
        errors.add('تعذر استيراد $name');
      }
    }
    return (ok, errors);
  }

  /// استيراد مجلد: كل أرشيف أو مجلد فرعي فيه صور = فصل،
  /// وصور الجذر نفسه = فصل واحد. عنوان المانجا من اسم المجلد.
  static Future<(int, List<String>)> importFolder(
      AppDb db, String treeUri) async {
    final entries = await SystemBridge.listTree(treeUri);
    if (entries.isEmpty) {
      return (0, ['المجلد فارغ أو تعذر قراءته']);
    }
    // اسم المجلد من آخر مقطع في URI الشجرة.
    var folderName = Uri.decodeComponent(treeUri.split('/').last)
        .split(':')
        .last
        .split('/')
        .last;
    if (folderName.isEmpty) folderName = 'مانجا محلية';

    // تجميع الفصول: مفتاح = مجلد فرعي أو ملف أرشيف.
    final chapters = <String, List<Map<String, String>>>{};
    for (final e in entries) {
      if (e['dir'] == '1') continue;
      final path = e['path'] ?? e['name'] ?? '';
      if (isArchive(path)) {
        chapters.putIfAbsent(path, () => []).add(e);
      } else if (isImage(path)) {
        final parent = p.dirname(path);
        chapters.putIfAbsent(parent == '.' ? '' : parent, () => []).add(e);
      }
    }
    if (chapters.isEmpty) {
      return (0, ['لا أرشيفات أو صور في هذا المجلد']);
    }
    final base = await _base();
    final id = '${DateTime.now().millisecondsSinceEpoch}-folder';
    final dir = Directory(p.join(base.path, id));
    await dir.create(recursive: true);
    final errors = <String>[];
    Uint8List? coverBytes;
    var index = 0;
    final keys = chapters.keys.toList()..sort(naturalCompare);
    for (final key in keys) {
      index++;
      final items = chapters[key]!
        ..sort((a, b) => naturalCompare(a['path'] ?? '', b['path'] ?? ''));
      try {
        if (items.length == 1 && isArchive(items.first['path'] ?? '')) {
          // نسخ متدفق من SAF إلى ملف الفصل مباشرة (v1.3.2).
          final name =
              '${index.toString().padLeft(3, '0')} - ${_titleOf(key)}.cbz';
          final dest = File(p.join(dir.path, name));
          final copied = await SystemBridge.copyUriToFile(
              items.first['uri']!, dest.path);
          if (!copied) throw FormatException('تعذر قراءة $key');
          final pages = FileCbzPages.open(dest,
              isImage: isImage,
              compare: naturalCompare,
              maxPages: 3000,
              maxTotalBytes: 800 * 1024 * 1024);
          coverBytes ??= pages.pageAt(0);
          pages.close();
        } else {
          final chapterName = key.isEmpty
              ? 'الفصل $index'
              : p.basename(key);
          final chapterDir = Directory(p.join(dir.path,
              '${index.toString().padLeft(3, '0')} - ${_safe(chapterName)}'));
          await chapterDir.create(recursive: true);
          var page = 0;
          for (final item in items) {
            final ext = p.extension(item['name'] ?? '.jpg');
            final dest = File(p.join(chapterDir.path,
                '${(page + 1).toString().padLeft(4, '0')}$ext'));
            final copied = await SystemBridge.copyUriToFile(
                item['uri']!, dest.path);
            if (!copied || await dest.length() == 0) {
              try {
                await dest.delete();
              } catch (_) {}
              continue;
            }
            page++;
            coverBytes ??= await dest.readAsBytes();
          }
          if (page == 0) {
            await chapterDir.delete(recursive: true);
            errors.add('فصل بلا صور قابلة للقراءة: $chapterName');
          }
        }
      } on FormatException catch (e) {
        errors.add(e.message);
      } catch (_) {
        errors.add('تعذر استيراد: $key');
      }
    }
    final chaptersNow = await chaptersOf(dir.path);
    if (chaptersNow.isEmpty) {
      await dir.delete(recursive: true);
      return (0, errors.isEmpty ? ['لا فصول صالحة في المجلد'] : errors);
    }
    String? coverPath;
    if (coverBytes != null) {
      final cover = File(p.join(dir.path, 'cover.jpg'));
      await cover.writeAsBytes(coverBytes, flush: true);
      coverPath = cover.path;
    }
    await db.upsertManga(
      key: '$sourceId|${dir.path}',
      sourceId: sourceId,
      url: dir.path,
      title: folderName,
      coverUrl: coverPath,
      favourite: true,
    );
    return (1, errors);
  }

  /// فصول مانجا محلية من مجلدها: أرشيفات ومجلدات صور، تنازليًا.
  static Future<List<ChapterItem>> chaptersOf(String dirPath) async {
    final dir = Directory(dirPath);
    if (!await dir.exists()) return [];
    final chapters = <ChapterItem>[];
    await for (final e in dir.list()) {
      final name = p.basename(e.path);
      if (name == 'cover.jpg') continue;
      if (e is File && isArchive(name)) {
        chapters.add(ChapterItem(
          url: e.path,
          title: _titleOf(name),
          number: parseChapterNumber(name),
        ));
      } else if (e is Directory) {
        chapters.add(ChapterItem(
          url: e.path,
          title: name,
          number: parseChapterNumber(name),
        ));
      }
    }
    chapters.sort((a, b) {
      final c = b.number.compareTo(a.number);
      return c != 0 ? c : naturalCompare(b.title, a.title);
    });
    return chapters;
  }

  /// فتح فصل محلي (أرشيف أو مجلد صور) بوصول كسول صفحةً صفحة
  /// دون تحميل الفصل كله في الذاكرة (v1.3.2).
  static Future<ChapterPages> openChapterPages(String path) async {
    if (await FileSystemEntity.isDirectory(path)) {
      final files = <File>[];
      await for (final e in Directory(path).list()) {
        if (e is File && isImage(e.path)) files.add(e);
      }
      files.sort((a, b) => naturalCompare(a.path, b.path));
      if (files.isEmpty) {
        throw const FormatException('لا صور في هذا الفصل');
      }
      return DirectoryPages(files);
    }
    final file = File(path);
    if (!await file.exists()) {
      throw const FormatException('ملف الفصل غير موجود');
    }
    return FileCbzPages.open(file,
        isImage: isImage,
        compare: naturalCompare,
        maxPages: 3000,
        maxTotalBytes: 800 * 1024 * 1024);
  }

  /// كل صفحات فصل محلي (توافق فقط؛ القارئ يستخدم [openChapterPages]).
  static Future<List<Uint8List>> readChapterPages(String path) async {
    final pages = await openChapterPages(path);
    try {
      return [for (var i = 0; i < pages.length; i++) pages.pageAt(i)];
    } finally {
      pages.close();
    }
  }

  /// بحث داخل المانجا المحلية المستوردة بالعنوان.
  static Future<List<MangaRow>> searchLocal(AppDb db, String query) async {
    final all = await db.watchAllManga().first;
    final q = query.trim().toLowerCase();
    return all
        .where((m) =>
            m.sourceId == sourceId &&
            !m.hidden &&
            (q.isEmpty || m.title.toLowerCase().contains(q)))
        .toList();
  }
}
