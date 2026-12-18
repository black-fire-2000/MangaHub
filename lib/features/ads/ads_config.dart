/// إعدادات إعلانات Start.io (v1.4.0) — قابلة للضبط عن بُعد من
/// ads.json في مستودع GitHub: إيقاف كلي، وضع اختبار، App ID،
/// وتفعيل البانر/المكافأة. بلا App ID صالح لا تعمل أي إعلانات.
class AdsConfig {
  final bool enabled;
  final bool testMode;
  final String appId;
  final bool banner;
  final bool rewarded;

  const AdsConfig({
    this.enabled = true,
    this.testMode = false, // إعلانات حقيقية — أُثبت الدمج ببانر الاختبار على جهاز أحمد
    this.appId = '211418890',
    this.banner = true,
    this.rewarded = true,
  });

  /// الافتراضي المدمج: App ID الحقيقي من بوابة Start.io لأحمد.
  static const defaults = AdsConfig();

  static const configUrl =
      'https://raw.githubusercontent.com/black-fire-2000/MangaHub/main/ads.json';

  bool get appIdValid => RegExp(r'^\d{5,}$').hasMatch(appId.trim());
  bool get active => enabled && appIdValid;
  bool get bannerActive => active && banner;
  bool get rewardedActive => active && rewarded;

  factory AdsConfig.fromJson(Map<String, dynamic> j) {
    bool b(String k, bool d) => j[k] is bool ? j[k] as bool : d;
    return AdsConfig(
      enabled: b('enabled', defaults.enabled),
      testMode: b('testMode', defaults.testMode),
      appId: (j['appId'] ?? defaults.appId).toString().trim(),
      banner: b('banner', defaults.banner),
      rewarded: b('rewarded', defaults.rewarded),
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'testMode': testMode,
        'appId': appId,
        'banner': banner,
        'rewarded': rewarded,
      };
}

/// مكافأة المشاهدة الاختيارية: إخفاء البانر 24 ساعة.
const kRewardHideDuration = Duration(hours: 24);

bool bannerHidden(int hiddenUntilMs, DateTime now) =>
    hiddenUntilMs > now.millisecondsSinceEpoch;

int rewardHiddenUntil(DateTime now) =>
    now.add(kRewardHideDuration).millisecondsSinceEpoch;
