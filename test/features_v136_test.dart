import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('v1.3.6: لا إشعار نظام عن صحة المصادر إطلاقًا', () {
    final features = File('lib/ui/features_ui.dart').readAsStringSync();
    expect(features.contains('تنبيه مصادر مانجا هاب'), isFalse);
    expect(features.contains('Sources needing attention'), isFalse);
    // فحص الصحة نفسه باقٍ وحالته داخل التطبيق.
    expect(features.contains('runSourceHealthCheck'), isTrue);
  });

  test('v1.3.6: تنظيف الإشعارات القائمة من هذا النوع عند التشغيل', () {
    final main = File('lib/main.dart').readAsStringSync();
    expect(main.contains('cancelSourceAlerts'), isTrue);
    final kt = File(
            'android/app/src/main/kotlin/com/ahmed/mangahub/MainActivity.kt')
        .readAsStringSync();
    expect(kt.contains('cancelSourceAlerts'), isTrue);
  });
}
