import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

/// 调用 OPPO 开放接口读取线上应用详情（只读），用于提审时回填必填字段。
class OppoAppInfo {
  OppoAppInfo({Dio? dio}) : _dio = dio ?? Dio();

  static const _baseUrl = 'https://oop-openapi-cn.heytapmobi.com';

  final Dio _dio;

  /// 查询 `/resource/v1/app/info`，返回上一版本的 `update_desc` 等字段。
  Future<OppoAppDetail?> fetch({
    required String clientId,
    required String clientSecret,
    required String packageName,
  }) async {
    final pkg = packageName.trim();
    final cid = clientId.trim();
    final secret = clientSecret.trim();
    if (pkg.isEmpty || cid.isEmpty || secret.isEmpty) return null;

    final token = await _accessToken(clientId: cid, clientSecret: secret);
    final timestamp =
        (DateTime.now().millisecondsSinceEpoch / 1000).floor().toString();
    final params = <String, String>{
      'access_token': token,
      'timestamp': timestamp,
      'pkg_name': pkg,
    };
    params['api_sign'] = _apiSign(params, secret);

    final resp = await _dio.get<Map<String, dynamic>>(
      '$_baseUrl/resource/v1/app/info',
      queryParameters: params,
      options: Options(
        responseType: ResponseType.json,
        receiveTimeout: const Duration(seconds: 30),
      ),
    );
    final body = resp.data;
    if (body == null) return null;
    final errno = body['errno'];
    if (errno != null && errno != 0) {
      final msg = '${body['errmsg'] ?? body['msg'] ?? 'unknown'}'.trim();
      throw StateError('OPPO 查询应用信息失败 errno=$errno $msg');
    }
    final data = body['data'];
    if (data is! Map) return null;
    final map = Map<String, dynamic>.from(data);
    return OppoAppDetail(
      versionName: '${map['version_name'] ?? ''}'.trim(),
      versionCode: '${map['version_code'] ?? ''}'.trim(),
      updateDesc: '${map['update_desc'] ?? ''}'.trim(),
      testDesc: '${map['test_desc'] ?? ''}'.trim(),
      appName: '${map['app_name'] ?? ''}'.trim(),
    );
  }

  Future<String> _accessToken({
    required String clientId,
    required String clientSecret,
  }) async {
    final resp = await _dio.get<Map<String, dynamic>>(
      '$_baseUrl/developer/v1/token',
      queryParameters: {
        'client_id': clientId,
        'client_secret': clientSecret,
      },
      options: Options(
        responseType: ResponseType.json,
        receiveTimeout: const Duration(seconds: 20),
      ),
    );
    final body = resp.data;
    if (body == null) {
      throw StateError('OPPO 获取 Token 无响应');
    }
    final errno = body['errno'];
    if (errno != null && errno != 0) {
      final msg = '${body['errmsg'] ?? body['msg'] ?? 'unknown'}'.trim();
      throw StateError('OPPO 获取 Token 失败 errno=$errno $msg');
    }
    final data = body['data'];
    final token = data is Map ? '${data['access_token'] ?? ''}'.trim() : '';
    if (token.isEmpty) {
      throw StateError('OPPO 获取 Token 响应中无 access_token');
    }
    return token;
  }

  /// 与官方 demo / apkgo 一致：参数按 key ASCII 升序，`k=v&…` 后 HMAC-SHA256。
  static String _apiSign(Map<String, String> params, String clientSecret) {
    final keys = params.keys.toList()..sort();
    final payload = keys.map((k) => '$k=${params[k] ?? ''}').join('&');
    final digest = Hmac(sha256, utf8.encode(clientSecret))
        .convert(utf8.encode(payload));
    return digest.toString();
  }
}

class OppoAppDetail {
  const OppoAppDetail({
    this.versionName = '',
    this.versionCode = '',
    this.updateDesc = '',
    this.testDesc = '',
    this.appName = '',
  });

  final String versionName;
  final String versionCode;
  final String updateDesc;
  final String testDesc;
  final String appName;
}
