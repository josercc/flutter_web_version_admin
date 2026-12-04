import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'privacy_detect_config_store.dart';

class ZealotRelease {
  ZealotRelease({
    required this.version,
    required this.releaseVersion,
    required this.buildVersion,
    required this.bundleId,
    required this.appName,
    required this.installUrl,
    required this.size,
    required this.createdAt,
    required this.iconUrl,
  });

  final int version;
  final String releaseVersion;
  final String buildVersion;
  final String bundleId;
  final String appName;
  final String installUrl;
  final int size;
  final String createdAt;
  final String iconUrl;

  String get cacheKey => '${releaseVersion}_$buildVersion';

  String get displayLabel =>
      '$releaseVersion ($buildVersion)${appName.isEmpty ? '' : ' · $appName'}';

  factory ZealotRelease.fromJson(Map<String, dynamic> json) {
    return ZealotRelease(
      version: _asInt(json['version']),
      releaseVersion: '${json['release_version'] ?? ''}',
      buildVersion: '${json['build_version'] ?? ''}',
      bundleId: '${json['bundle_id'] ?? ''}',
      appName: '${json['app_name'] ?? ''}',
      installUrl: '${json['install_url'] ?? ''}',
      size: _asInt(json['size']),
      createdAt: '${json['created_at'] ?? ''}',
      iconUrl: '${json['icon_url'] ?? ''}',
    );
  }

  static int _asInt(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse('$v') ?? 0;
  }
}

/// Zealot Winner 渠道：列版本 + 下载 APK 到本地缓存。
class ZealotClient {
  ZealotClient({
    PrivacyDetectConfigStore? config,
    Dio? dio,
  })  : _config = config ?? PrivacyDetectConfigStore.instance,
        _dio = dio ?? Dio();

  final PrivacyDetectConfigStore _config;
  final Dio _dio;

  Uri get _base {
    final raw = _config.zealotBaseUrl.trim();
    final normalized =
        raw.endsWith('/') ? raw.substring(0, raw.length - 1) : raw;
    return Uri.parse(normalized);
  }

  Future<List<ZealotRelease>> listWinnerVersions({
    int page = 1,
    int perPage = 50,
  }) async {
    if (!_config.hasZealotConfig) {
      throw StateError('请先在设置中填写 Zealot Base URL 与 Winner channel_key');
    }
    final channelKey = _config.zealotWinnerChannelKey.trim();
    final query = <String, dynamic>{
      'channel_key': channelKey,
      'page': page,
      'per_page': perPage.clamp(1, 100),
    };
    final token = _config.zealotToken.trim();
    if (token.isNotEmpty) {
      query['token'] = token;
    }

    final url = _base.replace(path: '/api/apps/versions', queryParameters: {
      for (final e in query.entries) e.key: '${e.value}',
    });

    final res = await _dio.getUri(url);
    final data = res.data;
    final releasesJson = _extractReleases(data);
    return releasesJson
        .map((e) => ZealotRelease.fromJson(Map<String, dynamic>.from(e as Map)))
        .where((e) => e.installUrl.isNotEmpty)
        .toList(growable: false);
  }

  List<dynamic> _extractReleases(Object? data) {
    if (data is List) return data;
    if (data is Map) {
      final releases = data['releases'];
      if (releases is List) return releases;
      for (final key in ['data', 'items', 'apps']) {
        final v = data[key];
        if (v is List) return v;
        if (v is Map && v['releases'] is List) {
          return v['releases'] as List;
        }
      }
    }
    throw StateError('Zealot 响应无法解析 releases：${data.runtimeType}');
  }

  Future<Directory> cacheDir() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'privacy_detect_apk_cache'));
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir;
  }

  String cachedApkFileName(ZealotRelease release) =>
      'Winner_${release.releaseVersion}_${release.buildVersion}.apk'
          .replaceAll(RegExp(r'[^\w.\-]+'), '_');

  /// 若本地已有有效缓存 APK，返回路径；否则 null。
  Future<String?> findCachedApk(ZealotRelease release) async {
    final dir = await cacheDir();
    final file = File(p.join(dir.path, cachedApkFileName(release)));
    if (file.existsSync() && isLikelyApkFile(file)) return file.path;
    return null;
  }

  Future<String> downloadApk(
    ZealotRelease release, {
    void Function(String message)? onProgress,
    bool forceDownload = false,
  }) async {
    final installUrl = release.installUrl.trim();
    if (installUrl.isEmpty) {
      throw StateError('该版本没有 install_url');
    }
    final dir = await cacheDir();
    final file = File(p.join(dir.path, cachedApkFileName(release)));

    if (!forceDownload && file.existsSync() && isLikelyApkFile(file)) {
      onProgress?.call(
        '复用本地缓存: ${file.path} (${_fmtSize(file.lengthSync())})',
      );
      return file.path;
    }
    if (file.existsSync()) {
      onProgress?.call('本地缓存无效（非 APK），重新下载…');
      try {
        file.deleteSync();
      } catch (_) {}
    }

    var url = installUrl;
    if (url.startsWith('/')) {
      url = '${_base.origin}$url';
    }
    final token = _config.zealotToken.trim();
    final uri = Uri.parse(url);
    final withToken = token.isEmpty
        ? uri
        : uri.replace(queryParameters: {
            ...uri.queryParameters,
            if (!uri.queryParameters.containsKey('token')) 'token': token,
          });

    onProgress?.call('下载 APK: $withToken');
    final cookies = <String, String>{};

    final first = await _dio.getUri(
      withToken,
      options: Options(
        responseType: ResponseType.bytes,
        followRedirects: true,
        validateStatus: (s) => s != null && s < 500,
        receiveTimeout: const Duration(minutes: 15),
        headers: {
          'Accept': '*/*',
        },
      ),
    );
    _mergeSetCookies(cookies, first.headers);
    final firstBytes = _asBytes(first.data);

    if (_looksLikeApkBytes(firstBytes)) {
      await file.writeAsBytes(firstBytes, flush: true);
      onProgress?.call('已保存: ${file.path} (${_fmtSize(file.lengthSync())})');
      return file.path;
    }

    final html = utf8.decode(firstBytes, allowMalformed: true);
    if (!_looksLikePasswordGate(html)) {
      throw StateError(
        '下载结果不是 APK（${firstBytes.length} bytes，'
        'Content-Type: ${first.headers.value('content-type') ?? '?'}）。'
        '请检查 install_url / token。',
      );
    }

    final password = _config.zealotChannelPassword.trim();
    if (password.isEmpty) {
      throw StateError(
        '该渠道需要访问密码。请到「设置」填写 Winner 渠道下载密码后重试。',
      );
    }

    onProgress?.call('渠道有访问密码，正在鉴权…');
    final auth = _parsePasswordAuth(html, pageUri: withToken);
    await _postChannelPassword(
      auth: auth,
      password: password,
      cookies: cookies,
      referer: withToken.toString(),
    );

    onProgress?.call('鉴权成功，拉取 APK…');
    final downloadUri = auth.backUrl.isNotEmpty
        ? Uri.parse(auth.backUrl)
        : withToken;
    await _dio.downloadUri(
      downloadUri,
      file.path,
      options: Options(
        followRedirects: true,
        receiveTimeout: const Duration(minutes: 15),
        headers: {
          if (cookies.isNotEmpty) 'Cookie': _cookieHeader(cookies),
          'Referer': withToken.toString(),
          'Accept': '*/*',
        },
      ),
      onReceiveProgress: (received, total) {
        if (total <= 0) {
          onProgress?.call('下载中 ${received ~/ 1024} KB');
        } else {
          final pct = (received * 100 / total).toStringAsFixed(0);
          onProgress?.call('下载中 $pct%');
        }
      },
    );

    if (!isLikelyApkFile(file)) {
      // 可能又落到密码页 / 详情页，再试一次带 cookie 的 GET 写文件
      final retry = await _dio.getUri(
        downloadUri,
        options: Options(
          responseType: ResponseType.bytes,
          followRedirects: true,
          validateStatus: (s) => s != null && s < 500,
          receiveTimeout: const Duration(minutes: 15),
          headers: {
            if (cookies.isNotEmpty) 'Cookie': _cookieHeader(cookies),
            'Referer': withToken.toString(),
            'Accept': '*/*',
          },
        ),
      );
      _mergeSetCookies(cookies, retry.headers);
      final retryBytes = _asBytes(retry.data);
      if (_looksLikeApkBytes(retryBytes)) {
        await file.writeAsBytes(retryBytes, flush: true);
      } else {
        try {
          if (file.existsSync()) file.deleteSync();
        } catch (_) {}
        final preview = utf8.decode(retryBytes.take(200).toList(),
            allowMalformed: true);
        throw StateError(
          '鉴权后仍未拿到 APK（${retryBytes.length} bytes）。'
          '请确认渠道密码是否正确。预览: ${preview.replaceAll('\n', ' ')}',
        );
      }
    }

    onProgress?.call('已保存: ${file.path} (${_fmtSize(file.lengthSync())})');
    return file.path;
  }

  Future<void> _postChannelPassword({
    required _PasswordAuth auth,
    required String password,
    required Map<String, String> cookies,
    required String referer,
  }) async {
    final action = auth.actionUri;
    final form = <String, dynamic>{
      'password': password,
      if (auth.backUrl.isNotEmpty) 'back_url': auth.backUrl,
      if (auth.csrfToken.isNotEmpty) 'authenticity_token': auth.csrfToken,
    };

    final res = await _dio.postUri(
      action,
      data: form,
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        followRedirects: false,
        validateStatus: (s) => s != null && s < 500,
        headers: {
          if (cookies.isNotEmpty) 'Cookie': _cookieHeader(cookies),
          'Referer': referer,
          'Origin': _base.origin,
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        },
      ),
    );
    _mergeSetCookies(cookies, res.headers);

    final code = res.statusCode ?? 0;
    // 成功通常 302；失败可能仍回密码页 200
    if (code == 200) {
      final body = '${res.data ?? ''}';
      if (_looksLikePasswordGate(body)) {
        throw StateError('渠道访问密码错误，或鉴权未通过');
      }
    }
    if (code >= 400) {
      throw StateError('渠道密码鉴权失败 HTTP $code');
    }
  }

  _PasswordAuth _parsePasswordAuth(String html, {required Uri pageUri}) {
    final csrf = RegExp(
      r'name="csrf-token"\s+content="([^"]+)"',
      caseSensitive: false,
    ).firstMatch(html)?.group(1)?.trim() ??
        RegExp(
          r'content="([^"]+)"\s+name="csrf-token"',
          caseSensitive: false,
        ).firstMatch(html)?.group(1)?.trim() ??
        '';

    final formMatch = RegExp(
      r'<form[^>]*action="([^"]+)"[^>]*>[\s\S]*?</form>',
      caseSensitive: false,
    ).firstMatch(html);
    var action = formMatch?.group(1)?.trim() ?? '';
    final backUrl = RegExp(
          r'name="back_url"[^>]*value="([^"]*)"',
          caseSensitive: false,
        ).firstMatch(html)?.group(1)?.trim() ??
        RegExp(
          r'value="([^"]*)"[^>]*name="back_url"',
          caseSensitive: false,
        ).firstMatch(html)?.group(1)?.trim() ??
        '';

    if (action.isEmpty) {
      throw StateError('密码页未解析到 form action');
    }
    final actionUri = action.startsWith('http')
        ? Uri.parse(action)
        : pageUri.resolve(action);

    return _PasswordAuth(
      actionUri: actionUri,
      csrfToken: csrf,
      backUrl: backUrl,
    );
  }

  /// 保留最近 [keep] 个缓存 APK，按修改时间删旧。
  Future<void> trimCache({int keep = 8}) async {
    final dir = await cacheDir();
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.apk'))
        .toList()
      ..sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
    for (var i = keep; i < files.length; i++) {
      try {
        files[i].deleteSync();
      } catch (_) {}
    }
  }

  Future<void> clearInvalidCache() async {
    final dir = await cacheDir();
    for (final f in dir.listSync().whereType<File>()) {
      if (!f.path.toLowerCase().endsWith('.apk')) continue;
      if (!isLikelyApkFile(f)) {
        try {
          f.deleteSync();
        } catch (_) {}
      }
    }
  }

  static bool isLikelyApkFile(File file) {
    try {
      if (!file.existsSync() || file.lengthSync() < 1024) return false;
      final raf = file.openSync(mode: FileMode.read);
      final magic = raf.readSync(4);
      raf.closeSync();
      return _looksLikeApkBytes(Uint8List.fromList(magic));
    } catch (_) {
      return false;
    }
  }

  static bool _looksLikeApkBytes(List<int> bytes) {
    // ZIP / APK local file header: PK\x03\x04
    if (bytes.length < 4) return false;
    return bytes[0] == 0x50 &&
        bytes[1] == 0x4B &&
        bytes[2] == 0x03 &&
        bytes[3] == 0x04;
  }

  static bool _looksLikePasswordGate(String html) {
    final t = html.toLowerCase();
    return t.contains('访问密码') ||
        (t.contains('name="password"') && t.contains('/auth')) ||
        (t.contains('password') && t.contains('back_url'));
  }

  static Uint8List _asBytes(Object? data) {
    if (data is Uint8List) return data;
    if (data is List<int>) return Uint8List.fromList(data);
    if (data is String) return Uint8List.fromList(utf8.encode(data));
    return Uint8List(0);
  }

  static void _mergeSetCookies(
    Map<String, String> cookies,
    Headers headers,
  ) {
    final lines = headers.map['set-cookie'];
    if (lines == null) return;
    for (final line in lines) {
      final first = line.split(';').first.trim();
      final eq = first.indexOf('=');
      if (eq <= 0) continue;
      cookies[first.substring(0, eq)] = first.substring(eq + 1);
    }
  }

  static String _cookieHeader(Map<String, String> cookies) =>
      cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');

  static String _fmtSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class _PasswordAuth {
  _PasswordAuth({
    required this.actionUri,
    required this.csrfToken,
    required this.backUrl,
  });

  final Uri actionUri;
  final String csrfToken;
  final String backUrl;
}
