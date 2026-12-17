import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// تشفير النسخة الاحتياطية بكلمة مرور (v1.3.2).
///
/// AES-256-GCM (تشفير موثّق: أي عبث أو كلمة مرور خاطئة يفشل فكّه)
/// بمفتاح مشتق بـ PBKDF2-HMAC-SHA256 وملح عشوائي 16 بايت وnonce
/// عشوائي 12 بايت لكل نسخة. لا XOR ولا تشفير شكلي.
///
/// صيغة الملف: JSON مغلف يحمل المعاملات والنص المشفر base64،
/// فيبقى امتداد .json وتعمل قوائم النسخ والتدوير كما هي.
/// النسخ القديمة غير المشفرة تُكتشف وتُستعاد كما كانت.
class BackupCrypto {
  static const int kdfIterations = 210000;
  static const String format = 'mangahub-encrypted-backup';
  static const int formatVersion = 1;

  /// هل هذا النص نسخة مشفرة بصيغتنا؟
  static bool isEncrypted(String text) {
    try {
      final data = jsonDecode(text);
      return data is Map && data['format'] == format;
    } catch (_) {
      return false;
    }
  }

  static Uint8List _randomBytes(int n) {
    final r = Random.secure();
    return Uint8List.fromList(List<int>.generate(n, (_) => r.nextInt(256)));
  }

  static Uint8List _deriveKey(
      String password, Uint8List salt, int iterations) {
    final derivator = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
      ..init(Pbkdf2Parameters(salt, iterations, 32));
    return derivator.process(Uint8List.fromList(utf8.encode(password)));
  }

  /// تشفير نص النسخة الاحتياطية؛ يرجع نص الملف المغلف.
  static String encrypt(String plainText, String password) {
    if (password.isEmpty) {
      throw ArgumentError('password must not be empty');
    }
    final salt = _randomBytes(16);
    final nonce = _randomBytes(12);
    final key = _deriveKey(password, salt, kdfIterations);
    final cipher = GCMBlockCipher(AESEngine())
      ..init(
          true,
          AEADParameters(KeyParameter(key), 128, nonce,
              Uint8List.fromList(utf8.encode(format))));
    final cipherText =
        cipher.process(Uint8List.fromList(utf8.encode(plainText)));
    return const JsonEncoder.withIndent('  ').convert({
      'app': 'mangahub',
      'format': format,
      'formatVersion': formatVersion,
      'cipher': 'AES-256-GCM',
      'kdf': 'PBKDF2-HMAC-SHA256',
      'iterations': kdfIterations,
      'salt': base64Encode(salt),
      'nonce': base64Encode(nonce),
      'createdAt': DateTime.now().toIso8601String(),
      'data': base64Encode(cipherText),
    });
  }

  /// فك تشفير نسخة مشفرة. يرمي [FormatException] عند كلمة مرور
  /// خاطئة أو ملف معبوث به — GCM يتحقق من السلامة قبل إرجاع شيء.
  static String decrypt(String envelopeText, String password) {
    final Object? decoded;
    try {
      decoded = jsonDecode(envelopeText);
    } catch (_) {
      throw const FormatException('not an encrypted MangaHub backup');
    }
    if (decoded is! Map || decoded['format'] != format) {
      throw const FormatException('not an encrypted MangaHub backup');
    }
    final iterations = (decoded['iterations'] as num?)?.toInt() ?? 0;
    // حدود صارمة حتى لا يحوّل ملف خبيث فك التشفير إلى تعليق طويل.
    if (iterations < 10000 || iterations > 2000000) {
      throw const FormatException('unsupported backup parameters');
    }
    final Uint8List salt;
    final Uint8List nonce;
    final Uint8List cipherText;
    try {
      salt = base64Decode(decoded['salt'] as String);
      nonce = base64Decode(decoded['nonce'] as String);
      cipherText = base64Decode(decoded['data'] as String);
    } catch (_) {
      throw const FormatException('corrupt encrypted backup');
    }
    if (salt.length < 8 || nonce.length != 12 || cipherText.length < 17) {
      throw const FormatException('corrupt encrypted backup');
    }
    final key = _deriveKey(password, salt, iterations);
    final cipher = GCMBlockCipher(AESEngine())
      ..init(
          false,
          AEADParameters(KeyParameter(key), 128, nonce,
              Uint8List.fromList(utf8.encode(format))));
    try {
      return utf8.decode(cipher.process(cipherText));
    } catch (_) {
      throw const FormatException(
          'wrong password or corrupt encrypted backup');
    }
  }
}
