import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'source.dart';
import 'sources_store.dart';

/// معمارية المصادر بلا أي خادم:
/// ملف JSON واحد في مستودع GitHub هو مصدر الحقيقة لأماكن السحب،
/// والتطبيق ينزّله ويتحقق من شكله ويدمج بالمعرف، مع كاش أوفلاين
/// ورجوع آمن (لا تغيير) عند أي فشل.
const kSourcesRepoUrl = 'https://github.com/black-fire-2000/MangaHub';
const kSourcesFileUrl =
    'https://raw.githubusercontent.com/black-fire-2000/MangaHub/main/'
    'sources/mangahub-sources.json';

/// نطاق نظيف للمطابقة: بلا www وبلا مسار.
String normalizeDomain(String url) {
  var u = url.trim();
  if (u.isEmpty) return '';
  if (!u.startsWith('http')) u = 'https://$u';
  final host = Uri.tryParse(u)?.host.toLowerCase() ?? '';
  return host.startsWith('www.') ? host.substring(4) : host;
}

/// كتالوج مصادر من ملف GitHub.
class SourcesCatalog {
  final int version;
  final List<SourceConfig> sources;
  const SourcesCatalog(this.version, this.sources);
}

/// تحليل كتالوج GitHub والتحقق من شكله. يرمي FormatException
/// برسالة واضحة عند أي خلل — لا دمج جزئي أبدًا.
SourcesCatalog parseSourcesCatalog(String text) {
  final data = jsonDecode(text);
  if (data is! Map) {
    throw const FormatException('ملف المصادر ليس كائن JSON');
  }
  final schema = (data['schemaVersion'] as num?)?.toInt() ?? 1;
  if (schema > 1) {
    throw FormatException('schemaVersion $schema غير مدعوم بعد');
  }
  final version = (data['version'] as num?)?.toInt() ?? 0;
  if (data['sources'] is! List) {
    throw const FormatException('لا قائمة sources في الملف');
  }
  final sources = parseSourcesJson(text);
  return SourcesCatalog(version, sources);
}

/// نتيجة دمج كتالوج في مصادر المستخدم.
class SourcesMerge {
  final List<String> added;
  final List<String> updated;
  final int unchanged;
  const SourcesMerge(this.added, this.updated, this.unchanged);
  bool get isEmpty => added.isEmpty && updated.isEmpty;
  String summaryAr() => isEmpty
      ? 'المصادر محدثة أصلًا'
      : 'أُضيف ${added.length} وحُدّث ${updated.length}'
          '${added.isNotEmpty ? ' — جديد: ${added.join('، ')}' : ''}'
          '${updated.isNotEmpty ? ' — محدّث: ${updated.join('، ')}' : ''}';
  String summaryEn() => isEmpty
      ? 'Sources already up to date'
      : 'Added ${added.length}, updated ${updated.length}'
          '${added.isNotEmpty ? ' — new: ${added.join(', ')}' : ''}'
          '${updated.isNotEmpty ? ' — updated: ${updated.join(', ')}' : ''}';
}

/// دمج نقي: الجديد يُضاف (إن سُمح)، والموجود يُحدّث عند اختلاف
/// المحتوى مع الحفاظ على تفعيل المستخدم. لا حذف أبدًا لمصدر محلي.
({List<SourceConfig> merged, SourcesMerge summary}) mergeCatalog(
  List<SourceConfig> local,
  List<SourceConfig> remote, {
  bool addNew = true,
  Set<String>? languages,
}) {
  final added = <String>[];
  final updated = <String>[];
  var unchanged = 0;
  final merged = List<SourceConfig>.from(local);
  for (final inc in remote) {
    final i = merged.indexWhere((c) => c.id == inc.id);
    if (i < 0) {
      if (addNew && (languages == null || languages.contains(inc.language))) {
        merged.add(inc);
        added.add(inc.name);
      }
    } else if (jsonEncode(merged[i].toJson()) !=
        jsonEncode(inc.copyWith(enabled: merged[i].enabled).toJson())) {
      merged[i] = inc.copyWith(enabled: merged[i].enabled);
      updated.add(inc.name);
    } else {
      unchanged++;
    }
  }
  return (merged: merged, summary: SourcesMerge(added, updated, unchanged));
}

class GithubSourcesService {
  static const _versionKey = 'githubSourcesVersion';
  static const _cacheKey = 'githubSourcesCacheJson';
  static const _checkedKey = 'githubSourcesLastCheck';

  /// تنزيل الكتالوج من GitHub والتحقق منه، وحفظه كاشًا للأوفلاين.
  /// عند الفشل يرجع كاش آخر نسخة سليمة إن وُجد، وإلا يرمي.
  static Future<SourcesCatalog> fetchCatalog(Dio dio) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final res = await dio.get<String>(
        kSourcesFileUrl,
        options: Options(
          responseType: ResponseType.plain,
          receiveTimeout: const Duration(seconds: 20),
          headers: const {'Cache-Control': 'no-cache'},
        ),
      );
      final text = res.data ?? '';
      final catalog = parseSourcesCatalog(text);
      await prefs.setString(_cacheKey, text);
      await prefs.setInt(_versionKey, catalog.version);
      await prefs.setInt(
          _checkedKey, DateTime.now().millisecondsSinceEpoch);
      return catalog;
    } catch (e) {
      final cached = prefs.getString(_cacheKey);
      if (cached != null && cached.isNotEmpty) {
        try {
          return parseSourcesCatalog(cached);
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// كاش الأوفلاين فقط، بلا شبكة.
  static Future<SourcesCatalog?> cachedCatalog() async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString(_cacheKey);
    if (cached == null || cached.isEmpty) return null;
    try {
      return parseSourcesCatalog(cached);
    } catch (_) {
      return null;
    }
  }

  static Future<int> knownVersion() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_versionKey) ?? 0;
  }

  /// هل حان فحص تلقائي؟ مرة كل 24 ساعة كحد أقصى.
  static Future<bool> autoCheckDue() async {
    final prefs = await SharedPreferences.getInstance();
    final last = prefs.getInt(_checkedKey) ?? 0;
    return DateTime.now().millisecondsSinceEpoch - last >
        const Duration(hours: 24).inMilliseconds;
  }

  /// بحث عن مصدر بنطاق موقع داخل الكتالوج (كاش أولًا ثم شبكة).
  static Future<SourceConfig?> lookupByUrl(Dio dio, String url) async {
    final domain = normalizeDomain(url);
    if (domain.isEmpty) return null;
    var catalog = await cachedCatalog();
    if (catalog == null) {
      try {
        catalog = await fetchCatalog(dio);
      } catch (_) {}
    }
    if (catalog == null) return null;
    for (final c in catalog.sources) {
      if (normalizeDomain(c.baseUrl) == domain) return c;
    }
    return null;
  }
}
