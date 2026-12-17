import '../core/models.dart';

/// كشف الفصول الناقصة والمكررة في قائمة فصول عمل.
class ChapterAnalysis {
  final List<int> missing; // أرقام صحيحة غائبة بين الأول والأخير
  final List<double> duplicates; // أرقام مكررة
  const ChapterAnalysis(this.missing, this.duplicates);
  bool get hasIssues => missing.isNotEmpty || duplicates.isNotEmpty;
}

ChapterAnalysis analyzeChapters(List<ChapterItem> chapters) {
  final numbers = chapters.map((c) => c.number).where((n) => n > 0).toList();
  if (numbers.isEmpty) return const ChapterAnalysis([], []);
  final counts = <double, int>{};
  for (final n in numbers) {
    counts[n] = (counts[n] ?? 0) + 1;
  }
  final duplicates = counts.entries
      .where((e) => e.value > 1)
      .map((e) => e.key)
      .toList()
    ..sort();
  final ints = numbers
      .where((n) => n == n.roundToDouble())
      .map((n) => n.toInt())
      .toSet();
  final missing = <int>[];
  if (ints.isNotEmpty) {
    final min = ints.reduce((a, b) => a < b ? a : b);
    final max = ints.reduce((a, b) => a > b ? a : b);
    // حماية من قوائم ضخمة بأرقام شاذة.
    if (max - min <= 10000) {
      for (var i = min; i <= max; i++) {
        if (!ints.contains(i)) missing.add(i);
      }
    }
  }
  return ChapterAnalysis(missing, duplicates);
}

/// تقدير وقت إنهاء عمل بسرعة قراءة المستخدم الفعلية.
class FinishEstimate {
  final int remainingChapters;
  final double chaptersPerDay;
  final double days;
  const FinishEstimate(this.remainingChapters, this.chaptersPerDay, this.days);
}

/// [chaptersReadRecent] فصول قُرئت في آخر [windowDays] يومًا.
FinishEstimate? estimateFinish({
  required int totalChapters,
  required double currentChapter,
  required int chaptersReadRecent,
  int windowDays = 14,
}) {
  final remaining = (totalChapters - currentChapter.ceil()).clamp(0, 1 << 30);
  if (remaining == 0) return const FinishEstimate(0, 0, 0);
  if (chaptersReadRecent <= 0) return null;
  final perDay = chaptersReadRecent / windowDays;
  return FinishEstimate(remaining, perDay, remaining / perDay);
}
