import 'db.dart';

/// منطق إحصائيات أعمق: سلسلة أيام، هدف أسبوعي، أكثر مصدر/تصنيف.
/// دوال خالصة قابلة للاختبار.

DateTime _dayOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// سلسلة أيام قراءة متتالية تنتهي اليوم أو أمس (اليوم لم ينتهِ بعد).
int readingStreak(List<ReadingDayRow> days, DateTime now) {
  final active = days
      .where((d) => d.seconds > 0 || d.chaptersRead > 0)
      .map((d) => d.day)
      .toSet();
  var cursor = _dayOnly(now);
  if (!active.contains(readingDayKey(cursor))) {
    cursor = cursor.subtract(const Duration(days: 1));
    if (!active.contains(readingDayKey(cursor))) return 0;
  }
  var streak = 0;
  while (active.contains(readingDayKey(cursor))) {
    streak++;
    cursor = cursor.subtract(const Duration(days: 1));
  }
  return streak;
}

/// فصول قُرئت في الأسبوع الحالي (يبدأ الاثنين).
int chaptersThisWeek(List<ReadingDayRow> days, DateTime now) {
  final today = _dayOnly(now);
  final monday = today.subtract(Duration(days: today.weekday - 1));
  var total = 0;
  for (final d in days) {
    final parsed = DateTime.tryParse(d.day);
    if (parsed == null) continue;
    if (!parsed.isBefore(monday) && !parsed.isAfter(today)) {
      total += d.chaptersRead;
    }
  }
  return total;
}

/// أكثر مصدر قراءة بوقت القراءة: (sourceId, ثوانٍ) أو null.
(String, int)? topSource(List<MangaRow> rows) {
  final totals = <String, int>{};
  for (final r in rows) {
    if (r.totalReadingSeconds <= 0) continue;
    totals[r.sourceId] = (totals[r.sourceId] ?? 0) + r.totalReadingSeconds;
  }
  if (totals.isEmpty) return null;
  final entries = totals.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return (entries.first.key, entries.first.value);
}

/// أكثر تصنيف قراءة: وقت العمل يوزَّع على تصنيفاته.
/// [genresOf] تستخرج تصنيفات العمل من صفه.
(String, int)? topGenre(
    List<MangaRow> rows, List<String> Function(MangaRow) genresOf) {
  final totals = <String, int>{};
  for (final r in rows) {
    if (r.totalReadingSeconds <= 0) continue;
    final genres = genresOf(r);
    if (genres.isEmpty) continue;
    final share = r.totalReadingSeconds ~/ genres.length;
    for (final g in genres) {
      totals[g] = (totals[g] ?? 0) + share;
    }
  }
  if (totals.isEmpty) return null;
  final entries = totals.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return (entries.first.key, entries.first.value);
}
