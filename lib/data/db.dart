import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

part 'db.g.dart';

class MangaRows extends Table {
  TextColumn get key => text()(); // sourceId|url
  TextColumn get sourceId => text()();
  TextColumn get url => text()();
  TextColumn get title => text()();
  TextColumn get coverUrl => text().nullable()();
  BoolColumn get favourite => boolean().withDefault(const Constant(false))();
  IntColumn get totalReadingSeconds =>
      integer().withDefault(const Constant(0))();
  IntColumn get addedAt => integer().withDefault(const Constant(0))();
  BoolColumn get hidden => boolean().withDefault(const Constant(false))();
  TextColumn get genres => text().withDefault(const Constant(''))();
  RealColumn get personalRating => real().withDefault(const Constant(0))();
  TextColumn get personalReview => text().withDefault(const Constant(''))();
  IntColumn get lastKnownChapterAt =>
      integer().withDefault(const Constant(0))();
  @override
  Set<Column> get primaryKey => {key};
}

class ChapterRows extends Table {
  TextColumn get mangaKey => text()();
  TextColumn get url => text()();
  TextColumn get title => text()();
  RealColumn get number => real().withDefault(const Constant(0))();
  BoolColumn get read => boolean().withDefault(const Constant(false))();
  IntColumn get lastPage => integer().withDefault(const Constant(0))();
  IntColumn get totalPages => integer().withDefault(const Constant(0))();
  /// إزاحة داخل الصفحة 0..1 لاستعادة ويبتون دقيقة (v1.3.2).
  RealColumn get lastPageOffset => real().withDefault(const Constant(0))();
  TextColumn get downloadPath => text().nullable()();
  IntColumn get readAt => integer().withDefault(const Constant(0))();
  @override
  Set<Column> get primaryKey => {mangaKey, url};
}

/// نشاط قراءة يومي: أساس سلسلة الأيام والهدف الأسبوعي.
class ReadingDayRows extends Table {
  TextColumn get day => text()(); // yyyy-MM-dd بالتوقيت المحلي
  IntColumn get seconds => integer().withDefault(const Constant(0))();
  IntColumn get chaptersRead => integer().withDefault(const Constant(0))();
  @override
  Set<Column> get primaryKey => {day};
}

/// قوائم قراءة خاصة قابلة للمشاركة كملف.
class PlaylistRows extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  IntColumn get createdAt => integer().withDefault(const Constant(0))();
}

class PlaylistItemRows extends Table {
  IntColumn get playlistId => integer()();
  TextColumn get mangaKey => text()();
  TextColumn get sourceId => text()();
  TextColumn get url => text()();
  TextColumn get title => text()();
  TextColumn get coverUrl => text().nullable()();
  IntColumn get position => integer().withDefault(const Constant(0))();
  @override
  Set<Column> get primaryKey => {playlistId, mangaKey};
}

String readingDayKey(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class HistoryRows extends Table {
  TextColumn get mangaKey => text()();
  TextColumn get chapterUrl => text()();
  TextColumn get chapterTitle => text().withDefault(const Constant(''))();
  RealColumn get chapterNumber => real().withDefault(const Constant(0))();
  IntColumn get lastPage => integer().withDefault(const Constant(0))();
  IntColumn get totalPages => integer().withDefault(const Constant(0))();
  RealColumn get lastPageOffset => real().withDefault(const Constant(0))();
  IntColumn get lastReadAt => integer()();
  @override
  Set<Column> get primaryKey => {mangaKey};
}

class CategoryRows extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
}

class CategoryMangaRows extends Table {
  IntColumn get categoryId => integer()();
  TextColumn get mangaKey => text()();
  @override
  Set<Column> get primaryKey => {categoryId, mangaKey};
}

@DriftDatabase(tables: [
  MangaRows, ChapterRows, HistoryRows, CategoryRows, CategoryMangaRows,
  ReadingDayRows, PlaylistRows, PlaylistItemRows
])
class AppDb extends _$AppDb {
  AppDb() : super(_open());

  static LazyDatabase _open() {
    return LazyDatabase(() async {
      final dir = await getApplicationDocumentsDirectory();
      final file = File(p.join(dir.path, 'mangahub.sqlite'));
      return NativeDatabase.createInBackground(file);
    });
  }

  @override
  int get schemaVersion => 4;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.addColumn(mangaRows, mangaRows.hidden);
            await m.addColumn(mangaRows, mangaRows.genres);
            await m.addColumn(chapterRows, chapterRows.readAt);
            await m.createTable(readingDayRows);
          }
          if (from < 3) {
            await m.addColumn(mangaRows, mangaRows.personalRating);
            await m.addColumn(mangaRows, mangaRows.personalReview);
            await m.addColumn(mangaRows, mangaRows.lastKnownChapterAt);
            await m.createTable(playlistRows);
            await m.createTable(playlistItemRows);
          }
          if (from < 4) {
            await m.addColumn(chapterRows, chapterRows.lastPageOffset);
            await m.addColumn(historyRows, historyRows.lastPageOffset);
          }
        },
      );

  Future<void> upsertManga({
    required String key, required String sourceId, required String url,
    required String title, String? coverUrl, bool? favourite,
    List<String>? genres, bool? hidden,
  }) async {
    final existing =
        await (select(mangaRows)..where((t) => t.key.equals(key))).getSingleOrNull();
    await into(mangaRows).insertOnConflictUpdate(MangaRowsCompanion.insert(
      key: key, sourceId: sourceId, url: url, title: title,
      coverUrl: Value(coverUrl ?? existing?.coverUrl),
      favourite: Value(favourite ?? existing?.favourite ?? false),
      totalReadingSeconds: Value(existing?.totalReadingSeconds ?? 0),
      addedAt: Value(existing?.addedAt ??
          DateTime.now().millisecondsSinceEpoch),
      hidden: Value(hidden ?? existing?.hidden ?? false),
      genres: Value(genres != null && genres.isNotEmpty
          ? jsonEncode(genres)
          : (existing?.genres ?? '')),
      personalRating: Value(existing?.personalRating ?? 0),
      personalReview: Value(existing?.personalReview ?? ''),
      lastKnownChapterAt: Value(existing?.lastKnownChapterAt ?? 0),
    ));
  }

  Future<void> addReadingSeconds(String key, int seconds) async {
    if (seconds <= 0) return;
    await transaction(() async {
    final row =
        await (select(mangaRows)..where((t) => t.key.equals(key))).getSingleOrNull();
    if (row == null) return;
    await (update(mangaRows)..where((t) => t.key.equals(key))).write(
        MangaRowsCompanion(
            totalReadingSeconds: Value(row.totalReadingSeconds + seconds)));
    await _bumpReadingDay(seconds: seconds);
    });
  }

  Future<void> _bumpReadingDay({int seconds = 0, int chapters = 0}) async {
    final day = readingDayKey(DateTime.now());
    final existing = await (select(readingDayRows)
          ..where((t) => t.day.equals(day)))
        .getSingleOrNull();
    await into(readingDayRows).insertOnConflictUpdate(
        ReadingDayRowsCompanion.insert(
      day: day,
      seconds: Value((existing?.seconds ?? 0) + seconds),
      chaptersRead: Value((existing?.chaptersRead ?? 0) + chapters),
    ));
  }

  Stream<List<ReadingDayRow>> watchReadingDays() =>
      select(readingDayRows).watch();

  Future<void> setHidden(String key, bool hidden) =>
      (update(mangaRows)..where((t) => t.key.equals(key)))
          .write(MangaRowsCompanion(hidden: Value(hidden)));

  Stream<List<MangaRow>> watchHidden() =>
      (select(mangaRows)
            ..where((t) => t.hidden.equals(true))
            ..orderBy([(t) => OrderingTerm.desc(t.addedAt)]))
          .watch();

  Future<Set<String>> hiddenKeys() async {
    final rows = await (select(mangaRows)
          ..where((t) => t.hidden.equals(true)))
        .get();
    return rows.map((r) => r.key).toSet();
  }

  Stream<List<MangaRow>> watchFavourites() =>
      (select(mangaRows)
            ..where((t) =>
                t.favourite.equals(true) & t.hidden.equals(false))
            ..orderBy([(t) => OrderingTerm.desc(t.addedAt)]))
          .watch();

  Stream<List<HistoryRow>> watchHistory() =>
      (select(historyRows)
            ..orderBy([(t) => OrderingTerm.desc(t.lastReadAt)]))
          .watch();

  Stream<List<CategoryRow>> watchCategories() => select(categoryRows).watch();

  Stream<List<CategoryMangaRow>> watchCategoryLinks() =>
      select(categoryMangaRows).watch();

  Stream<List<MangaRow>> watchAllManga() => select(mangaRows).watch();

  Stream<List<ChapterRow>> watchDownloaded() =>
      (select(chapterRows)..where((t) => t.downloadPath.isNotNull())).watch();

  Future<MangaRow?> mangaByKey(String key) =>
      (select(mangaRows)..where((t) => t.key.equals(key))).getSingleOrNull();

  Future<HistoryRow?> historyFor(String key) =>
      (select(historyRows)..where((t) => t.mangaKey.equals(key)))
          .getSingleOrNull();

  Future<void> saveProgress({
    required String mangaKey, required String chapterUrl,
    required String chapterTitle, required double chapterNumber,
    required int lastPage, required int totalPages,
    double lastPageOffset = 0,
  }) =>
      transaction(() => _saveProgress(
          mangaKey: mangaKey,
          chapterUrl: chapterUrl,
          chapterTitle: chapterTitle,
          chapterNumber: chapterNumber,
          lastPage: lastPage,
          totalPages: totalPages,
          lastPageOffset: lastPageOffset));

  Future<void> _saveProgress({
    required String mangaKey, required String chapterUrl,
    required String chapterTitle, required double chapterNumber,
    required int lastPage, required int totalPages,
    double lastPageOffset = 0,
  }) async {
    await into(historyRows).insertOnConflictUpdate(HistoryRowsCompanion.insert(
      mangaKey: mangaKey, chapterUrl: chapterUrl,
      chapterTitle: Value(chapterTitle),
      chapterNumber: Value(chapterNumber),
      lastPage: Value(lastPage), totalPages: Value(totalPages),
      lastPageOffset: Value(lastPageOffset.clamp(0.0, 1.0)),
      lastReadAt: DateTime.now().millisecondsSinceEpoch,
    ));
    final existing = await chapterRow(mangaKey, chapterUrl);
    final nowRead = totalPages > 0 && lastPage >= totalPages - 1;
    final firstRead = nowRead && !(existing?.read ?? false);
    await into(chapterRows).insertOnConflictUpdate(ChapterRowsCompanion.insert(
      mangaKey: mangaKey, url: chapterUrl, title: chapterTitle,
      number: Value(chapterNumber),
      read: Value(nowRead || (existing?.read ?? false)),
      lastPage: Value(lastPage), totalPages: Value(totalPages),
      lastPageOffset: Value(lastPageOffset.clamp(0.0, 1.0)),
      downloadPath: Value(existing?.downloadPath),
      readAt: Value(firstRead
          ? DateTime.now().millisecondsSinceEpoch
          : (existing?.readAt ?? 0)),
    ));
    if (firstRead) await _bumpReadingDay(chapters: 1);
  }

  Future<ChapterRow?> chapterRow(String mangaKey, String url) =>
      (select(chapterRows)
            ..where((t) => t.mangaKey.equals(mangaKey) & t.url.equals(url)))
          .getSingleOrNull();

  /// الفئتان الافتراضيتان كما في صور أحمد، تُنشآن مرة واحدة.
  Future<void> ensureDefaultCategories() => transaction(() async {
        final existing = await select(categoryRows).get();
        if (existing.isNotEmpty) return;
        await into(categoryRows)
            .insert(CategoryRowsCompanion.insert(name: 'قراءة الآن'));
        await into(categoryRows)
            .insert(CategoryRowsCompanion.insert(name: 'قراءة لاحقًا'));
      });

  Future<int> addCategory(String name) =>
      into(categoryRows).insert(CategoryRowsCompanion.insert(name: name));

  Future<void> renameCategory(int id, String name) =>
      (update(categoryRows)..where((t) => t.id.equals(id)))
          .write(CategoryRowsCompanion(name: Value(name)));

  Future<void> deleteCategory(int id) => transaction(() async {
        await (delete(categoryMangaRows)
              ..where((t) => t.categoryId.equals(id)))
            .go();
        await (delete(categoryRows)..where((t) => t.id.equals(id))).go();
      });

  Future<void> setMangaInCategory(
      int categoryId, String mangaKey, bool inside) async {
    if (inside) {
      await into(categoryMangaRows).insertOnConflictUpdate(
          CategoryMangaRowsCompanion.insert(
              categoryId: categoryId, mangaKey: mangaKey));
    } else {
      await (delete(categoryMangaRows)
            ..where((t) =>
                t.categoryId.equals(categoryId) &
                t.mangaKey.equals(mangaKey)))
          .go();
    }
  }

  Future<void> setDownloadPath(
      String mangaKey, String url, String title, double number, String? path) async {
    final existing = await chapterRow(mangaKey, url);
    await into(chapterRows).insertOnConflictUpdate(ChapterRowsCompanion.insert(
      mangaKey: mangaKey, url: url, title: title, number: Value(number),
      read: Value(existing?.read ?? false),
      lastPage: Value(existing?.lastPage ?? 0),
      totalPages: Value(existing?.totalPages ?? 0),
      lastPageOffset: Value(existing?.lastPageOffset ?? 0),
      downloadPath: Value(path),
      readAt: Value(existing?.readAt ?? 0),
    ));
  }

  Future<void> setPersonalRating(String key, double rating, String review) =>
      (update(mangaRows)..where((t) => t.key.equals(key))).write(
          MangaRowsCompanion(
              personalRating: Value(rating),
              personalReview: Value(review)));

  Future<void> touchKnownChapters(String key) =>
      (update(mangaRows)..where((t) => t.key.equals(key))).write(
          MangaRowsCompanion(
              lastKnownChapterAt:
                  Value(DateTime.now().millisecondsSinceEpoch)));

  Stream<List<PlaylistRow>> watchPlaylists() =>
      (select(playlistRows)
            ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
          .watch();

  Stream<List<PlaylistItemRow>> watchPlaylistItems(int playlistId) =>
      (select(playlistItemRows)
            ..where((t) => t.playlistId.equals(playlistId))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .watch();

  Future<int> createPlaylist(String name) =>
      into(playlistRows).insert(PlaylistRowsCompanion.insert(
          name: name,
          createdAt: Value(DateTime.now().millisecondsSinceEpoch)));

  Future<void> renamePlaylist(int id, String name) =>
      (update(playlistRows)..where((t) => t.id.equals(id)))
          .write(PlaylistRowsCompanion(name: Value(name)));

  Future<void> deletePlaylist(int id) => transaction(() async {
        await (delete(playlistItemRows)
              ..where((t) => t.playlistId.equals(id)))
            .go();
        await (delete(playlistRows)..where((t) => t.id.equals(id))).go();
      });

  Future<void> addToPlaylist(int playlistId,
      {required String mangaKey,
      required String sourceId,
      required String url,
      required String title,
      String? coverUrl}) async {
    final items = await (select(playlistItemRows)
          ..where((t) => t.playlistId.equals(playlistId)))
        .get();
    await into(playlistItemRows).insertOnConflictUpdate(
        PlaylistItemRowsCompanion.insert(
      playlistId: playlistId,
      mangaKey: mangaKey,
      sourceId: sourceId,
      url: url,
      title: title,
      coverUrl: Value(coverUrl),
      position: Value(items.length),
    ));
  }

  Future<void> removeFromPlaylist(int playlistId, String mangaKey) =>
      (delete(playlistItemRows)
            ..where((t) =>
                t.playlistId.equals(playlistId) &
                t.mangaKey.equals(mangaKey)))
          .go();
}
