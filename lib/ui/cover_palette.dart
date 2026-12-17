import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:typed_data';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:material_ui/material_ui.dart';

import 'widgets.dart' show calmBlue;

/// لوحة ألوان صفحة العمل المستخرجة من صورة الغلاف (v1.3.1):
/// خلفية داكنة ملوّنة بدرجة الغلاف وزر بلون باستيل منه، كما في
/// لقطات أحمد (غلاف أحمر ← خلفية محمرة وزر وردي، أزرق ← زر أزرق
/// فاتح، محايد ← زر أبيض). عند فشل الاستخراج ترجع الهوية الزرقاء.
class CoverPalette {
  final Color seed;
  final Color backgroundTop;
  final Color backgroundBottom;
  final Color accent; // لون الأزرار والتمييز
  final Color onAccent; // نص فوق accent
  final bool fromCover;

  const CoverPalette({
    required this.seed,
    required this.backgroundTop,
    required this.backgroundBottom,
    required this.accent,
    required this.onAccent,
    required this.fromCover,
  });

  /// الهوية الزرقاء الافتراضية عند غياب غلاف أو فشل الاستخراج.
  factory CoverPalette.fallback(bool dark) {
    final seed = calmBlue;
    return CoverPalette(
      seed: seed,
      backgroundTop:
          dark ? const Color(0xFF0B2A4A) : const Color(0xFFDCEEFF),
      backgroundBottom:
          dark ? const Color(0xFF05070C) : const Color(0xFFF2F2F7),
      accent: seed,
      onAccent: Colors.white,
      fromCover: false,
    );
  }

  /// بناء اللوحة من بذرة لونية واحدة مع ضبط الإضاءة لقابلية القراءة.
  factory CoverPalette.fromSeed(Color seed, bool dark,
      {bool neutral = false}) {
    final hsl = HSLColor.fromColor(seed);
    if (neutral) {
      // غلاف محايد (بني/رمادي): خلفية دافئة خفيفة وزر أبيض/داكن
      // كما في لقطة الغلاف البني، دون صبغة صارخة.
      return CoverPalette(
        seed: seed,
        backgroundTop: HSLColor.fromAHSL(
                1, hsl.hue, math.min(hsl.saturation, 0.35),
                dark ? 0.13 : 0.92)
            .toColor(),
        backgroundBottom: HSLColor.fromAHSL(
                1, hsl.hue, math.min(hsl.saturation, 0.30),
                dark ? 0.045 : 0.96)
            .toColor(),
        accent: dark ? const Color(0xFFF5F2EE) : const Color(0xFF2B2622),
        onAccent: dark ? const Color(0xFF241E1A) : Colors.white,
        fromCover: true,
      );
    }
    final sat = hsl.saturation.clamp(0.45, 0.9);
    return CoverPalette(
      seed: seed,
      backgroundTop:
          HSLColor.fromAHSL(1, hsl.hue, sat * 0.75, dark ? 0.12 : 0.90)
              .toColor(),
      backgroundBottom:
          HSLColor.fromAHSL(1, hsl.hue, sat * 0.65, dark ? 0.04 : 0.96)
              .toColor(),
      // في الداكن زر باستيل فاتح بنص داكن (كما اللقطات)، وفي الفاتح
      // زر مشبع بنص أبيض — تباين مضمون في الحالتين.
      accent: HSLColor.fromAHSL(1, hsl.hue, sat, dark ? 0.76 : 0.42)
          .toColor(),
      onAccent: dark
          ? HSLColor.fromAHSL(1, hsl.hue, sat, 0.16).toColor()
          : Colors.white,
      fromCover: true,
    );
  }
}

/// اختيار اللون المهيمن الحيوي من بكسلات RGBA خام — دالة نقية
/// قابلة للاختبار. ترجع (البذرة، هل الغلاف محايد؟) أو null إن
/// لم توجد بكسلات صالحة كافية.
(Color, bool)? dominantCoverColor(List<int> rgba,
    {int stride = 4}) {
  if (rgba.length < 4) return null;
  // 24 سلة درجة لون، وزنها التشبع × قرب الإضاءة من المنتصف.
  final hueWeight = List<double>.filled(24, 0);
  final hueR = List<double>.filled(24, 0);
  final hueG = List<double>.filled(24, 0);
  final hueB = List<double>.filled(24, 0);
  var neutralWeight = 0.0;
  var nR = 0.0, nG = 0.0, nB = 0.0;
  var sampled = 0;
  final step = math.max(1, stride) * 4;
  for (var i = 0; i + 3 < rgba.length; i += step) {
    final a = rgba[i + 3];
    if (a < 200) continue;
    final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
    final hsl = HSLColor.fromColor(Color.fromARGB(255, r, g, b));
    // تجاهل الأسود والأبيض الصرفين؛ لا يمثلان هوية الغلاف.
    if (hsl.lightness < 0.04 || hsl.lightness > 0.97) continue;
    sampled++;
    final lightFactor = 1 - (hsl.lightness - 0.5).abs() * 1.2;
    if (hsl.saturation < 0.18) {
      final w = 0.35 * lightFactor;
      neutralWeight += w;
      nR += r * w;
      nG += g * w;
      nB += b * w;
      continue;
    }
    final bin = (hsl.hue / 15).floor() % 24;
    final w = hsl.saturation * hsl.saturation * lightFactor;
    hueWeight[bin] += w;
    hueR[bin] += r * w;
    hueG[bin] += g * w;
    hueB[bin] += b * w;
  }
  if (sampled < 40) return null;
  var best = -1;
  var bestW = 0.0;
  for (var i = 0; i < 24; i++) {
    // جمع الجيران حتى لا تنقسم الدرجة الواحدة على سلتين.
    final w = hueWeight[i] +
        hueWeight[(i + 1) % 24] * 0.5 +
        hueWeight[(i + 23) % 24] * 0.5;
    if (w > bestW) {
      bestW = w;
      best = i;
    }
  }
  // محايد إن غلبت البكسلات عديمة التشبع بوضوح.
  if (best < 0 || neutralWeight > bestW * 2.2) {
    if (neutralWeight <= 0) return null;
    return (
      Color.fromARGB(255, (nR / neutralWeight).round().clamp(0, 255),
          (nG / neutralWeight).round().clamp(0, 255),
          (nB / neutralWeight).round().clamp(0, 255)),
      true
    );
  }
  final w = hueWeight[best];
  if (w <= 0) return null;
  return (
    Color.fromARGB(255, (hueR[best] / w).round().clamp(0, 255),
        (hueG[best] / w).round().clamp(0, 255),
        (hueB[best] / w).round().clamp(0, 255)),
    false
  );
}

/// استخراج لوحة من بايتات صورة (JPEG/PNG/WebP) عبر فكّ ترميز
/// Flutter نفسه مصغّرة — بلا حزمة إضافية وبلا فكّ كامل الحجم.
Future<CoverPalette?> paletteFromImageBytes(
    Uint8List bytes, bool dark) async {
  try {
    final codec = await ui.instantiateImageCodec(bytes,
        targetWidth: 64, targetHeight: 96);
    final frame = await codec.getNextFrame();
    final data =
        await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
    frame.image.dispose();
    codec.dispose();
    if (data == null) return null;
    final picked = dominantCoverColor(data.buffer.asUint8List());
    if (picked == null) return null;
    return CoverPalette.fromSeed(picked.$1, dark, neutral: picked.$2);
  } catch (_) {
    return null;
  }
}

final _paletteCache = <String, CoverPalette?>{};

/// لوحة غلاف من رابط (كاش الصور نفسه) أو ملف محلي، مع كاش ذاكرة
/// محدود. null عند أي فشل — المستدعي يستخدم الهوية الزرقاء.
Future<CoverPalette?> coverPaletteFor(String? coverUrl, bool dark,
    {Map<String, String>? headers}) async {
  if (coverUrl == null || coverUrl.isEmpty) return null;
  final cacheKey = '$dark|$coverUrl';
  if (_paletteCache.containsKey(cacheKey)) return _paletteCache[cacheKey];
  CoverPalette? palette;
  try {
    final Uint8List bytes;
    if (coverUrl.startsWith('http')) {
      final file = await DefaultCacheManager()
          .getSingleFile(coverUrl, headers: headers)
          .timeout(const Duration(seconds: 12));
      bytes = await file.readAsBytes();
    } else {
      bytes = await File(coverUrl).readAsBytes();
    }
    if (bytes.isNotEmpty && bytes.length < 12 * 1024 * 1024) {
      palette = await paletteFromImageBytes(bytes, dark);
    }
  } catch (_) {
    palette = null;
  }
  if (_paletteCache.length > 60) _paletteCache.clear();
  _paletteCache[cacheKey] = palette;
  return palette;
}
