import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

/// قفل التطبيق برقم سري PIN + كود استرجاع.
/// يُحفظ تجزئة SHA-256 مملّحة فقط — الرقم نفسه لا يُحفظ أبدًا،
/// ولا يدخل النسخة الاحتياطية حتى لا يُقفل المستخدم خارج هاتفه الجديد.
class AppLockService {
  static const _pinHashKey = 'lock_pin_hash';
  static const _pinSaltKey = 'lock_pin_salt';
  static const _recoveryHashKey = 'lock_recovery_hash';
  static const _recoverySaltKey = 'lock_recovery_salt';
  static const _failCountKey = 'lock_fail_count';
  static const _lockedUntilKey = 'lock_locked_until';
  static const _pinLengthKey = 'lock_pin_length';

  /// PIN من 4 إلى 8 أرقام (v1.3.2)؛ الأطول أقوى ويُشجَّع في
  /// الواجهة. PIN الحالي (4 أرقام) يبقى صالحًا كما هو.
  static const int minPinLength = 4;
  static const int maxPinLength = 8;
  static bool isValidPinFormat(String pin) =>
      pin.length >= minPinLength &&
      pin.length <= maxPinLength &&
      RegExp(r'^\d+$').hasMatch(pin);

  /// طول PIN الحالي ليعرف الإدخال متى يرسل تلقائيًا.
  /// نسخ قديمة بلا طول محفوظ = 4 (الطول الوحيد وقتها).
  static Future<int> pinLength() async {
    final p = await SharedPreferences.getInstance();
    return (p.getInt(_pinLengthKey) ?? minPinLength)
        .clamp(minPinLength, maxPinLength);
  }

  /// حد المحاولات (تدقيق v1.3.1): بعد 5 محاولات فاشلة قفل مؤقت
  /// متصاعد 30ث ← دقيقة ← 5 دقائق، محفوظ على الجهاز حتى لا
  /// يُتجاوز بإغلاق التطبيق. نجاح واحد يصفّر العداد.
  static int lockoutSecondsFor(int failCount) {
    if (failCount < 5) return 0;
    if (failCount < 7) return 30;
    if (failCount < 10) return 60;
    return 300;
  }

  static Future<bool> _isLockedOut(SharedPreferences p) async {
    final until = p.getInt(_lockedUntilKey) ?? 0;
    return DateTime.now().millisecondsSinceEpoch < until;
  }

  static Future<void> _recordFailure(SharedPreferences p) async {
    final fails = (p.getInt(_failCountKey) ?? 0) + 1;
    await p.setInt(_failCountKey, fails);
    final seconds = lockoutSecondsFor(fails);
    if (seconds > 0) {
      await p.setInt(_lockedUntilKey,
          DateTime.now().millisecondsSinceEpoch + seconds * 1000);
    }
  }

  static Future<void> _recordSuccess(SharedPreferences p) async {
    await p.remove(_failCountKey);
    await p.remove(_lockedUntilKey);
    await p.remove(_pinLengthKey);
  }

  static String _salt() {
    final r = Random.secure();
    return base64Encode(List<int>.generate(16, (_) => r.nextInt(256)));
  }

  static String _hash(String secret, String salt) {
    // تكرار التجزئة لإبطاء التخمين.
    var value = '$salt:$secret';
    for (var i = 0; i < 2000; i++) {
      value = sha256Hex(utf8.encode(value));
    }
    return value;
  }

  static Future<bool> hasPin() async {
    final p = await SharedPreferences.getInstance();
    return (p.getString(_pinHashKey) ?? '').isNotEmpty;
  }

  /// تعيين PIN جديد؛ يرجع كود الاسترجاع ليُعرض مرة واحدة على المستخدم.
  static Future<String> setPin(String pin) async {
    if (!isValidPinFormat(pin)) {
      throw ArgumentError('PIN must be 4-8 digits');
    }
    final p = await SharedPreferences.getInstance();
    await p.setInt(_pinLengthKey, pin.length);
    final salt = _salt();
    await p.setString(_pinSaltKey, salt);
    await p.setString(_pinHashKey, _hash(pin, salt));
    final code = generateRecoveryCode();
    final rSalt = _salt();
    await p.setString(_recoverySaltKey, rSalt);
    await p.setString(
        _recoveryHashKey, _hash(normalizeRecoveryCode(code), rSalt));
    return code;
  }

  /// تغيير PIN بعد التحقق من القديم؛ كود الاسترجاع يبقى كما هو.
  static Future<bool> changePin(String oldPin, String newPin) async {
    if (!isValidPinFormat(newPin)) return false;
    if (!await verifyPin(oldPin)) return false;
    final p = await SharedPreferences.getInstance();
    await p.setInt(_pinLengthKey, newPin.length);
    final salt = _salt();
    await p.setString(_pinSaltKey, salt);
    await p.setString(_pinHashKey, _hash(newPin, salt));
    return true;
  }

  static Future<bool> verifyPin(String pin) async {
    final p = await SharedPreferences.getInstance();
    final hash = p.getString(_pinHashKey) ?? '';
    final salt = p.getString(_pinSaltKey) ?? '';
    if (hash.isEmpty) return false;
    if (await _isLockedOut(p)) return false;
    final ok = _constantTimeEquals(_hash(pin, salt), hash);
    if (ok) {
      await _recordSuccess(p);
    } else {
      await _recordFailure(p);
    }
    return ok;
  }

  static Future<bool> verifyRecoveryCode(String code) async {
    final p = await SharedPreferences.getInstance();
    final hash = p.getString(_recoveryHashKey) ?? '';
    final salt = p.getString(_recoverySaltKey) ?? '';
    if (hash.isEmpty) return false;
    if (await _isLockedOut(p)) return false;
    final ok = _constantTimeEquals(
        _hash(normalizeRecoveryCode(code), salt), hash);
    if (ok) {
      await _recordSuccess(p);
    } else {
      await _recordFailure(p);
    }
    return ok;
  }

  /// بعد كود استرجاع صحيح: PIN جديد وكود استرجاع جديد، بلا فقدان بيانات.
  static Future<String> resetPinWithRecovery(
      String code, String newPin) async {
    if (!await verifyRecoveryCode(code)) {
      throw StateError('recovery code mismatch');
    }
    return setPin(newPin);
  }

  static Future<void> clearPin() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_pinHashKey);
    await p.remove(_pinSaltKey);
    await p.remove(_recoveryHashKey);
    await p.remove(_recoverySaltKey);
    await p.remove(_failCountKey);
    await p.remove(_lockedUntilKey);
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  static String generateRecoveryCode() {
    const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final r = Random.secure();
    final chars =
        List<String>.generate(12, (_) => alphabet[r.nextInt(alphabet.length)]);
    return '${chars.sublist(0, 4).join()}-${chars.sublist(4, 8).join()}-${chars.sublist(8, 12).join()}';
  }

  static String normalizeRecoveryCode(String code) =>
      code.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
}

/// SHA-256 (FIPS 180-4) بتنفيذ دارت خالص حتى لا نضيف حزمة جديدة.
String sha256Hex(List<int> data) {
  const k = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
    0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
    0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
    0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
    0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
    0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
    0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];
  var h = [
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
  ];
  int rotr(int x, int n) => ((x >> n) | (x << (32 - n))) & 0xffffffff;

  final bitLength = data.length * 8;
  final padded = List<int>.from(data)..add(0x80);
  while (padded.length % 64 != 56) {
    padded.add(0);
  }
  for (var i = 7; i >= 0; i--) {
    padded.add((bitLength >> (8 * i)) & 0xff);
  }

  final w = List<int>.filled(64, 0);
  for (var chunk = 0; chunk < padded.length; chunk += 64) {
    for (var i = 0; i < 16; i++) {
      final j = chunk + i * 4;
      w[i] = (padded[j] << 24) |
          (padded[j + 1] << 16) |
          (padded[j + 2] << 8) |
          padded[j + 3];
    }
    for (var i = 16; i < 64; i++) {
      final s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
      final s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }
    var [a, b, c, d, e, f, g, hh] = h;
    for (var i = 0; i < 64; i++) {
      final s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
      final ch = (e & f) ^ ((~e & 0xffffffff) & g);
      final t1 = (hh + s1 + ch + k[i] + w[i]) & 0xffffffff;
      final s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final t2 = (s0 + maj) & 0xffffffff;
      hh = g;
      g = f;
      f = e;
      e = (d + t1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (t1 + t2) & 0xffffffff;
    }
    h = [
      (h[0] + a) & 0xffffffff, (h[1] + b) & 0xffffffff,
      (h[2] + c) & 0xffffffff, (h[3] + d) & 0xffffffff,
      (h[4] + e) & 0xffffffff, (h[5] + f) & 0xffffffff,
      (h[6] + g) & 0xffffffff, (h[7] + hh) & 0xffffffff,
    ];
  }
  return h.map((v) => v.toRadixString(16).padLeft(8, '0')).join();
}
