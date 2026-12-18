import '../core/models.dart';

/// أنواع محركات الاستخراج العامة فقط — لا توجد أي مصادر مدمجة
/// في التطبيق؛ كل مصدر يضيفه المستخدم بنفسه أو يستورده بملف JSON.
enum SourceEngineType { madara, iken, themesia, generic, api }

extension SourceEngineTypeX on SourceEngineType {
  String get labelAr => switch (this) {
        SourceEngineType.madara => 'Madara (ووردبريس مانجا)',
        SourceEngineType.iken => 'Iken',
        SourceEngineType.themesia => 'Themesia',
        SourceEngineType.generic => 'عام (HTML)',
        SourceEngineType.api => 'API (JSON)',
      };
}

/// تعريف مصدر أضافه المستخدم. يُحفظ محليًا ويُصدَّر/يُستورد بملف JSON
/// مرقّم الإصدار: {schemaVersion: 1, sources: [ {...}, ... ]}
class SourceConfig {
  final String id;
  final String name;
  final String baseUrl; // بدون / أخيرة
  final SourceEngineType engine;
  final String? iconUrl;
  final String latestPath;
  final String searchTemplate; // يحتوي {q}
  final String mangaPrefix;
  final bool enabled;
  final String language; // 'ar' أو 'en'
  final int version;
  final Map<String, String> selectors; // محددات CSS مخصصة
  final Map<String, String> headers; // ترويسات مخصصة
  final Map<String, dynamic> api; // إعداد بروتوكول API عند engine=api

  const SourceConfig({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.engine,
    this.iconUrl,
    this.latestPath = '/',
    this.searchTemplate = '/?s={q}',
    this.mangaPrefix = '/manga/',
    this.enabled = true,
    this.language = 'ar',
    this.version = 1,
    this.selectors = const {},
    this.headers = const {},
    this.api = const {},
  });

  SourceConfig copyWith({
    String? name, String? baseUrl, SourceEngineType? engine,
    String? iconUrl, String? latestPath, String? searchTemplate,
    String? mangaPrefix, bool? enabled, String? language, int? version,
    Map<String, String>? selectors, Map<String, String>? headers,
    Map<String, dynamic>? api,
  }) {
    return SourceConfig(
      id: id,
      name: name ?? this.name,
      baseUrl: baseUrl ?? this.baseUrl,
      engine: engine ?? this.engine,
      iconUrl: iconUrl ?? this.iconUrl,
      latestPath: latestPath ?? this.latestPath,
      searchTemplate: searchTemplate ?? this.searchTemplate,
      mangaPrefix: mangaPrefix ?? this.mangaPrefix,
      enabled: enabled ?? this.enabled,
      language: language ?? this.language,
      version: version ?? this.version,
      selectors: selectors ?? this.selectors,
      headers: headers ?? this.headers,
      api: api ?? this.api,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'baseUrl': baseUrl,
        'engine': engine.name,
        if (iconUrl != null) 'icon': iconUrl,
        'latestPath': latestPath,
        'searchTemplate': searchTemplate,
        'mangaPrefix': mangaPrefix,
        'enabled': enabled,
        'language': language,
        'version': version,
        if (selectors.isNotEmpty) 'selectors': selectors,
        if (headers.isNotEmpty) 'headers': headers,
        if (api.isNotEmpty) 'api': api,
      };

  factory SourceConfig.fromJson(Map<String, dynamic> j) {
    String str(String k, String d) =>
        (j[k]?.toString().trim().isNotEmpty ?? false)
            ? j[k].toString().trim()
            : d;
    final base = str('baseUrl', '').replaceAll(RegExp(r'/+$'), '');
    final host = Uri.tryParse(base)?.host ?? '';
    final engineName = str('engine', str('kind', 'generic')).toLowerCase();
    final engine = SourceEngineType.values.firstWhere(
      (e) => e.name == engineName,
      orElse: () => SourceEngineType.generic,
    );
    Map<String, String> strMap(dynamic v) => v is Map
        ? v.map((k, val) => MapEntry(k.toString(), val.toString()))
        : const {};
    return SourceConfig(
      id: str('id', host.replaceAll(RegExp(r'[^a-z0-9]'), '_')),
      name: str('name', host),
      baseUrl: base,
      engine: engine,
      iconUrl: (j['icon'] ?? j['iconUrl'])?.toString(),
      latestPath: str('latestPath', '/'),
      searchTemplate: str('searchTemplate', '/?s={q}'),
      mangaPrefix: str('mangaPrefix', '/manga/'),
      enabled: j['enabled'] is bool ? j['enabled'] as bool : true,
      language: str('language', 'ar').toLowerCase() == 'en' ? 'en' : 'ar',
      version: (j['version'] as num?)?.toInt() ?? 1,
      selectors: strMap(j['selectors']),
      headers: strMap(j['headers']),
      api: j['api'] is Map
          ? Map<String, dynamic>.from(j['api'] as Map)
          : const {},
    );
  }

  bool get isValid =>
      id.isNotEmpty && name.isNotEmpty && baseUrl.startsWith('http');
}

/// عقد موحّد لكل المصادر — يفصل جلب البيانات عن الواجهة.
abstract class MangaSource {
  SourceConfig get config;
  Future<List<MangaItem>> latest({int page = 1});
  Future<List<MangaItem>> search(String query);
  Future<MangaDetails> details(MangaItem item);
  Future<List<String>> pages(ChapterItem chapter);
  Map<String, String> get imageHeaders;
}
