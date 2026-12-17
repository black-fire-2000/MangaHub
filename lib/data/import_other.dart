import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// استيراد مكتبة من تطبيقات مانجا أخرى.
///
/// المدعوم فعليًا:
/// - Kotatsu: ملف النسخ الاحتياطي ZIP (فيه JSON للمفضلة/السجل/الفئات)
///   أو ملف JSON واحد من Kotatsu.
/// - Mihon/Tachiyomi: نسخة JSON القديمة (قبل صيغة .tachibk).
/// - Mangayomi وAidoku وPaperback (JSON) وقوائم CSV/TXT بالروابط
///   وJSON عام بقوائم أعمال.
///
/// غير المدعوم صراحة: ملف Mihon الحديث `.tachibk` لأنه Protobuf مضغوط
/// بصيغة داخلية؛ يُكتشف ويُبلَّغ عنه بدل ادعاء دعمه.
class ImportedManga {
  final String title;
  final String url;
  final String? coverUrl;
  final String sourceName;
  final bool favourite;
  final List<String> categories;
  final double chapterNumber;
  final int page;
  final int lastReadAt;
  const ImportedManga({
    required this.title,
    required this.url,
    this.coverUrl,
    this.sourceName = '',
    this.favourite = false,
    this.categories = const [],
    this.chapterNumber = 0,
    this.page = 0,
    this.lastReadAt = 0,
  });
}

class ImportPreview {
  final String format;
  final List<ImportedManga> items;
  final List<String> warnings;
  const ImportPreview(this.format, this.items, this.warnings);
  int get favourites => items.where((e) => e.favourite).length;
  int get withProgress => items.where((e) => e.chapterNumber > 0).length;
}

ImportPreview parseOtherAppBackup(Uint8List bytes) {
  // ZIP (Kotatsu)؟
  if (bytes.length > 4 &&
      bytes[0] == 0x50 &&
      bytes[1] == 0x4B &&
      bytes[2] == 0x03 &&
      bytes[3] == 0x04) {
    return _parseKotatsuZip(bytes);
  }
  // GZIP = Mihon .tachibk (Protobuf) — غير مدعوم صراحة.
  if (bytes.length > 2 && bytes[0] == 0x1F && bytes[1] == 0x8B) {
    // قد يكون JSON مضغوطًا عند بعض التطبيقات؛ جرّب فكّه أولًا.
    try {
      final text = utf8.decode(GZipDecoder().decodeBytes(bytes));
      return _parseJsonText(text);
    } catch (_) {
      throw const FormatException(
          'هذا ملف Mihon بصيغة .tachibk (Protobuf) وهي غير مدعومة في مانجا هاب حاليًا. '
          'صدّر من Mihon نسخة JSON إن توفرت، أو انقل أعمالك يدويًا.');
    }
  }
  return _parseJsonText(utf8.decode(bytes));
}

ImportPreview _parseJsonText(String text) {
  final extra = _tryExtraFormats(text);
  if (extra != null) return extra;
  final decoded = jsonDecode(text);
  if (decoded is Map<String, dynamic>) {
    if (decoded.containsKey('mangas')) return _parseTachiyomiJson(decoded);
    return _parseKotatsuMaps([decoded], const []);
  }
  if (decoded is List) {
    return _parseKotatsuMaps(
        decoded.whereType<Map<String, dynamic>>().toList(), const []);
  }
  throw const FormatException('صيغة ملف غير معروفة');
}

ImportPreview _parseKotatsuZip(Uint8List bytes) {
  final archive = ZipDecoder().decodeBytes(bytes);
  final maps = <Map<String, dynamic>>[];
  final warnings = <String>[];
  for (final file in archive.files) {
    if (!file.isFile) continue;
    final name = file.name.toLowerCase();
    if (!name.endsWith('.json')) continue;
    try {
      final decoded = jsonDecode(utf8.decode(file.content as List<int>));
      if (decoded is Map<String, dynamic>) {
        maps.add(decoded);
      } else if (decoded is List) {
        // لفّ القائمة بمفتاح اسم الملف ليعرف المحلل نوعها.
        final key = name.contains('histor')
            ? 'history'
            : name.contains('favour') || name.contains('favor')
                ? 'favourites'
                : name.contains('categor')
                    ? 'categories'
                    : name;
        maps.add({key: decoded});
      }
    } catch (_) {
      warnings.add('تعذّرت قراءة ${file.name} داخل الملف');
    }
  }
  if (maps.isEmpty) {
    throw const FormatException(
        'ملف ZIP لا يحتوي JSON معروفًا (ليس نسخة Kotatsu؟)');
  }
  final preview = _parseKotatsuMaps(maps, warnings);
  return ImportPreview('Kotatsu (ZIP)', preview.items, preview.warnings);
}

Map<String, dynamic>? _mangaMap(dynamic v) {
  if (v is Map<String, dynamic>) {
    final inner = v['manga'];
    if (inner is Map<String, dynamic>) return inner;
    if (v.containsKey('title') && v.containsKey('url')) return v;
  }
  return null;
}

ImportPreview _parseKotatsuMaps(
    List<Map<String, dynamic>> maps, List<String> warnings) {
  final categoryNames = <int, String>{};
  final byKey = <String, ImportedManga>{};
  var skipped = 0;

  ImportedManga fromManga(Map<String, dynamic> m,
      {bool favourite = false,
      List<String> categories = const [],
      double chapter = 0,
      int page = 0,
      int lastReadAt = 0}) {
    return ImportedManga(
      title: (m['title'] ?? m['altTitle'] ?? '').toString(),
      url: (m['publicUrl'] ?? m['url'] ?? '').toString(),
      coverUrl: (m['coverUrl'] ?? m['largeCoverUrl'])?.toString(),
      sourceName: (m['source'] ?? '').toString(),
      favourite: favourite,
      categories: categories,
      chapterNumber: chapter,
      page: page,
      lastReadAt: lastReadAt,
    );
  }

  void merge(ImportedManga item) {
    if (item.title.isEmpty || item.url.isEmpty) {
      skipped++;
      return;
    }
    final key = '${item.sourceName}|${item.url}';
    final old = byKey[key];
    if (old == null) {
      byKey[key] = item;
      return;
    }
    byKey[key] = ImportedManga(
      title: old.title,
      url: old.url,
      coverUrl: old.coverUrl ?? item.coverUrl,
      sourceName: old.sourceName,
      favourite: old.favourite || item.favourite,
      categories: {...old.categories, ...item.categories}.toList(),
      chapterNumber:
          item.chapterNumber > old.chapterNumber
              ? item.chapterNumber
              : old.chapterNumber,
      page: item.chapterNumber >= old.chapterNumber ? item.page : old.page,
      lastReadAt:
          item.lastReadAt > old.lastReadAt ? item.lastReadAt : old.lastReadAt,
    );
  }

  // الفئات أولًا لربط الأسماء.
  for (final map in maps) {
    final cats = map['categories'];
    if (cats is List) {
      for (final c in cats.whereType<Map<String, dynamic>>()) {
        final id = c['id'];
        final title = (c['title'] ?? c['name'] ?? '').toString();
        if (id is int && title.isNotEmpty) categoryNames[id] = title;
      }
    }
  }

  for (final map in maps) {
    for (final entry in map.entries) {
      final value = entry.value;
      if (value is! List) continue;
      final isHistory = entry.key.contains('histor');
      final isFavourite =
          entry.key.contains('favour') || entry.key.contains('favor');
      if (!isHistory && !isFavourite && entry.key != 'manga') continue;
      for (final raw in value) {
        final m = _mangaMap(raw);
        if (m == null) {
          skipped++;
          continue;
        }
        final wrapper = raw is Map<String, dynamic> ? raw : const {};
        final cats = <String>[];
        final catId = wrapper['categoryId'];
        if (catId is int && categoryNames[catId] != null) {
          cats.add(categoryNames[catId]!);
        }
        merge(fromManga(
          m,
          favourite: isFavourite,
          categories: cats,
          chapter: isHistory
              ? _asDouble(wrapper['chapterNumber'] ??
                  wrapper['chapter'] ??
                  _chapterFromPercent(wrapper))
              : 0,
          page: isHistory ? _asInt(wrapper['page']) : 0,
          lastReadAt: isHistory
              ? _asInt(wrapper['updatedAt'] ?? wrapper['createdAt'])
              : 0,
        ));
      }
    }
    // خريطة مانجا مفردة.
    final single = _mangaMap(map);
    if (single != null) merge(fromManga(single, favourite: true));
  }

  if (byKey.isEmpty) {
    throw const FormatException(
        'لم أجد أعمالًا في الملف — تأكد أنه نسخة Kotatsu الاحتياطية');
  }
  return ImportPreview('Kotatsu (JSON)', byKey.values.toList(), [
    ...warnings,
    if (skipped > 0) 'تخطّيت $skipped عنصرًا ناقص البيانات',
  ]);
}

double _chapterFromPercent(Map<dynamic, dynamic> wrapper) {
  // Kotatsu يخزن percent وchaptersCount أحيانًا بدل رقم الفصل.
  final percent = _asDouble(wrapper['percent']);
  final count = _asDouble(wrapper['chaptersCount']);
  if (percent > 0 && count > 0) return (percent * count).roundToDouble();
  return 0;
}

/// نسخة Tachiyomi/Mihon JSON القديمة:
/// {"mangas":[{"manga":[url,title,source,...],"chapters":[[url,name,...]],
///  "history":[[url,lastRead,progress]],"categories":[ids]}],
///  "categories":[[name,...]]}
ImportPreview _parseTachiyomiJson(Map<String, dynamic> root) {
  final categoryNames = <int, String>{};
  final cats = root['categories'];
  if (cats is List) {
    for (var i = 0; i < cats.length; i++) {
      final c = cats[i];
      if (c is List && c.isNotEmpty) categoryNames[i] = c.first.toString();
      if (c is Map<String, dynamic>) {
        categoryNames[i] = (c['name'] ?? '').toString();
      }
    }
  }
  final items = <ImportedManga>[];
  var skipped = 0;
  final mangas = root['mangas'];
  if (mangas is List) {
    for (final raw in mangas.whereType<Map<String, dynamic>>()) {
      final m = raw['manga'];
      if (m is! List || m.length < 2) {
        skipped++;
        continue;
      }
      final url = m[0].toString();
      final title = m[1].toString();
      if (url.isEmpty || title.isEmpty) {
        skipped++;
        continue;
      }
      // أعلى فصل مقروء من history/chapters.
      var chapter = 0.0;
      var page = 0;
      var lastRead = 0;
      final history = raw['history'];
      if (history is List) {
        for (final h in history.whereType<List>()) {
          if (h.length >= 3) {
            lastRead = _asInt(h[1]);
            page = _asInt(h[2]);
            chapter = _chapterNumberFromUrl(h[0].toString());
          }
        }
      }
      final chapters = raw['chapters'];
      if (chapters is List) {
        for (final c in chapters.whereType<List>()) {
          // [url, name, ..., read] — صيغ متعددة؛ نأخذ رقم الفصل من الاسم.
          if (c.length >= 2) {
            final n = _chapterNumberFromUrl(c[1].toString());
            final read = c.length > 5 && (c[5] == 1 || c[5] == true);
            if (read && n > chapter) chapter = n;
          }
        }
      }
      final itemCats = <String>[];
      final rawCats = raw['categories'];
      if (rawCats is List) {
        for (final id in rawCats) {
          final name = categoryNames[_asInt(id)];
          if (name != null && name.isNotEmpty) itemCats.add(name);
        }
      }
      items.add(ImportedManga(
        title: title,
        url: url,
        sourceName: m.length > 2 ? m[2].toString() : '',
        favourite: true,
        categories: itemCats,
        chapterNumber: chapter,
        page: page,
        lastReadAt: lastRead,
      ));
    }
  }
  if (items.isEmpty) {
    throw const FormatException('لم أجد أعمالًا في نسخة Tachiyomi JSON');
  }
  return ImportPreview('Mihon/Tachiyomi (JSON)', items, [
    if (skipped > 0) 'تخطّيت $skipped عنصرًا ناقص البيانات',
  ]);
}

double _chapterNumberFromUrl(String text) {
  final match = RegExp(r'(\d+(?:\.\d+)?)').allMatches(text).lastOrNull;
  return match == null ? 0 : double.tryParse(match.group(1)!) ?? 0;
}

int _asInt(dynamic v) =>
    v is int ? v : v is num ? v.toInt() : int.tryParse('$v') ?? 0;
double _asDouble(dynamic v) =>
    v is num ? v.toDouble() : double.tryParse('$v') ?? 0;

/// صيغ إضافية (v1.3.0): Mangayomi وAidoku وPaperback وقوائم CSV/TXT
/// وJSON عام. تُكتشف من شكل البيانات لا من اسم الملف.
ImportPreview? _tryExtraFormats(String text) {
  final trimmed = text.trim();
  // قائمة روابط/CSV نصية.
  if (!trimmed.startsWith('{') && !trimmed.startsWith('[')) {
    return _parseTextList(trimmed);
  }
  dynamic decoded;
  try {
    decoded = jsonDecode(trimmed);
  } catch (_) {
    return _parseTextList(trimmed);
  }
  if (decoded is Map<String, dynamic>) {
    // Mangayomi: {manga: [...], categories: [...]} أو {backup...}
    final mangayomi = decoded['manga'] ?? decoded['mangas_list'];
    if (mangayomi is List &&
        mangayomi.whereType<Map>().any((m) =>
            m.containsKey('link') || m.containsKey('sourceId'))) {
      return _parseGenericList(
          mangayomi.whereType<Map<String, dynamic>>().toList(),
          'Mangayomi (JSON)');
    }
    // Aidoku: {library: [...], history: [...]} أو {manga: {...}}
    final aidoku = decoded['library'] ?? decoded['mangaLibrary'];
    if (aidoku is List) {
      return _parseGenericList(
          aidoku.whereType<Map<String, dynamic>>().toList(),
          'Aidoku (JSON)');
    }
    // Paperback: {library: {library: [...]}} أو {sourceMangas: [...]}
    final paperback = decoded['sourceMangas'] ??
        (decoded['library'] is Map
            ? (decoded['library'] as Map)['library']
            : null);
    if (paperback is List) {
      return _parseGenericList(
          paperback.whereType<Map<String, dynamic>>().toList(),
          'Paperback (JSON)');
    }
    // JSON عام: أي قائمة أعمال تحت مفتاح معروف.
    for (final key in ['items', 'works', 'titles', 'favourites', 'favorites', 'bookmarks']) {
      final list = decoded[key];
      if (list is List && list.whereType<Map>().isNotEmpty) {
        return _parseGenericList(
            list.whereType<Map<String, dynamic>>().toList(),
            'JSON عام ($key)');
      }
    }
  }
  if (decoded is List &&
      decoded.whereType<Map>().any((m) =>
          m.containsKey('link') ||
          m.containsKey('mangaId') ||
          m.containsKey('sourceId'))) {
    return _parseGenericList(
        decoded.whereType<Map<String, dynamic>>().toList(),
        'Mangayomi/JSON عام');
  }
  return null;
}

ImportPreview _parseGenericList(
    List<Map<String, dynamic>> list, String format) {
  final items = <ImportedManga>[];
  var skipped = 0;
  for (final raw in list) {
    // بعض الصيغ تلفّ العمل داخل manga/sourceManga.
    var m = raw;
    for (final key in ['manga', 'sourceManga', 'entry']) {
      final inner = raw[key];
      if (inner is Map<String, dynamic>) {
        m = {...inner, ...raw}..remove(key);
        break;
      }
    }
    final title = (m['title'] ?? m['name'] ?? m['mangaTitle'] ?? '')
        .toString()
        .trim();
    var url = (m['url'] ?? m['link'] ?? m['mangaUrl'] ?? m['id'] ?? '')
        .toString()
        .trim();
    if (url.isNotEmpty && !url.startsWith('http')) {
      // معرّف داخلي بلا رابط: يُحفظ كرابط نسبي لنقل يدوي لاحق.
      url = url;
    }
    if (title.isEmpty || url.isEmpty) {
      skipped++;
      continue;
    }
    final chapterRaw = m['lastChapterRead'] ??
        m['chapterNumber'] ??
        m['lastReadChapter'] ??
        m['progress'];
    items.add(ImportedManga(
      title: title,
      url: url,
      coverUrl: (m['coverUrl'] ?? m['imageUrl'] ?? m['thumbnailUrl'] ??
              m['cover'] ?? m['image'])
          ?.toString(),
      sourceName:
          (m['source'] ?? m['sourceId'] ?? m['sourceName'] ?? '').toString(),
      favourite: m['favorite'] == true ||
          m['favourite'] == true ||
          m['inLibrary'] == true ||
          format.contains('Aidoku') ||
          format.contains('Paperback'),
      chapterNumber: _asDouble(chapterRaw),
      lastReadAt: _asInt(m['lastRead'] ?? m['lastReadAt'] ?? m['dateRead']),
    ));
  }
  if (items.isEmpty) {
    throw FormatException('لم أجد أعمالًا صالحة في ملف $format');
  }
  return ImportPreview(format, items, [
    if (skipped > 0) 'تخطّيت $skipped عنصرًا ناقص البيانات',
  ]);
}

/// قائمة نصية: سطر لكل عمل — رابط فقط، أو CSV: العنوان,الرابط[,المصدر].
ImportPreview _parseTextList(String text) {
  final items = <ImportedManga>[];
  for (final line in text.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final parts = trimmed.split(',').map((e) => e.trim()).toList();
    String title;
    String url;
    var source = '';
    if (parts.length >= 2 && parts[1].startsWith('http')) {
      title = parts[0];
      url = parts[1];
      if (parts.length >= 3) source = parts[2];
    } else if (trimmed.startsWith('http')) {
      url = trimmed;
      final uri = Uri.tryParse(url);
      title = uri == null || uri.pathSegments.isEmpty
          ? url
          : Uri.decodeComponent(uri.pathSegments.last)
              .replaceAll(RegExp(r'[-_]'), ' ');
      source = uri?.host ?? '';
    } else {
      continue;
    }
    if (title.isEmpty || url.isEmpty) continue;
    items.add(ImportedManga(
        title: title, url: url, sourceName: source, favourite: true));
  }
  if (items.isEmpty) {
    throw const FormatException(
        'صيغة غير معروفة. المدعوم: Kotatsu ZIP/JSON، Mihon/Tachiyomi JSON، '
        'Mangayomi، Aidoku، Paperback، JSON عام، وقوائم CSV/TXT بالروابط.');
  }
  return ImportPreview('قائمة روابط (CSV/TXT)', items, const []);
}
