import 'package:flutter_test/flutter_test.dart';
import 'package:mangahub/features/ads/ads_config.dart';

void main() {
  group('إعدادات Start.io (v1.4.0)', () {
    test('الافتراضي v1.4.2: App ID الحقيقي ووضع اختبار مؤقت لإثبات الدمج', () {
      expect(AdsConfig.defaults.appId, '211418890');
      expect(AdsConfig.defaults.testMode, isFalse);
      expect(AdsConfig.defaults.bannerActive, isTrue);
      expect(AdsConfig.defaults.rewardedActive, isTrue);
    });
    test('مفتاح الإيقاف عن بُعد يعطّل كل شيء', () {
      final c = AdsConfig.fromJson({'enabled': false, 'appId': '211418890'});
      expect(c.active, isFalse);
      expect(c.bannerActive, isFalse);
      expect(c.rewardedActive, isFalse);
    });
    test('وضع الاختبار وApp ID غير صالح', () {
      final t = AdsConfig.fromJson({'testMode': true, 'appId': '205489527'});
      expect(t.testMode, isTrue);
      expect(t.active, isTrue);
      final bad = AdsConfig.fromJson({'appId': 'YOUR_APP_ID'});
      expect(bad.active, isFalse);
      final empty = AdsConfig.fromJson({'appId': ''});
      expect(empty.active, isFalse);
    });
    test('بانر ومكافأة منفصلان', () {
      final c = AdsConfig.fromJson({'banner': false});
      expect(c.bannerActive, isFalse);
      expect(c.rewardedActive, isTrue);
    });
    test('مكافأة المشاهدة تخفي البانر 24 ساعة', () {
      final now = DateTime(2026, 12, 18, 12);
      final until = rewardHiddenUntil(now);
      expect(bannerHidden(until, now.add(const Duration(hours: 23))), isTrue);
      expect(bannerHidden(until, now.add(const Duration(hours: 25))), isFalse);
    });
  });
}
