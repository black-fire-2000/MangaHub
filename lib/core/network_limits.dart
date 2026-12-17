import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// سقوف حجم استجابات الشبكة (v1.3.2): لا استجابة بلا حد تملأ
/// الذاكرة أو القرص. تُفرض أثناء البثّ نفسه — يُقطع الاتصال فور
/// تجاوز السقف، لا بعد تنزيل كل شيء — وبرسالة صريحة للمستخدم.
class ResponseTooLargeException implements Exception {
  final int limitBytes;
  final String url;
  const ResponseTooLargeException(this.limitBytes, this.url);
  @override
  String toString() =>
      'استجابة أكبر من الحد المسموح (${(limitBytes / (1024 * 1024)).toStringAsFixed(0)}MB) من $url — أُوقف التنزيل حمايةً للذاكرة';
}

/// سقوف افتراضية حسب نوع الاستجابة.
class NetworkCaps {
  /// صفحات HTML وJSON المصادر.
  static const int textBytes = 8 * 1024 * 1024;

  /// صورة صفحة/غلاف واحدة.
  static const int imageBytes = 25 * 1024 * 1024;

  /// ملف تحديث (APK أو Patch).
  static const int updateBytes = 160 * 1024 * 1024;

  /// بيان تحديث/مصادر JSON صغير.
  static const int manifestBytes = 1024 * 1024;

  /// السقف لطلب Dio: تجاوز صريح عبر extra['maxBytes']، وإلا
  /// حسب الامتداد ثم نوع الاستجابة.
  static int capFor(RequestOptions options) {
    final override = options.extra['maxBytes'];
    if (override is int && override > 0) return override;
    final path = options.uri.path.toLowerCase();
    if (path.endsWith('.apk') || path.endsWith('.patch')) {
      return updateBytes;
    }
    if (path.endsWith('update.json')) return manifestBytes;
    return switch (options.responseType) {
      ResponseType.bytes || ResponseType.stream => imageBytes,
      _ => textBytes,
    };
  }
}

/// محوّل Dio يعدّ البايتات أثناء البثّ ويقطع عند تجاوز السقف.
class CappedHttpClientAdapter implements HttpClientAdapter {
  final HttpClientAdapter _inner;
  CappedHttpClientAdapter([HttpClientAdapter? inner])
      : _inner = inner ?? IOHttpClientAdapter();

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final body = await _inner.fetch(options, requestStream, cancelFuture);
    final cap = NetworkCaps.capFor(options);
    final declared = int.tryParse(body.headers['content-length']?.first ?? '');
    if (declared != null && declared > cap) {
      // لا نستهلك الجسم أصلًا؛ إلغاء الاشتراك يقطع الاتصال.
      await body.stream.listen((_) {}).cancel();
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.badResponse,
        error: ResponseTooLargeException(cap, options.uri.toString()),
        message: ResponseTooLargeException(cap, options.uri.toString())
            .toString(),
      );
    }
    var received = 0;
    final capped = body.stream.transform(
      StreamTransformer<Uint8List, Uint8List>.fromHandlers(
        handleData: (chunk, sink) {
          received += chunk.length;
          if (received > cap) {
            sink.addError(ResponseTooLargeException(
                cap, options.uri.toString()));
            sink.close();
          } else {
            sink.add(chunk);
          }
        },
      ),
    );
    return ResponseBody(capped, body.statusCode,
        headers: body.headers,
        statusMessage: body.statusMessage,
        isRedirect: body.isRedirect,
        redirects: body.redirects);
  }

  @override
  void close({bool force = false}) => _inner.close(force: force);
}

/// Dio بسقف حجم مفروض على كل طلباته.
Dio cappedDio(BaseOptions options) =>
    Dio(options)..httpClientAdapter = CappedHttpClientAdapter();

/// خدمة ملفات ذاكرة الصور بسقف حجم: صورة أكبر من السقف تُقطع
/// أثناء التنزيل ولا تدخل الذاكرة المؤقتة.
class CappedFileService extends HttpFileService {
  final int capBytes;
  CappedFileService({this.capBytes = NetworkCaps.imageBytes});

  @override
  Future<FileServiceResponse> get(String url,
      {Map<String, String>? headers}) async {
    final response = await super.get(url, headers: headers);
    final declared = response.contentLength;
    if (declared != null && declared > capBytes) {
      throw ResponseTooLargeException(capBytes, url);
    }
    return _CappedResponse(response, capBytes, url);
  }
}

class _CappedResponse implements FileServiceResponse {
  final FileServiceResponse _inner;
  final int _cap;
  final String _url;
  _CappedResponse(this._inner, this._cap, this._url);

  @override
  Stream<List<int>> get content {
    var received = 0;
    return _inner.content.transform(
      StreamTransformer<List<int>, List<int>>.fromHandlers(
        handleData: (chunk, sink) {
          received += chunk.length;
          if (received > _cap) {
            sink.addError(ResponseTooLargeException(_cap, _url));
            sink.close();
          } else {
            sink.add(chunk);
          }
        },
      ),
    );
  }

  @override
  int? get contentLength => _inner.contentLength;
  @override
  int get statusCode => _inner.statusCode;
  @override
  DateTime get validTill => _inner.validTill;
  @override
  String? get eTag => _inner.eTag;
  @override
  String get fileExtension => _inner.fileExtension;
}

/// مدير ذاكرة الصور الوحيد في التطبيق — نفس مجلد الافتراضي
/// (libCachedImageData) لكن بسقف حجم على كل تنزيل صورة.
class MangaHubCacheManager extends CacheManager {
  static final MangaHubCacheManager _instance = MangaHubCacheManager._();
  factory MangaHubCacheManager() => _instance;
  MangaHubCacheManager._()
      : super(Config('libCachedImageData',
            fileService: CappedFileService()));
}
