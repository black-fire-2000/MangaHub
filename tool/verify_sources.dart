// ignore_for_file: avoid_print
// أداة تحقق حي من المصادر بمحرك التطبيق نفسه (لا تُشحن في APK):
// dart run tool/verify_sources.dart <candidates.json> [query]
// كل مرشح: بحث -> تفاصيل أول نتيجة (فصول) -> صفحات أول فصل.
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:mangahub/sources/api_sources.dart';
import 'package:mangahub/sources/html_source.dart';
import 'package:mangahub/sources/source.dart';

Future<void> main(List<String> args) async {
  final file = File(args[0]);
  final query = args.length > 1 ? args[1] : 'solo leveling';
  final data = jsonDecode(await file.readAsString());
  final list = (data is Map ? data['sources'] : data) as List;
  final dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 15),
    headers: {'User-Agent': kUserAgent},
  ));
  for (final raw in list) {
    final config =
        SourceConfig.fromJson(Map<String, dynamic>.from(raw as Map));
    final source = config.engine == SourceEngineType.api
        ? ApiSource(config, dio)
        : HtmlSource(config, dio);
    final sw = Stopwatch()..start();
    try {
      final results = await source.search(query).timeout(
          const Duration(seconds: 90));
      if (results.isEmpty) {
        print('${config.id}: FAIL search empty (${sw.elapsed.inSeconds}s)');
        continue;
      }
      final details = await source
          .details(results.first)
          .timeout(const Duration(seconds: 120));
      if (details.chapters.isEmpty) {
        print('${config.id}: FAIL no chapters for "${results.first.title}" '
            '${results.first.url} (search ${results.length})');
        continue;
      }
      final pages = await source
          .pages(details.chapters.first)
          .timeout(const Duration(seconds: 90));
      print('${config.id}: OK search=${results.length} top=${results.take(3).map((r) => r.title).join(' | ')} '
          '"${results.first.title}" chapters=${details.chapters.length} '
          'chTop=${details.chapters.take(2).map((c) => '${c.title}#${c.number}').join(' | ')} pages=${pages.length} firstPage=${pages.isEmpty ? '-' : pages.first} '
          '(${sw.elapsed.inSeconds}s)');
    } catch (e) {
      print('${config.id}: FAIL $e (${sw.elapsed.inSeconds}s)');
    }
  }
  exit(0);
}
