import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ads_config.dart';

/// طبقة إعلانات خفيفة (Start.io): بانر صغير منهار حتى يتحمّل،
/// في الشاشات الرئيسية فقط (لا يظهر في القارئ أبدًا)، ومكافأة
/// اختيارية بزر صريح. لا Interstitial ولا Splash ولا Return —
/// معطّلة في إعدادات SDK الأصلية نفسها.
class AdsService {
  AdsService._();
  static final instance = AdsService._();

  static const _channel = MethodChannel('mangahub/ads');
  // v2: إبطال كاش v1.4.2 الذي قد يحمل testMode=true.
  static const _cacheKey = 'adsConfigCacheV2';
  static const _hiddenUntilKey = 'adsBannerHiddenUntil';

  final config = ValueNotifier<AdsConfig?>(null);
  final bannerLoaded = ValueNotifier<bool>(false);
  final bannerHiddenUntil = ValueNotifier<int>(0);
  bool _started = false;
  final nativeReady = ValueNotifier<bool>(false);
  bool get _nativeReady => nativeReady.value;
  /// آخر نتيجة طلب بانر: loaded/failed/'' (تظهر في الإعدادات).
  final lastBannerResult = ValueNotifier<String>('');
  /// سبب فشل SDK الحقيقي كما يرجع من Start.io (يظهر في الإعدادات).
  final lastAdsDetail = ValueNotifier<String>('');

  bool get _isPlayFlavor =>
      const String.fromEnvironment('FLUTTER_APP_FLAVOR') == 'play';

  bool get showBanner {
    final c = config.value;
    return !_isPlayFlavor &&
        c != null &&
        c.bannerActive &&
        !bannerHidden(bannerHiddenUntil.value, DateTime.now());
  }

  Future<void> start(Dio dio) async {
    if (_started || _isPlayFlavor) return;
    _started = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'bannerLoaded') {
        bannerLoaded.value = true;
        lastBannerResult.value = 'loaded';
      }
      if (call.method == 'bannerFailed') {
        bannerLoaded.value = false;
        lastBannerResult.value = 'failed';
        lastAdsDetail.value = '${call.arguments ?? ''}';
      }
      if (call.method == 'rewardedFailed') {
        lastAdsDetail.value = 'rewarded: ${call.arguments ?? ''}';
      }
      return null;
    });
    final prefs = await SharedPreferences.getInstance();
    bannerHiddenUntil.value = prefs.getInt(_hiddenUntilKey) ?? 0;
    var cfg = AdsConfig.defaults;
    final cached = prefs.getString(_cacheKey);
    if (cached != null) {
      try {
        cfg = AdsConfig.fromJson(
            Map<String, dynamic>.from(jsonDecode(cached) as Map));
      } catch (_) {}
    }
    // تحديث عن بُعد من GitHub (مفتاح إيقاف/اختبار/معرفات بلا تحديث تطبيق).
    try {
      final res = await dio
          .get<dynamic>(AdsConfig.configUrl,
              options: Options(
                  responseType: ResponseType.json,
                  receiveTimeout: const Duration(seconds: 8)))
          .timeout(const Duration(seconds: 10));
      if (res.data is Map) {
        cfg = AdsConfig.fromJson(Map<String, dynamic>.from(res.data as Map));
        await prefs.setString(_cacheKey, jsonEncode(cfg.toJson()));
      }
    } catch (_) {
      // بلا شبكة: الكاش أو الافتراضي المدمج.
    }
    // التهيئة قبل نشر الإعدادات: إنشاء Banner قبل init كان يجعله
    // يفشل صامتًا ولا يعيد المحاولة (سبب غياب البانر في v1.4.0).
    if (cfg.active) {
      try {
        final res = await _channel.invokeMethod<dynamic>('init', {
          'appId': cfg.appId,
          'testMode': cfg.testMode,
        });
        final ok = res is Map ? res['ok'] == true : res == true;
        if (res is Map) lastAdsDetail.value = '${res['detail'] ?? ''}';
        nativeReady.value = ok;
        if (!ok) lastBannerResult.value = 'init-failed';
      } catch (e) {
        lastBannerResult.value = 'init-failed';
        lastAdsDetail.value = '$e';
      }
    }
    config.value = cfg;
  }

  /// مكافأة اختيارية: تُعرض فقط بضغطة المستخدم. ترجع true عند
  /// إكمال المشاهدة، وعندها يختفي البانر 24 ساعة.
  Future<bool> showRewarded() async {
    final c = config.value;
    if (c == null || !c.rewardedActive || !_nativeReady) return false;
    try {
      final completed =
          await _channel.invokeMethod<bool>('showRewarded') ?? false;
      if (completed) {
        final until = rewardHiddenUntil(DateTime.now());
        bannerHiddenUntil.value = until;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(_hiddenUntilKey, until);
      }
      return completed;
    } catch (_) {
      return false;
    }
  }
}

/// بانر منهار (1px) حتى يصل إعلان فعلي، ثم 50px فوق الشريط السفلي.
class AdsBanner extends StatelessWidget {
  const AdsBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final ads = AdsService.instance;
    return ValueListenableBuilder<AdsConfig?>(
      valueListenable: ads.config,
      builder: (context, cfg, _) => ValueListenableBuilder<int>(
        valueListenable: ads.bannerHiddenUntil,
        builder: (context, _, _) {
          if (!ads.showBanner) return const SizedBox.shrink();
          return ValueListenableBuilder<bool>(
            valueListenable: ads.nativeReady,
            builder: (context, ready, _) {
              if (!ready) return const SizedBox.shrink();
              // ارتفاع كامل 50px من البداية: الانهيار لـ1px كان يمنع
              // SDK من تحميل/عرض البانر ويخفي الفشل.
              return const SizedBox(
                height: 50,
                child: AndroidView(viewType: 'mangahub/banner'),
              );
            },
          );
        },
      ),
    );
  }
}
