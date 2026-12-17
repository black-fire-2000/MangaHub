import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../core/settings.dart';
import '../main.dart' show dbProvider;
import '../sources/engine.dart';
import '../sources/sources_store.dart';
import 'screens.dart' show openDetail;
import 'widgets.dart';

/// «البحث عن متشابه» (v1.3.1): بحث باسم العمل في كل المصادر
/// المفعّلة، النتائج مجمعة بمصدرها وأيقونته، وفشل مصدر يظهر
/// كشارة صريحة دون إسقاط الباقي.
class SimilarSearchScreen extends ConsumerStatefulWidget {
  final MangaItem item;
  const SimilarSearchScreen({super.key, required this.item});
  @override
  ConsumerState<SimilarSearchScreen> createState() =>
      _SimilarSearchScreenState();
}

class _SimilarSearchScreenState
    extends ConsumerState<SimilarSearchScreen> {
  final List<SimilarGroup> _groups = [];
  StreamSubscription<SimilarGroup>? _sub;
  bool _loading = true;
  int _totalSources = 0;
  Set<String> _hiddenKeys = const {};

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    _hiddenKeys = await ref.read(dbProvider).hiddenKeys();
    if (!mounted) return;
    final engine = ref.read(engineProvider);
    _totalSources =
        engine.userSources.where((c) => c.enabled).length;
    setState(() {
      _groups.clear();
      _loading = true;
    });
    await _sub?.cancel();
    _sub = engine
        .searchSimilarAll(widget.item.title,
            excludeKey: widget.item.key)
        .listen(
      (group) {
        if (!mounted) return;
        setState(() {
          _groups.add(SimilarGroup(
            group.config,
            group.items
                .where((it) => !_hiddenKeys.contains(it.key))
                .toList(),
            failure: group.failure,
            shortenedQuery: group.shortenedQuery,
          ));
        });
      },
      onDone: () {
        if (mounted) setState(() => _loading = false);
      },
      onError: (_) {
        if (mounted) setState(() => _loading = false);
      },
    );
    if (_totalSources == 0 && mounted) {
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S(ref.watch(settingsProvider).arabic);
    final withResults =
        _groups.where((g) => g.items.isNotEmpty).toList()
          ..sort((a, b) {
            // مصدر فيه تطابق تام أولًا، ثم الأكثر نتائج.
            final q = widget.item.title.trim().toLowerCase();
            bool exact(SimilarGroup g) => g.items
                .any((it) => it.title.trim().toLowerCase() == q);
            final ea = exact(a) ? 0 : 1;
            final eb = exact(b) ? 0 : 1;
            if (ea != eb) return ea.compareTo(eb);
            return b.items.length.compareTo(a.items.length);
          });
    final failed = _groups.where((g) => g.failed).toList();
    final emptyOk =
        _groups.where((g) => !g.failed && g.items.isEmpty).length;
    final totalResults =
        withResults.fold<int>(0, (a, g) => a + g.items.length);
    return Scaffold(
      body: GlowBackground(
        child: SafeArea(
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Row(children: [
                IconButton(
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: () => Navigator.pop(context),
                ),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            s.ar
                                ? 'البحث عن متشابه'
                                : 'Find similar',
                            style: const TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w800)),
                        Text(
                          s.ar
                              ? '«${widget.item.title}» في كل مصادرك المفعّلة'
                              : '"${widget.item.title}" across your enabled sources',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 13,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurface
                                  .withValues(alpha: 0.65)),
                        ),
                      ]),
                ),
                IconButton(
                  icon: const Icon(Icons.refresh_rounded),
                  tooltip: s.ar ? 'إعادة البحث' : 'Search again',
                  onPressed: _loading ? null : _start,
                ),
              ]),
            ),
            if (_loading)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                child: Column(children: [
                  LinearProgressIndicator(
                    value: _totalSources == 0
                        ? null
                        : (_groups.length / _totalSources)
                            .clamp(0.0, 1.0),
                    minHeight: 5,
                    backgroundColor: calmBlue.withValues(alpha: 0.15),
                    valueColor: AlwaysStoppedAnimation(calmBlue),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    s.ar
                        ? 'جارٍ البحث… ${_groups.length} من $_totalSources مصدر'
                        : 'Searching… ${_groups.length} of $_totalSources sources',
                    style: const TextStyle(fontSize: 13),
                  ),
                ]),
              ),
            Expanded(
              child: _totalSources == 0
                  ? EmptyState(
                      icon: Icons.travel_explore_rounded,
                      text: s.ar
                          ? 'لا مصادر مفعّلة — فعّل مصدرًا من الاستكشاف أولًا'
                          : 'No enabled sources — enable one in Explore first')
                  : (!_loading && totalResults == 0)
                      ? EmptyState(
                          icon: Icons.search_off_rounded,
                          text: s.ar
                              ? 'لم أجد «${widget.item.title}» في أي مصدر مفعّل'
                              : 'Not found in any enabled source')
                      : ListView(
                          physics: const BouncingScrollPhysics(),
                          padding:
                              const EdgeInsets.fromLTRB(16, 10, 16, 40),
                          children: [
                            for (final group in withResults) ...[
                              _groupHeader(s, group),
                              const SizedBox(height: 10),
                              GridView.builder(
                                shrinkWrap: true,
                                physics:
                                    const NeverScrollableScrollPhysics(),
                                gridDelegate:
                                    const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 3,
                                  crossAxisSpacing: 12,
                                  mainAxisSpacing: 16,
                                  childAspectRatio: 0.52,
                                ),
                                itemCount: group.items.length,
                                itemBuilder: (_, i) => MangaCard(
                                  item: group.items[i],
                                  onTap: () => openDetail(
                                      context, group.items[i]),
                                ),
                              ),
                              const SizedBox(height: 22),
                            ],
                            if (failed.isNotEmpty) ...[
                              Text(
                                  s.ar
                                      ? 'مصادر تعذّر البحث فيها'
                                      : 'Sources that could not be searched',
                                  style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800)),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final g in failed)
                                    Container(
                                      padding:
                                          const EdgeInsets.symmetric(
                                              horizontal: 12,
                                              vertical: 8),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFFF9F0A)
                                            .withValues(alpha: 0.14),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                      child: Row(
                                          mainAxisSize:
                                              MainAxisSize.min,
                                          children: [
                                            SourceIcon(
                                                config: g.config,
                                                size: 20),
                                            const SizedBox(width: 7),
                                            Text(
                                              '${g.config.name} — ${switch (g.failure) {
                                                'captcha' => s.captchaNeeded,
                                                'timeout' => s.ar
                                                    ? 'انتهت المهلة'
                                                    : 'Timed out',
                                                _ => s.sourceDown,
                                              }}',
                                              style: const TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight:
                                                      FontWeight.w600),
                                            ),
                                          ]),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 16),
                            ],
                            if (!_loading && emptyOk > 0)
                              Text(
                                s.ar
                                    ? '$emptyOk مصدر بحث بنجاح ولم يجد العمل'
                                    : '$emptyOk sources searched fine with no match',
                                style: TextStyle(
                                    fontSize: 13,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurface
                                        .withValues(alpha: 0.6)),
                              ),
                          ],
                        ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _groupHeader(S s, SimilarGroup group) {
    final config = ref
        .watch(userSourcesProvider)
        .where((c) => c.id == group.config.id)
        .firstOrNull;
    return Row(children: [
      SourceIcon(config: config ?? group.config, size: 38),
      const SizedBox(width: 11),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(group.config.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 16.5, fontWeight: FontWeight.w800)),
            if (group.shortenedQuery != null)
              Text(
                  s.ar
                      ? 'بالعنوان المختصر «${group.shortenedQuery}»'
                      : 'Via shortened title “${group.shortenedQuery}”',
                  style: TextStyle(
                      fontSize: 12, color: Colors.grey.shade500)),
          ],
        ),
      ),
      Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: calmBlue.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          s.ar
              ? '${group.items.length} نتيجة'
              : '${group.items.length} results',
          style: TextStyle(
              color: calmBlue,
              fontSize: 12,
              fontWeight: FontWeight.w700),
        ),
      ),
    ]);
  }
}
