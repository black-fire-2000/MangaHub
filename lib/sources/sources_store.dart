import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'source.dart';

/// ملخص استيراد/تحديث مصادر من JSON.
class ImportSummary {
  final List<String> added;
  final List<String> updated;
  final int unchanged;
  const ImportSummary(this.added, this.updated, this.unchanged);
  bool get isEmpty => added.isEmpty && updated.isEmpty;
}

/// مخزن مصادر المستخدم: التطبيق يبدأ بلا أي مصدر، والمستخدم
/// يضيف مصادره بيده أو يستوردها بملف JSON. تُحفظ محليًا فقط.
class UserSourcesNotifier extends Notifier<List<SourceConfig>> {
  static const _key = 'userSourcesJsonV1';
  SharedPreferences? _prefs;

  @override
  List<SourceConfig> build() {
    _load();
    return const [];
  }

  Future<void> _load() async {
    final p = _prefs = await SharedPreferences.getInstance();
    final raw = p.getString(_key);
    if (raw == null || raw.isEmpty) return;
    try {
      // ترحيل: حذف المصادر الميتة المعطلة نهائيًا من جهاز المستخدم.
      const dead = {'hijala', 'area', 'mangarose', 'dilar'};
      final loaded =
          parseSourcesJson(raw).where((c) => !dead.contains(c.id)).toList();
      state = loaded;
      await _save();
    } catch (_) {
      state = const [];
    }
  }

  Future<void> _save() async {
    final p = _prefs ??= await SharedPreferences.getInstance();
    await p.setString(_key, exportJson());
  }

  List<SourceConfig> get current => state;

  SourceConfig? byId(String id) {
    for (final c in state) {
      if (c.id == id) return c;
    }
    return null;
  }

  void addOrUpdate(SourceConfig config) {
    final list = List<SourceConfig>.from(state);
    final i = list.indexWhere((c) => c.id == config.id);
    if (i >= 0) {
      list[i] = config;
    } else {
      list.add(config);
    }
    state = list;
    _save();
  }

  void remove(String id) {
    state = state.where((c) => c.id != id).toList();
    _save();
  }

  void setEnabled(String id, bool enabled) {
    state = [
      for (final c in state) c.id == id ? c.copyWith(enabled: enabled) : c
    ];
    _save();
  }

  /// تصدير مصادر المستخدم كملف JSON مرقّم الإصدار.
  String exportJson() => const JsonEncoder.withIndent('  ').convert({
        'schemaVersion': 1,
        'app': 'mangahub-sources',
        'sources': [for (final c in state) c.toJson()],
      });

  /// معاينة استيراد: ما سيُضاف وما سيُحدّث، دون تطبيق.
  ImportSummary previewImport(List<SourceConfig> incoming) {
    final added = <String>[];
    final updated = <String>[];
    var unchanged = 0;
    for (final inc in incoming) {
      final existing = byId(inc.id);
      if (existing == null) {
        added.add(inc.name);
      } else if (jsonEncode(existing.toJson()) !=
          jsonEncode(inc.toJson())) {
        updated.add(inc.name);
      } else {
        unchanged++;
      }
    }
    return ImportSummary(added, updated, unchanged);
  }

  /// تطبيق استيراد: الجديد يُضاف، والموجود بنفس id يُحدّث.
  ImportSummary applyImport(List<SourceConfig> incoming) {
    final summary = previewImport(incoming);
    final list = List<SourceConfig>.from(state);
    for (final inc in incoming) {
      final i = list.indexWhere((c) => c.id == inc.id);
      if (i >= 0) {
        // احتفظ بتفعيل/تعطيل المستخدم الحالي عند التحديث.
        list[i] = inc.copyWith(enabled: list[i].enabled);
      } else {
        list.add(inc);
      }
    }
    state = list;
    _save();
    return summary;
  }

  /// استبدال كامل (من مزامنة سحابية اختيارية).
  void replaceAll(List<SourceConfig> sources) {
    state = sources;
    _save();
  }
}

final userSourcesProvider =
    NotifierProvider<UserSourcesNotifier, List<SourceConfig>>(
        UserSourcesNotifier.new);

/// تحليل ملف مصادر JSON: يقبل {schemaVersion, sources:[...]}
/// أو قائمة مباشرة [...] أو مصدرًا واحدًا {...}.
List<SourceConfig> parseSourcesJson(String text) {
  final data = jsonDecode(text);
  final List<dynamic> rawList;
  if (data is Map && data['sources'] is List) {
    final schema = (data['schemaVersion'] as num?)?.toInt() ?? 1;
    if (schema > 1) {
      throw FormatException('schemaVersion $schema غير مدعوم بعد');
    }
    rawList = data['sources'] as List;
  } else if (data is List) {
    rawList = data;
  } else if (data is Map) {
    rawList = [data];
  } else {
    throw const FormatException('ملف مصادر غير صالح');
  }
  final out = <SourceConfig>[];
  final seen = <String>{};
  for (final raw in rawList) {
    if (raw is! Map) continue;
    final config =
        SourceConfig.fromJson(Map<String, dynamic>.from(raw));
    if (!config.isValid || !seen.add(config.id)) continue;
    if (const {'hijala', 'area', 'mangarose', 'dilar'}.contains(config.id)) continue;
    out.add(config);
  }
  if (out.isEmpty) {
    throw const FormatException('لا مصادر صالحة في الملف');
  }
  return out;
}
