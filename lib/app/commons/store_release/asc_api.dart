import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// App Store Connect API（JWT ES256）。
///
/// 依赖本机已配置的 Key ID / Issuer ID / .p8 私钥。
class AscApi {
  AscApi({
    required this.keyId,
    required this.issuerId,
    required this.privateKeyPath,
    required this.appId,
    Dio? dio,
  }) : _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: 'https://api.appstoreconnect.apple.com',
                connectTimeout: const Duration(seconds: 30),
                receiveTimeout: const Duration(seconds: 60),
              ),
            );

  final String keyId;
  final String issuerId;
  final String privateKeyPath;
  final String appId;
  final Dio _dio;

  bool get isConfigured =>
      keyId.trim().isNotEmpty &&
      issuerId.trim().isNotEmpty &&
      privateKeyPath.trim().isNotEmpty &&
      File(privateKeyPath).existsSync();

  /// 可绑包 / 提审的 App Store Version 状态（不含已上架）。
  static const editableAppStoreStates = <String>[
    'PREPARE_FOR_SUBMISSION',
    'READY_FOR_REVIEW',
    'DEVELOPER_REJECTED',
    'REJECTED',
    'METADATA_REJECTED',
    'INVALID_BINARY',
    'WAITING_FOR_EXPORT_COMPLIANCE',
  ];

  /// [editableOnly] 为 true 时只返回可绑包/提审的版本（不含已上架）；
  /// false 时拉全量（审核状态轮询用）。
  Future<Map<String, dynamic>> getAppStoreVersions({
    int limit = 50,
    bool editableOnly = true,
  }) async {
    final token = await _makeJwt();
    // 注意：此 endpoint 不支持 sort，传 sort 会 400。
    // ASC 默认常先返回已上架旧版，limit 再大也容易把可提审版本挤掉，
    // 所以提审列表优先按可编辑状态过滤。
    var body = await _fetchAppStoreVersionsPage(
      token: token,
      limit: limit,
      stateFilter: editableOnly ? editableAppStoreStates : null,
    );
    var list = _asVersionList(body);
    if (editableOnly) {
      list = list.where((v) => _isEditableState(_versionStateOf(v))).toList();
      // 服务端状态过滤偶发空结果时，退回拉一页再客户端筛，避免「已创建却选不到」。
      if (list.isEmpty) {
        body = await _fetchAppStoreVersionsPage(
          token: token,
          limit: limit.clamp(1, 200),
          stateFilter: null,
        );
        list = _asVersionList(body)
            .where((v) => _isEditableState(_versionStateOf(v)))
            .toList();
      }
    }
    list.sort(_compareVersionForSubmit);
    body['data'] = list;
    return body;
  }

  /// 创建 iOS App Store Version（ASC POST）。
  Future<Map<String, dynamic>> createAppStoreVersion(
    String versionString,
  ) async {
    final ver = versionString.trim();
    if (ver.isEmpty) {
      throw StateError('versionString 为空，无法创建 App Store Version');
    }
    final token = await _makeJwt();
    final resp = await _dio.post(
      '/v1/appStoreVersions',
      data: {
        'data': {
          'type': 'appStoreVersions',
          'attributes': {
            'platform': 'IOS',
            'versionString': ver,
          },
          'relationships': {
            'app': {
              'data': {'type': 'apps', 'id': appId},
            },
          },
        },
      },
      options: Options(headers: {'Authorization': 'Bearer $token'}),
    );
    final data = resp.data;
    if (data is Map && data['data'] is Map) {
      return Map<String, dynamic>.from(data['data'] as Map);
    }
    throw StateError('创建 App Store Version 失败：响应无 data');
  }

  /// 解析可提审 Version：优先 [preferredVersionId]，否则按 [versionString]
  /// 匹配已有可编辑版本；仍没有则自动创建。
  Future<String> ensureEditableVersionId({
    required String versionString,
    String? preferredVersionId,
  }) async {
    final ver = versionString.trim();
    final preferred = preferredVersionId?.trim() ?? '';
    final body = await getAppStoreVersions(editableOnly: true);
    final list = _asVersionList(body);

    if (preferred.isNotEmpty) {
      for (final v in list) {
        if ('${v['id']}' == preferred) return preferred;
      }
    }
    if (ver.isNotEmpty) {
      for (final v in list) {
        if (_versionStringOf(v) == ver) return '${v['id']}';
      }
      final created = await createAppStoreVersion(ver);
      final id = '${created['id'] ?? ''}'.trim();
      if (id.isEmpty) {
        throw StateError('已创建版本 $ver，但未返回 id');
      }
      return id;
    }
    if (list.isNotEmpty) return '${list.first['id']}';
    throw StateError(
      '没有可提审的 App Store Version，且 TestFlight 构建缺少 marketing version，无法自动创建',
    );
  }

  Future<Map<String, dynamic>> _fetchAppStoreVersionsPage({
    required String token,
    required int limit,
    List<String>? stateFilter,
  }) async {
    final query = <String, dynamic>{
      'limit': limit.clamp(1, 200),
      'filter[platform]': 'IOS',
      'include': 'build',
      // 同时要 state 字段，方便下拉展示
      'fields[appStoreVersions]':
          'platform,versionString,appStoreState,appVersionState,createdDate',
    };
    if (stateFilter != null && stateFilter.isNotEmpty) {
      // 新旧字段都试：部分账号已迁到 appVersionState
      query['filter[appStoreState]'] = stateFilter.join(',');
    }
    try {
      final resp = await _dio.get(
        '/v1/apps/$appId/appStoreVersions',
        queryParameters: query,
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      // filter[appStoreState] 若已弃用，改试 appVersionState
      if (stateFilter == null || e.response?.statusCode != 400) rethrow;
      query.remove('filter[appStoreState]');
      query['filter[appVersionState]'] = stateFilter.join(',');
      final resp = await _dio.get(
        '/v1/apps/$appId/appStoreVersions',
        queryParameters: query,
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      return Map<String, dynamic>.from(resp.data as Map);
    }
  }

  static List<Map<String, dynamic>> _asVersionList(Map<String, dynamic> body) {
    final data = body['data'];
    if (data is! List) return <Map<String, dynamic>>[];
    return data.whereType<Map>().map(Map<String, dynamic>.from).toList();
  }

  static String _versionStringOf(Map<String, dynamic> version) {
    final attrs = version['attributes'];
    if (attrs is! Map) return '';
    return '${attrs['versionString'] ?? ''}'.trim();
  }

  static String _versionStateOf(Map<String, dynamic> version) {
    final attrs = version['attributes'];
    if (attrs is! Map) return '';
    final s =
        '${attrs['appStoreState'] ?? attrs['appVersionState'] ?? attrs['state'] ?? ''}'
            .trim();
    return s.toUpperCase();
  }

  static bool _isEditableState(String state) =>
      editableAppStoreStates.contains(state.toUpperCase());

  /// 可提审优先，再按版本号倒序。
  static int _compareVersionForSubmit(
    Map<String, dynamic> a,
    Map<String, dynamic> b,
  ) {
    final ea = _isEditableState(_versionStateOf(a));
    final eb = _isEditableState(_versionStateOf(b));
    if (ea != eb) return ea ? -1 : 1;
    return compareVersionDesc(_versionStringOf(a), _versionStringOf(b));
  }

  /// 语义版本倒序：3.5.100 > 3.5.99 > 3.4.0。
  static int compareVersionDesc(String a, String b) {
    final pa = a.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final pb = b.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final n = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < n; i++) {
      final x = i < pa.length ? pa[i] : 0;
      final y = i < pb.length ? pb[i] : 0;
      if (x != y) return y.compareTo(x);
    }
    return b.compareTo(a);
  }

  /// 拉取 TestFlight / ASC 构建。
  ///
  /// [marketingVersion] 非空时走 `filter[preReleaseVersion.version]`，
  /// 避免只拉最近 N 条导致目标版本被挤出列表。
  /// [processingStates] 默认仅 VALID；查「处理中」时可传入 PROCESSING 等。
  Future<List<Map<String, dynamic>>> listValidBuilds({
    int limit = 200,
    String? marketingVersion,
    List<String> processingStates = const ['VALID'],
  }) async {
    final token = await _makeJwt();
    final ver = marketingVersion?.trim() ?? '';
    final states = processingStates
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
    final resp = await _dio.get(
      '/v1/builds',
      queryParameters: {
        'filter[app]': appId,
        if (states.isNotEmpty) 'filter[processingState]': states.join(','),
        'sort': '-uploadedDate',
        'limit': limit.clamp(1, 200),
        if (ver.isNotEmpty) 'filter[preReleaseVersion.version]': ver,
        // marketing version + TestFlight「测试备注 / What to Test」
        'include': 'preReleaseVersion,betaBuildLocalizations',
        'fields[preReleaseVersions]': 'version',
        'fields[betaBuildLocalizations]': 'whatsNew,locale',
        // ASC sparse fieldsets 同时裁属性和关系；不写上关系名时
        // relationships / include 链接会丢，导致 testNotes 永远映射不到。
        'fields[builds]':
            'version,uploadedDate,processingState,expirationDate,'
            'usesNonExemptEncryption,preReleaseVersion,betaBuildLocalizations',
      },
      options: Options(headers: {'Authorization': 'Bearer $token'}),
    );
    final data = resp.data;
    if (data is! Map || data['data'] is! List) return const [];

    final marketingByPrvId = <String, String>{};
    final notesByLocId = <String, String>{};
    final included = data['included'];
    if (included is List) {
      for (final item in included.whereType<Map>()) {
        final type = '${item['type']}';
        final id = '${item['id'] ?? ''}';
        final attrs = item['attributes'] is Map
            ? Map<String, dynamic>.from(item['attributes'] as Map)
            : const <String, dynamic>{};
        if (type == 'preReleaseVersions') {
          final ver = '${attrs['version'] ?? ''}'.trim();
          if (id.isNotEmpty && ver.isNotEmpty) {
            marketingByPrvId[id] = ver;
          }
        } else if (type == 'betaBuildLocalizations') {
          final note = '${attrs['whatsNew'] ?? ''}'.trim();
          if (id.isNotEmpty && note.isNotEmpty) {
            notesByLocId[id] = note;
          }
        }
      }
    }

    return (data['data'] as List)
        .whereType<Map>()
        .map((e) {
          final map = Map<String, dynamic>.from(e);
          final attrs = map['attributes'] is Map
              ? Map<String, dynamic>.from(map['attributes'] as Map)
              : <String, dynamic>{};
          final rel = map['relationships'];
          if (rel is Map && rel['preReleaseVersion'] is Map) {
            final prv = Map<String, dynamic>.from(
              rel['preReleaseVersion'] as Map,
            );
            final prvData = prv['data'];
            final prvId = prvData is Map ? '${prvData['id'] ?? ''}' : '';
            final marketing = marketingByPrvId[prvId];
            if (marketing != null && marketing.isNotEmpty) {
              attrs['marketingVersion'] = marketing;
            }
          }
          // 按版本过滤查询时，ASC 偶发不回 include/preReleaseVersion；
          // 仍把请求版本写回，避免客户端二次过滤把结果全部丢掉。
          if (ver.isNotEmpty &&
              '${attrs['marketingVersion'] ?? ''}'.trim().isEmpty) {
            attrs['marketingVersion'] = ver;
          }
          // 汇总各 locale 的 What to Test 备注（分支/环境等多写在这里）
          if (rel is Map && rel['betaBuildLocalizations'] is Map) {
            final locs = Map<String, dynamic>.from(
              rel['betaBuildLocalizations'] as Map,
            );
            final locData = locs['data'];
            final notes = <String>[];
            if (locData is List) {
              for (final item in locData.whereType<Map>()) {
                final locId = '${item['id'] ?? ''}';
                final note = notesByLocId[locId];
                if (note != null &&
                    note.isNotEmpty &&
                    !notes.contains(note)) {
                  notes.add(note);
                }
              }
            }
            if (notes.isNotEmpty) {
              attrs['testNotes'] = notes.join('\n---\n');
            }
          }
          map['attributes'] = attrs;
          return map;
        })
        .toList(growable: false);
  }

  /// 为指定 version 绑定 build 并提交审核（简化流程）。
  ///
  /// [versionId] 为 App Store Version 的 ASC id；[buildId] 为 Build 资源 id。
  Future<void> attachBuildAndSubmit({
    required String versionId,
    required String buildId,
    required String whatsNew,
  }) async {
    final token = await _makeJwt();
    final headers = {'Authorization': 'Bearer $token'};

    // 绑定 build
    await _dio.patch(
      '/v1/appStoreVersions/$versionId',
      data: {
        'data': {
          'type': 'appStoreVersions',
          'id': versionId,
          'relationships': {
            'build': {
              'data': {'type': 'builds', 'id': buildId},
            },
          },
        },
      },
      options: Options(headers: headers),
    );

    // 本地化更新说明（zh-Hans 优先；失败则忽略由控制台补）
    try {
      final locs = await _dio.get(
        '/v1/appStoreVersions/$versionId/appStoreVersionLocalizations',
        options: Options(headers: headers),
      );
      final list = (locs.data is Map && locs.data['data'] is List)
          ? locs.data['data'] as List
          : const [];
      for (final item in list.whereType<Map>()) {
        final id = '${item['id']}';
        final attrs = item['attributes'] is Map
            ? Map<String, dynamic>.from(item['attributes'] as Map)
            : <String, dynamic>{};
        final locale = '${attrs['locale'] ?? ''}';
        if (locale.startsWith('zh')) {
          await _dio.patch(
            '/v1/appStoreVersionLocalizations/$id',
            data: {
              'data': {
                'type': 'appStoreVersionLocalizations',
                'id': id,
                'attributes': {'whatsNew': whatsNew},
              },
            },
            options: Options(headers: headers),
          );
          break;
        }
      }
    } catch (_) {
      // 更新说明非阻塞
    }

    // 现代 Review Submissions 流程（旧 appStoreVersionSubmissions POST 已废弃/移除）
    await _submitViaReviewSubmissions(
      headers: headers,
      versionId: versionId,
    );
  }

  /// Create reviewSubmission → add item → set submitted=true.
  Future<void> _submitViaReviewSubmissions({
    required Map<String, String> headers,
    required String versionId,
  }) async {
    // 复用未提交的 READY_FOR_REVIEW shell（若有），否则新建
    String? submissionId;
    try {
      final existing = await _dio.get(
        '/v1/reviewSubmissions',
        queryParameters: {
          'filter[app]': appId,
          'filter[platform]': 'IOS',
          'filter[state]': 'READY_FOR_REVIEW',
          'limit': 5,
        },
        options: Options(headers: headers),
      );
      final list = (existing.data is Map && existing.data['data'] is List)
          ? existing.data['data'] as List
          : const [];
      if (list.isNotEmpty && list.first is Map) {
        submissionId = '${(list.first as Map)['id'] ?? ''}'.trim();
        if (submissionId.isEmpty) submissionId = null;
      }
    } catch (_) {
      // 列表失败则直接创建
    }

    if (submissionId == null) {
      final created = await _dio.post(
        '/v1/reviewSubmissions',
        data: {
          'data': {
            'type': 'reviewSubmissions',
            'attributes': {'platform': 'IOS'},
            'relationships': {
              'app': {
                'data': {'type': 'apps', 'id': appId},
              },
            },
          },
        },
        options: Options(headers: headers),
      );
      final data = created.data;
      if (data is! Map || data['data'] is! Map) {
        throw StateError('创建 reviewSubmission 失败：响应无 data');
      }
      submissionId = '${(data['data'] as Map)['id'] ?? ''}'.trim();
      if (submissionId.isEmpty) {
        throw StateError('创建 reviewSubmission 失败：未返回 id');
      }
    }

    await _dio.post(
      '/v1/reviewSubmissionItems',
      data: {
        'data': {
          'type': 'reviewSubmissionItems',
          'relationships': {
            'reviewSubmission': {
              'data': {'type': 'reviewSubmissions', 'id': submissionId},
            },
            'appStoreVersion': {
              'data': {'type': 'appStoreVersions', 'id': versionId},
            },
          },
        },
      },
      options: Options(headers: headers),
    );

    await _dio.patch(
      '/v1/reviewSubmissions/$submissionId',
      data: {
        'data': {
          'type': 'reviewSubmissions',
          'id': submissionId,
          'attributes': {'submitted': true},
        },
      },
      options: Options(headers: headers),
    );
  }

  Future<String> _makeJwt() async {
    final pem = await File(privateKeyPath).readAsString();
    final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final header = {
      'alg': 'ES256',
      'kid': keyId,
      'typ': 'JWT',
    };
    final payload = {
      'iss': issuerId,
      'iat': now,
      'exp': now + 20 * 60,
      'aud': 'appstoreconnect-v1',
    };

    final headerB64 = _b64Url(utf8.encode(jsonEncode(header)));
    final payloadB64 = _b64Url(utf8.encode(jsonEncode(payload)));
    final signingInput = '$headerB64.$payloadB64';

    final signature = _signEs256(pem, utf8.encode(signingInput));
    return '$signingInput.${_b64Url(signature)}';
  }

  /// 使用 OpenSSL 对 ES256 签名（避免引入额外 JWT 包，桌面环境通常有 openssl）。
  Uint8List _signEs256(String pem, List<int> data) {
    final tmpDir = Directory.systemTemp.createTempSync('asc_jwt_');
    try {
      final keyFile = File('${tmpDir.path}/key.p8')..writeAsStringSync(pem);
      final dataFile = File('${tmpDir.path}/data.bin')
        ..writeAsBytesSync(data);
      final outFile = File('${tmpDir.path}/sig.der');

      final result = Process.runSync(
        'openssl',
        [
          'dgst',
          '-sha256',
          '-sign',
          keyFile.path,
          '-out',
          outFile.path,
          dataFile.path,
        ],
      );
      if (result.exitCode != 0) {
        throw StateError('openssl 签名失败: ${result.stderr}');
      }
      final der = outFile.readAsBytesSync();
      return _derEcdsaToJose(der);
    } finally {
      try {
        tmpDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  }

  /// ECDSA DER → JWT JOSE 原始 R||S（各 32 字节）。
  Uint8List _derEcdsaToJose(Uint8List der) {
    // 简化 DER 解析 SEQUENCE { INT r, INT s }
    var i = 0;
    if (der[i++] != 0x30) throw StateError('非法 DER');
    i++; // seq len
    if (der[i++] != 0x02) throw StateError('非法 DER r');
    final rLen = der[i++];
    var r = der.sublist(i, i + rLen);
    i += rLen;
    if (der[i++] != 0x02) throw StateError('非法 DER s');
    final sLen = der[i++];
    var s = der.sublist(i, i + sLen);

    r = _toFixed32(r);
    s = _toFixed32(s);
    return Uint8List.fromList([...r, ...s]);
  }

  Uint8List _toFixed32(Uint8List input) {
    var bytes = input;
    while (bytes.isNotEmpty && bytes.first == 0) {
      bytes = bytes.sublist(1);
    }
    if (bytes.length > 32) {
      bytes = bytes.sublist(bytes.length - 32);
    }
    if (bytes.length == 32) return Uint8List.fromList(bytes);
    return Uint8List.fromList([
      ...List<int>.filled(32 - bytes.length, 0),
      ...bytes,
    ]);
  }

  String _b64Url(List<int> bytes) {
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  /// 从 Dio/ASC 错误里抽出可读 detail（避免整段 DioException 刷屏）。
  static String formatError(Object e) {
    if (e is DioException) {
      final data = e.response?.data;
      if (data is Map && data['errors'] is List) {
        final parts = <String>[];
        for (final err in (data['errors'] as List).whereType<Map>()) {
          final code = '${err['code'] ?? ''}'.trim();
          final detail = '${err['detail'] ?? err['title'] ?? ''}'.trim();
          if (detail.isEmpty) continue;
          parts.add(code.isEmpty ? detail : '$code: $detail');
        }
        if (parts.isNotEmpty) {
          final status = e.response?.statusCode;
          return status == null ? parts.join('; ') : 'HTTP $status · ${parts.join('; ')}';
        }
      }
      final status = e.response?.statusCode;
      if (status != null) return 'HTTP $status · ${e.message ?? e}';
    }
    return '$e';
  }
}

/// 解析 ASC version 状态为业务枚举文案。
StoreAuditStatusLike parseAscVersionState(String? state) {
  switch ((state ?? '').toUpperCase()) {
    case 'WAITING_FOR_REVIEW':
    case 'IN_REVIEW':
    case 'WAITING_FOR_EXPORT_COMPLIANCE':
    case 'PENDING_APPLE_RELEASE':
      return StoreAuditStatusLike.reviewing;
    case 'PENDING_DEVELOPER_RELEASE':
      return StoreAuditStatusLike.approved;
    case 'READY_FOR_SALE':
      return StoreAuditStatusLike.released;
    case 'REJECTED':
    case 'DEVELOPER_REJECTED':
    case 'METADATA_REJECTED':
    case 'INVALID_BINARY':
      return StoreAuditStatusLike.rejected;
    default:
      return StoreAuditStatusLike.unknown;
  }
}

enum StoreAuditStatusLike {
  reviewing,
  approved,
  released,
  rejected,
  unknown,
}
