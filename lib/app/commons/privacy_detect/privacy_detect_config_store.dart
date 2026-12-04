import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 安卓隐私检测本机配置（Zealot / vivo），密钥不入库。
class PrivacyDetectConfigStore {
  PrivacyDetectConfigStore._();
  static final instance = PrivacyDetectConfigStore._();

  static const _key = 'privacy_detect_config_v1';

  String zealotBaseUrl = 'https://app.winnermedical.com';
  String zealotToken = '';
  String zealotWinnerChannelKey = '';
  /// Winner 渠道「访问密码」（密码保护下载页时必填）。
  String zealotChannelPassword = '';
  String vivoUsername = '';
  String vivoPassword = '';
  String packageName = 'com.winner.metaapp';

  /// 云测「创建自动化任务」页（可按控制台实际地址改）。
  /// 注入时会自动追加 `testModules=7` 预勾选隐私测试。
  String vivoCreateTestUrl =
      'https://dev.vivo.com.cn/vcl/#/auto-test/task/create';

  /// 最近提测结果页。
  String vivoPrivacyReportUrl =
      'https://dev.vivo.com.cn/vcl/#/auto-test/latest-result/result';

  /// 测试任务 / APK 列表页。
  String vivoApkListUrl =
      'https://dev.vivo.com.cn/vcl/#/auto-test/apk/list';

  /// 隐私政策链接（勾选隐私测试后必填，http/https）。
  String vivoPrivacyPolicyUrl = '';

  /// 应用一级分类名称（精确或包含匹配；空则选列表第一项）。
  String vivoFirstTypeName = '';

  /// 应用二级分类名称（精确或包含匹配；空则选列表第一项）。
  String vivoSecondTypeName = '';

  Future<void> load() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_key);
    if (raw == null || raw.isEmpty) return;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      zealotBaseUrl =
          '${map['zealotBaseUrl'] ?? 'https://app.winnermedical.com'}'.trim();
      if (zealotBaseUrl.isEmpty) {
        zealotBaseUrl = 'https://app.winnermedical.com';
      }
      zealotToken = '${map['zealotToken'] ?? ''}';
      zealotWinnerChannelKey = '${map['zealotWinnerChannelKey'] ?? ''}';
      zealotChannelPassword = '${map['zealotChannelPassword'] ?? ''}';
      vivoUsername = '${map['vivoUsername'] ?? ''}';
      vivoPassword = '${map['vivoPassword'] ?? ''}';
      packageName = '${map['packageName'] ?? 'com.winner.metaapp'}';
      if (packageName.trim().isEmpty) packageName = 'com.winner.metaapp';
      vivoCreateTestUrl =
          '${map['vivoCreateTestUrl'] ?? vivoCreateTestUrl}'.trim();
      if (vivoCreateTestUrl.isEmpty) {
        vivoCreateTestUrl =
            'https://dev.vivo.com.cn/vcl/#/auto-test/task/create';
      }
      vivoPrivacyReportUrl =
          '${map['vivoPrivacyReportUrl'] ?? vivoPrivacyReportUrl}'.trim();
      if (vivoPrivacyReportUrl.isEmpty) {
        vivoPrivacyReportUrl =
            'https://dev.vivo.com.cn/vcl/#/auto-test/latest-result/result';
      }
      vivoApkListUrl = '${map['vivoApkListUrl'] ?? vivoApkListUrl}'.trim();
      if (vivoApkListUrl.isEmpty) {
        vivoApkListUrl = 'https://dev.vivo.com.cn/vcl/#/auto-test/apk/list';
      }
      vivoPrivacyPolicyUrl = '${map['vivoPrivacyPolicyUrl'] ?? ''}'.trim();
      vivoFirstTypeName = '${map['vivoFirstTypeName'] ?? ''}'.trim();
      vivoSecondTypeName = '${map['vivoSecondTypeName'] ?? ''}'.trim();
    } catch (_) {
      // ignore corrupt config
    }
  }

  Future<void> save() async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(
      _key,
      jsonEncode({
        'zealotBaseUrl': zealotBaseUrl,
        'zealotToken': zealotToken,
        'zealotWinnerChannelKey': zealotWinnerChannelKey,
        'zealotChannelPassword': zealotChannelPassword,
        'vivoUsername': vivoUsername,
        'vivoPassword': vivoPassword,
        'packageName': packageName,
        'vivoCreateTestUrl': vivoCreateTestUrl,
        'vivoPrivacyReportUrl': vivoPrivacyReportUrl,
        'vivoApkListUrl': vivoApkListUrl,
        'vivoPrivacyPolicyUrl': vivoPrivacyPolicyUrl,
        'vivoFirstTypeName': vivoFirstTypeName,
        'vivoSecondTypeName': vivoSecondTypeName,
      }),
    );
  }

  /// 创建任务页：预勾选隐私测试项（modulId=7）。
  String get vivoCreateTestUrlWithPrivacy {
    final base = vivoCreateTestUrl.trim().isEmpty
        ? 'https://dev.vivo.com.cn/vcl/#/auto-test/task/create'
        : vivoCreateTestUrl.trim();
    if (base.contains('testModules=')) return base;
    final sep = base.contains('?') ? '&' : '?';
    // hash 路由：query 应在 # 后路径上
    if (base.contains('#/')) {
      final parts = base.split('#');
      final hash = parts.length > 1 ? parts.sublist(1).join('#') : '';
      final hashSep = hash.contains('?') ? '&' : '?';
      return '${parts.first}#$hash${hashSep}testModules=7';
    }
    return '$base${sep}testModules=7';
  }

  bool get hasZealotConfig =>
      zealotBaseUrl.trim().isNotEmpty &&
      zealotWinnerChannelKey.trim().isNotEmpty;

  bool get hasVivoLogin =>
      vivoUsername.trim().isNotEmpty && vivoPassword.trim().isNotEmpty;
}
