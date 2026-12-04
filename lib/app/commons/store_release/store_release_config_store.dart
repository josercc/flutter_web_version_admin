import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'store_channel.dart';

/// 本机配置（飞书 Webhook、ASC、apkgo、Jenkins、各店 API 凭证等）。
class StoreReleaseConfigStore {
  StoreReleaseConfigStore._();
  static final instance = StoreReleaseConfigStore._();

  static const _key = 'store_release_config_v1';

  String feishuWebhook = '';
  String watchVersion = '';
  String apkgoBin = 'apkgo';
  /// 应用生成的 apkgo.yaml 绝对路径（保存设置时写入）。
  String apkgoConfigPath = '';
  String ascKeyId = '';
  String ascIssuerId = '';
  String ascPrivateKeyPath = '';
  String ascAppId = '6446107103';
  String packageName = 'com.winner.metaapp';
  String jenkinsJobName = 'build_winner_app_binary_2.0';
  /// 例：http://10.10.48.24:8080 （IP 常变，每次手动改）
  String jenkinsRoot = '';
  String jenkinsUser = '';
  String jenkinsPassword = '';
  String localApkDir = '';

  /// 审核查询页勾选（与安卓提审独立）。
  Set<String> auditSelectedChannelIds = {
    for (final c in kStoreChannels.where((e) => e.supportsAuditQuery)) c.id,
  };

  /// 安卓提审页勾选（与审核查询独立）。
  Set<String> androidSelectedChannelIds = {
    for (final c in kStoreChannels.where((e) => e.isAndroid)) c.id,
  };

  /// channelId → { apkgo 字段名 → 值 }，仅存本机。
  Map<String, Map<String, String>> storeCredentials = {};

  Map<String, String> credentialsFor(String channelId) {
    final existing = storeCredentials[channelId];
    if (existing == null) {
      final created = <String, String>{};
      storeCredentials[channelId] = created;
      return created;
    }
    return existing;
  }

  void setCredential(String channelId, String field, String value) {
    credentialsFor(channelId)[field] = value;
  }

  Future<void> load() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_key);
    if (raw == null || raw.isEmpty) return;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      feishuWebhook = '${map['feishuWebhook'] ?? ''}';
      watchVersion = '${map['watchVersion'] ?? ''}';
      apkgoBin = '${map['apkgoBin'] ?? 'apkgo'}';
      apkgoConfigPath = '${map['apkgoConfigPath'] ?? ''}';
      ascKeyId = '${map['ascKeyId'] ?? ''}';
      ascIssuerId = '${map['ascIssuerId'] ?? ''}';
      ascPrivateKeyPath = '${map['ascPrivateKeyPath'] ?? ''}';
      ascAppId = '${map['ascAppId'] ?? '6446107103'}';
      packageName = '${map['packageName'] ?? 'com.winner.metaapp'}';
      jenkinsJobName =
          '${map['jenkinsJobName'] ?? 'build_winner_app_binary_2.0'}';
      jenkinsRoot = '${map['jenkinsRoot'] ?? ''}';
      jenkinsUser = '${map['jenkinsUser'] ?? ''}';
      jenkinsPassword = '${map['jenkinsPassword'] ?? ''}';
      localApkDir = '${map['localApkDir'] ?? ''}';
      final legacyIds = map['selectedChannelIds'];
      final legacySet = legacyIds is List && legacyIds.isNotEmpty
          ? legacyIds.map((e) => '$e').toSet()
          : null;
      final auditIds = map['auditSelectedChannelIds'];
      if (auditIds is List && auditIds.isNotEmpty) {
        auditSelectedChannelIds = auditIds.map((e) => '$e').toSet();
      } else if (legacySet != null) {
        auditSelectedChannelIds = legacySet
            .where(
              (id) => storeChannelById(id)?.supportsAuditQuery ?? false,
            )
            .toSet();
      }
      final androidIds = map['androidSelectedChannelIds'];
      if (androidIds is List && androidIds.isNotEmpty) {
        androidSelectedChannelIds = androidIds.map((e) => '$e').toSet();
      } else if (legacySet != null) {
        androidSelectedChannelIds = legacySet
            .where((id) => storeChannelById(id)?.isAndroid ?? false)
            .toSet();
      }
      storeCredentials = {};
      final creds = map['storeCredentials'];
      if (creds is Map) {
        for (final e in creds.entries) {
          final channelId = '${e.key}';
          final rawFields = e.value;
          if (rawFields is! Map) continue;
          storeCredentials[channelId] = {
            for (final f in rawFields.entries) '${f.key}': '${f.value ?? ''}',
          };
        }
      }
    } catch (_) {
      // ignore corrupt config
    }
  }

  Future<void> save() async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(
      _key,
      jsonEncode({
        'feishuWebhook': feishuWebhook,
        'watchVersion': watchVersion,
        'apkgoBin': apkgoBin,
        'apkgoConfigPath': apkgoConfigPath,
        'ascKeyId': ascKeyId,
        'ascIssuerId': ascIssuerId,
        'ascPrivateKeyPath': ascPrivateKeyPath,
        'ascAppId': ascAppId,
        'packageName': packageName,
        'jenkinsJobName': jenkinsJobName,
        'jenkinsRoot': jenkinsRoot,
        'jenkinsUser': jenkinsUser,
        'jenkinsPassword': jenkinsPassword,
        'localApkDir': localApkDir,
        'auditSelectedChannelIds': auditSelectedChannelIds.toList(),
        'androidSelectedChannelIds': androidSelectedChannelIds.toList(),
        'storeCredentials': storeCredentials,
      }),
    );
  }
}
