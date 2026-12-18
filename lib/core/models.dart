/// نماذج المجال الأساسية — مستقلة عن أي مصدر أو واجهة.
class MangaItem {
  final String sourceId;
  final String url;
  final String title;
  final String? coverUrl;
  final String? latestChapter;
  final String? status;
  final String? description;
  final List<String> genres;
  final bool adult;
  final double? rating;
  final String? language;
  final int? year;

  const MangaItem({
    required this.sourceId,
    required this.url,
    required this.title,
    this.coverUrl,
    this.latestChapter,
    this.status,
    this.description,
    this.genres = const [],
    this.adult = false,
    this.rating,
    this.language,
    this.year,
  });

  String get key => '$sourceId|$url';

  MangaItem copyWith({String? title, String? coverUrl, String? description,
      String? status, List<String>? genres, bool? adult,
      String? latestChapter, double? rating, String? language, int? year}) {
    return MangaItem(
      sourceId: sourceId, url: url, title: title ?? this.title,
      coverUrl: coverUrl ?? this.coverUrl,
      latestChapter: latestChapter ?? this.latestChapter,
      status: status ?? this.status,
      description: description ?? this.description,
      genres: genres ?? this.genres,
      adult: adult ?? this.adult,
      rating: rating ?? this.rating,
      language: language ?? this.language,
      year: year ?? this.year,
    );
  }
}

class ChapterItem {
  final String url;
  final String title;
  final double number;
  final String? dateText;
  const ChapterItem({required this.url, required this.title,
      required this.number, this.dateText});
}

class MangaDetails {
  final MangaItem item;
  final List<ChapterItem> chapters; // مرتبة تنازليًا (الأحدث أولًا)
  final List<MangaItem> related;
  const MangaDetails(this.item, this.chapters, {this.related = const []});
}

enum SourceHealth { unknown, ok, captcha, down }

class SourceFailure implements Exception {
  final String sourceId;
  final String message;
  final bool captcha;
  const SourceFailure(this.sourceId, this.message, {this.captcha = false});
  @override
  String toString() => 'SourceFailure($sourceId): $message';
}

/// استخراج رقم الفصل من عنوان/رابط.
double parseChapterNumber(String text) {
  // الرقم بعد كلمة فصل/Chapter هو الفصل، لا تاريخ النشر بعده
  // («Chapter 75 03 Dec 2026» كان يقرأ 2026 فينهار الترتيب والتكرار).
  final kw = RegExp(r'(?:chapter|chap|ch|فصل)\.?\s*#?\s*(\d+(?:\.\d+)?)',
          caseSensitive: false)
      .firstMatch(text);
  if (kw != null) return double.tryParse(kw.group(1)!) ?? 0;
  // «31-eng-li 2 days ago» (Mgeko): الرقم في أول النص هو الفصل.
  final lead = RegExp(r'^(\d+(?:\.\d+)?)-').firstMatch(text.trim());
  if (lead != null) return double.tryParse(lead.group(1)!) ?? 0;
  final m = RegExp(r'(\d+(?:\.\d+)?)').allMatches(text).toList();
  if (m.isEmpty) return 0;
  // آخر رقم غالبًا هو رقم الفصل في الروابط، وأول رقم في العناوين العربية.
  final arabic = RegExp(r'[\u0600-\u06FF]').hasMatch(text);
  final chosen = arabic ? m.first : m.last;
  return double.tryParse(chosen.group(1)!) ?? 0;
}

bool looksAdult(String text) {
  final t = text.toLowerCase();
  const words = ['adult', 'hentai', 'smut', 'mature', '18+', '+18',
    'للبالغين', 'بالغين', 'إباحي', 'اباحي', 'هنتاي'];
  return words.any(t.contains);
}
