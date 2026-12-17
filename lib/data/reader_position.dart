/// موضع ويبتون دقيق (v1.3.2): صفحة + إزاحة داخلها (0..1 من
/// ارتفاع الصفحة)، بدل نسبة تقريبية من الفصل كله.
class WebtoonPosition {
  final int page;
  final double offsetInPage; // 0..1
  const WebtoonPosition(this.page, this.offsetInPage);

  static const WebtoonPosition start = WebtoonPosition(0, 0);
}

/// حساب الموضع من أبعاد الصفحات المبنية حاليًا: [tops] و[heights]
/// لكل صفحة مبنية (بإحداثيات محتوى التمرير)، و[scrollOffset]
/// موضع أعلى نافذة العرض. يرجع الصفحة التي يقع فيها أعلى
/// النافذة وإزاحته داخلها، أو null إن لم تُبنَ صفحة بعد.
WebtoonPosition? positionFromExtents({
  required Map<int, double> tops,
  required Map<int, double> heights,
  required double scrollOffset,
}) {
  int? best;
  for (final entry in tops.entries) {
    final height = heights[entry.key] ?? 0;
    if (height <= 0) continue;
    if (entry.value <= scrollOffset + 0.5) {
      if (best == null || entry.value > tops[best]!) best = entry.key;
    }
  }
  if (best == null) {
    // أعلى النافذة قبل أول صفحة مبنية (استعادة لم تستقر بعد).
    if (tops.isEmpty) return null;
    final first = tops.entries.reduce((a, b) => a.value < b.value ? a : b);
    return WebtoonPosition(first.key, 0);
  }
  final height = heights[best]!;
  final fraction = ((scrollOffset - tops[best]!) / height).clamp(0.0, 1.0);
  return WebtoonPosition(best, fraction.toDouble());
}

/// مقدار التمرير اللازم لجعل موضع محفوظ عند أعلى النافذة:
/// [pageTopOnScreen] موضع أعلى الصفحة بالنسبة لأعلى النافذة
/// (سالب إن مرّت)، و[pageHeight] ارتفاعها الحالي.
double restoreDelta({
  required double pageTopOnScreen,
  required double pageHeight,
  required double offsetInPage,
}) =>
    pageTopOnScreen + offsetInPage.clamp(0.0, 1.0) * pageHeight;
