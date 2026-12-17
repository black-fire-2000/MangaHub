// تدوير النسخ الاحتياطية (v1.3.2): الاحتفاظ بعدد يختاره
// المستخدم وحذف الأقدم تلقائيًا بعد كل نسخة تلقائية جديدة.

/// أسماء نسخ مانجا هاب فقط هي الخاضعة للتدوير — أي ملف آخر
/// في مجلد المستخدم لا يُمس أبدًا.
bool isMangaHubBackupName(String name) =>
    name.startsWith('mangahub-backup-') && name.endsWith('.json');

/// اختيار النسخ الواجب حذفها: [namesNewestFirst] مرتبة الأحدث
/// أولًا (أسماء النسخ تحمل طابعًا زمنيًا قابلًا للفرز)،
/// و[keep] عدد يُحتفظ به (0 أو أقل = بلا حد، لا حذف).
List<String> backupsToDelete(List<String> namesNewestFirst, int keep) {
  if (keep <= 0) return const [];
  final backups = namesNewestFirst.where(isMangaHubBackupName).toList();
  if (backups.length <= keep) return const [];
  return backups.sublist(keep);
}

/// فرز أسماء النسخ الأحدث أولًا اعتمادًا على الطابع الزمني في
/// الاسم (mangahub-backup-YYYYMMDD-HHMM...).
List<String> sortBackupsNewestFirst(Iterable<String> names) {
  final list = names.where(isMangaHubBackupName).toList()
    ..sort((a, b) => b.compareTo(a));
  return list;
}
