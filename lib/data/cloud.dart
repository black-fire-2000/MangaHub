import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart' hide OAuthProvider;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/settings.dart';
import '../sources/source.dart';
import '../sources/sources_store.dart';
import 'db.dart';
import 'services.dart';

/// إعدادات السحابة التي يدخلها أحمد بنفسه — لا مفاتيح مدمجة في التطبيق.
class CloudConfig {
  final String supabaseUrl;
  final String supabaseAnonKey;
  final String firebaseApiKey;
  final String firebaseAppId;
  final String firebaseProjectId;
  final String firebaseSenderId;
  final String googleWebClientId;

  const CloudConfig({
    this.supabaseUrl = '',
    this.supabaseAnonKey = '',
    this.firebaseApiKey = '',
    this.firebaseAppId = '',
    this.firebaseProjectId = '',
    this.firebaseSenderId = '',
    this.googleWebClientId = '',
  });

  bool get hasSupabase =>
      supabaseUrl.startsWith('http') && supabaseAnonKey.isNotEmpty;
  bool get hasFirebase =>
      firebaseApiKey.isNotEmpty &&
      firebaseAppId.isNotEmpty &&
      firebaseProjectId.isNotEmpty &&
      firebaseSenderId.isNotEmpty;

  CloudConfig copyWith({
    String? supabaseUrl, String? supabaseAnonKey, String? firebaseApiKey,
    String? firebaseAppId, String? firebaseProjectId,
    String? firebaseSenderId, String? googleWebClientId,
  }) =>
      CloudConfig(
        supabaseUrl: supabaseUrl ?? this.supabaseUrl,
        supabaseAnonKey: supabaseAnonKey ?? this.supabaseAnonKey,
        firebaseApiKey: firebaseApiKey ?? this.firebaseApiKey,
        firebaseAppId: firebaseAppId ?? this.firebaseAppId,
        firebaseProjectId: firebaseProjectId ?? this.firebaseProjectId,
        firebaseSenderId: firebaseSenderId ?? this.firebaseSenderId,
        googleWebClientId: googleWebClientId ?? this.googleWebClientId,
      );

  Map<String, dynamic> toJson() => {
        'supabaseUrl': supabaseUrl,
        'supabaseAnonKey': supabaseAnonKey,
        'firebaseApiKey': firebaseApiKey,
        'firebaseAppId': firebaseAppId,
        'firebaseProjectId': firebaseProjectId,
        'firebaseSenderId': firebaseSenderId,
        'googleWebClientId': googleWebClientId,
      };

  factory CloudConfig.fromJson(Map<String, dynamic> j) => CloudConfig(
        supabaseUrl: j['supabaseUrl']?.toString() ?? '',
        supabaseAnonKey: j['supabaseAnonKey']?.toString() ?? '',
        firebaseApiKey: j['firebaseApiKey']?.toString() ?? '',
        firebaseAppId: j['firebaseAppId']?.toString() ?? '',
        firebaseProjectId: j['firebaseProjectId']?.toString() ?? '',
        firebaseSenderId: j['firebaseSenderId']?.toString() ?? '',
        googleWebClientId: j['googleWebClientId']?.toString() ?? '',
      );
}

class CloudConfigNotifier extends Notifier<CloudConfig> {
  static const _key = 'cloudConfigV1';

  @override
  CloudConfig build() {
    _load();
    return const CloudConfig();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_key);
    if (raw == null) return;
    try {
      state = CloudConfig.fromJson(
          Map<String, dynamic>.from(jsonDecode(raw) as Map));
    } catch (_) {}
  }

  Future<void> save(CloudConfig config) async {
    state = config;
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, jsonEncode(config.toJson()));
    CloudService.resetClients();
  }
}

final cloudConfigProvider =
    NotifierProvider<CloudConfigNotifier, CloudConfig>(
        CloudConfigNotifier.new);

/// حالة صيانة/إصدارات من Firebase Remote Config.
class RemoteState {
  final bool maintenance;
  final String maintenanceMessage;
  final Map<String, int> sourceVersions;
  const RemoteState(
      {this.maintenance = false,
      this.maintenanceMessage = '',
      this.sourceVersions = const {}});
}

class CloudService {
  static bool _supabaseReady = false;
  static bool _firebaseReady = false;
  static String _supabaseFingerprint = '';
  static Future<List<SourceConfig>>? _catalogInFlight; // Mutex
  static int _lastCatalogFetch = 0;
  static const _cooldownMs = 10 * 60 * 1000; // فترة تهدئة 10 دقائق

  static void resetClients() {
    _supabaseReady = false;
    _firebaseReady = false;
    _supabaseFingerprint = '';
    _catalogInFlight = null;
    _lastCatalogFetch = 0;
  }

  static Future<SupabaseClient> _supabase(CloudConfig config) async {
    final fingerprint = '${config.supabaseUrl}|${config.supabaseAnonKey}';
    if (!_supabaseReady || _supabaseFingerprint != fingerprint) {
      await Supabase.initialize(
          url: config.supabaseUrl, publishableKey: config.supabaseAnonKey);
      _supabaseReady = true;
      _supabaseFingerprint = fingerprint;
    }
    return Supabase.instance.client;
  }

  static Future<void> _firebase(CloudConfig config) async {
    if (_firebaseReady) return;
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: FirebaseOptions(
          apiKey: config.firebaseApiKey,
          appId: config.firebaseAppId,
          messagingSenderId: config.firebaseSenderId,
          projectId: config.firebaseProjectId,
        ),
      );
    }
    _firebaseReady = true;
  }

  /// جلب كتالوج المصادر من Supabase (جدول manga_sources العام للقراءة)
  /// مع كاش أوفلاين وCooldown وقفل طلبات متزامنة.
  static Future<List<SourceConfig>> fetchCatalog(CloudConfig config,
      {bool force = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString('cloudCatalogCache');
    List<SourceConfig> fromCache() =>
        cached == null ? [] : parseSourcesJson(cached);

    if (!config.hasSupabase) return fromCache();
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && now - _lastCatalogFetch < _cooldownMs) {
      return fromCache();
    }
    if (_catalogInFlight != null) return _catalogInFlight!;
    final future = () async {
      try {
        final client = await _supabase(config);
        final rows = await client
            .from('manga_sources')
            .select('source_json')
            .order('name');
        final sources = <SourceConfig>[];
        for (final row in rows) {
          final raw = row['source_json'];
          if (raw is Map) {
            final c =
                SourceConfig.fromJson(Map<String, dynamic>.from(raw));
            if (c.isValid) sources.add(c);
          }
        }
        if (sources.isNotEmpty) {
          await prefs.setString(
              'cloudCatalogCache',
              jsonEncode({
                'schemaVersion': 1,
                'sources': [for (final c in sources) c.toJson()],
              }));
        }
        _lastCatalogFetch = DateTime.now().millisecondsSinceEpoch;
        return sources;
      } catch (e) {
        ErrorLog.log('supabase catalog: $e');
        return fromCache();
      } finally {
        _catalogInFlight = null;
      }
    }();
    _catalogInFlight = future;
    return future;
  }

  /// بلاغ عن مصدر معطل إلى جدول source_reports.
  static Future<bool> reportBrokenSource(
      CloudConfig config, SourceConfig source, String note) async {
    if (!config.hasSupabase) return false;
    try {
      final client = await _supabase(config);
      await client.from('source_reports').insert({
        'source_id': source.id,
        'source_name': source.name,
        'base_url': source.baseUrl,
        'note': note,
      });
      return true;
    } catch (e) {
      ErrorLog.log('supabase report: $e');
      return false;
    }
  }

  static String normalizeDomain(String url) {
    var u = url.trim();
    if (!u.startsWith('http')) u = 'https://$u';
    var host = Uri.tryParse(u)?.host.toLowerCase() ?? '';
    if (host.startsWith('www.')) host = host.substring(4);
    return host;
  }

  /// قلب المعمارية: المستخدم يضع رابط الموقع فقط، وقاعدة البيانات
  /// ترسل أماكن سحب هذا الموقع بعينه (JSON) فيُنشأ المصدر منها.
  /// يبحث في الكاش المحلي أولًا (يعمل أوفلاين) ثم يسأل Supabase.
  /// يرجع null إن كان الموقع غير مدعوم بعد.
  static Future<SourceConfig?> lookupSourceByUrl(
      CloudConfig config, String url) async {
    final domain = normalizeDomain(url);
    if (domain.isEmpty) return null;
    bool matches(SourceConfig c) => normalizeDomain(c.baseUrl) == domain;

    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString('cloudCatalogCache');
    if (cached != null) {
      for (final c in parseSourcesJson(cached)) {
        if (matches(c)) return c;
      }
    }
    if (!config.hasSupabase) return null;
    try {
      final client = await _supabase(config);
      final row = await client
          .from('manga_sources')
          .select('source_json')
          .eq('domain', domain)
          .maybeSingle();
      final raw = row?['source_json'];
      if (raw is Map) {
        final c = SourceConfig.fromJson(Map<String, dynamic>.from(raw));
        if (c.isValid) {
          // خزّنه في الكاش ليعمل أوفلاين بعدها.
          final all = cached == null
              ? <SourceConfig>[]
              : parseSourcesJson(cached);
          all.removeWhere((e) => e.id == c.id);
          all.add(c);
          await prefs.setString(
              'cloudCatalogCache',
              jsonEncode({
                'schemaVersion': 1,
                'sources': [for (final e in all) e.toJson()],
              }));
          return c;
        }
      }
      // احتياط: كتالوج كامل ثم مطابقة محلية (إن غاب عمود domain).
      final catalog = await fetchCatalog(config, force: true);
      for (final c in catalog) {
        if (matches(c)) return c;
      }
    } catch (e) {
      ErrorLog.log('supabase lookup $domain: $e');
    }
    return null;
  }

  /// طلب إضافة موقع غير مدعوم إلى قاعدة البيانات.
  static Future<bool> requestSite(CloudConfig config, String url) async {
    if (!config.hasSupabase) return false;
    try {
      final client = await _supabase(config);
      await client.from('source_requests').insert({
        'domain': normalizeDomain(url),
        'url': url.trim(),
      });
      return true;
    } catch (e) {
      ErrorLog.log('supabase request site: $e');
      return false;
    }
  }

  /// Firebase Remote Config: حالة الصيانة وأرقام إصدارات المصادر.
  static Future<RemoteState> remoteState(CloudConfig config) async {
    if (!config.hasFirebase) return const RemoteState();
    try {
      await _firebase(config);
      final rc = FirebaseRemoteConfig.instance;
      await rc.setConfigSettings(RemoteConfigSettings(
        fetchTimeout: const Duration(seconds: 15),
        minimumFetchInterval: const Duration(hours: 1),
      ));
      await rc.setDefaults(const {
        'maintenance_mode': false,
        'maintenance_message': '',
        'source_versions': '{}',
      });
      await rc.fetchAndActivate();
      final versions = <String, int>{};
      try {
        final decoded = jsonDecode(rc.getString('source_versions'));
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (v is num) versions[k.toString()] = v.toInt();
          });
        }
      } catch (_) {}
      return RemoteState(
        maintenance: rc.getBool('maintenance_mode'),
        maintenanceMessage: rc.getString('maintenance_message'),
        sourceVersions: versions,
      );
    } catch (e) {
      ErrorLog.log('firebase remote config: $e');
      return const RemoteState();
    }
  }

  static bool _googleReady = false;

  /// تسجيل دخول Google اختياري: Firebase Auth + Supabase Auth بنفس الهوية.
  /// يرجع البريد أو null عند الإلغاء/الفشل.
  static Future<String?> signInWithGoogle(CloudConfig config) async {
    final google = GoogleSignIn.instance;
    if (!_googleReady) {
      await google.initialize(
        serverClientId:
            config.googleWebClientId.isEmpty ? null : config.googleWebClientId,
      );
      _googleReady = true;
    }
    final account = await google.authenticate();
    final idToken = account.authentication.idToken;
    if (idToken == null) return null;
    if (config.hasFirebase) {
      await _firebase(config);
      final credential = GoogleAuthProvider.credential(idToken: idToken);
      await FirebaseAuth.instance.signInWithCredential(credential);
    }
    if (config.hasSupabase) {
      final client = await _supabase(config);
      await client.auth.signInWithIdToken(
        provider: OAuthProvider.google,
        idToken: idToken,
      );
    }
    return account.email;
  }

  static Future<void> signOut() async {
    try {
      if (_googleReady) await GoogleSignIn.instance.signOut();
    } catch (_) {}
    try {
      if (Firebase.apps.isNotEmpty) await FirebaseAuth.instance.signOut();
    } catch (_) {}
    try {
      if (_supabaseReady) await Supabase.instance.client.auth.signOut();
    } catch (_) {}
  }

  static String? get supabaseUserEmail {
    if (!_supabaseReady) return null;
    return Supabase.instance.client.auth.currentUser?.email;
  }

  /// مزامنة اختيارية: رفع نسخة المكتبة/السجل/الإعدادات إلى Supabase.
  static Future<bool> syncUpload(
      CloudConfig config, AppDb db, AppSettings settings) async {
    if (!config.hasSupabase) return false;
    try {
      final client = await _supabase(config);
      final user = client.auth.currentUser;
      if (user == null) return false;
      final json = await BackupService.exportJson(db, settings);
      await client.from('user_library').upsert({
        'user_id': user.id,
        'data': jsonDecode(json),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });
      return true;
    } catch (e) {
      ErrorLog.log('supabase sync upload: $e');
      return false;
    }
  }

  /// مزامنة اختيارية: تنزيل النسخة من Supabase وتطبيقها محليًا.
  static Future<bool> syncDownload(CloudConfig config, AppDb db,
      SettingsNotifier notifier) async {
    if (!config.hasSupabase) return false;
    try {
      final client = await _supabase(config);
      final user = client.auth.currentUser;
      if (user == null) return false;
      final row = await client
          .from('user_library')
          .select('data')
          .eq('user_id', user.id)
          .maybeSingle();
      if (row == null || row['data'] == null) return false;
      await BackupService.importJson(
          db, notifier, jsonEncode(row['data']));
      return true;
    } catch (e) {
      ErrorLog.log('supabase sync download: $e');
      return false;
    }
  }
}
