import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

enum PrivacyDetectStatus {
  idle,
  downloading,
  submitting,
  running,
  passed,
  failed,
  needLogin,
  error,
}

extension PrivacyDetectStatusX on PrivacyDetectStatus {
  String get label {
    switch (this) {
      case PrivacyDetectStatus.idle:
        return '未检测';
      case PrivacyDetectStatus.downloading:
        return '下载中';
      case PrivacyDetectStatus.submitting:
        return '提交中';
      case PrivacyDetectStatus.running:
        return '检测中';
      case PrivacyDetectStatus.passed:
        return '通过';
      case PrivacyDetectStatus.failed:
        return '不通过';
      case PrivacyDetectStatus.needLogin:
        return '需登录';
      case PrivacyDetectStatus.error:
        return '失败';
    }
  }

  static PrivacyDetectStatus fromName(String? name) {
    return PrivacyDetectStatus.values.firstWhere(
      (e) => e.name == name,
      orElse: () => PrivacyDetectStatus.idle,
    );
  }
}

class PrivacyDetectTask {
  PrivacyDetectTask({
    required this.releaseKey,
    required this.releaseVersion,
    required this.buildVersion,
    required this.status,
    this.message = '',
    this.apkPath = '',
    this.submittedAt,
    this.updatedAt,
  });

  final String releaseKey;
  final String releaseVersion;
  final String buildVersion;
  PrivacyDetectStatus status;
  String message;
  String apkPath;
  DateTime? submittedAt;
  DateTime? updatedAt;

  Map<String, dynamic> toJson() => {
        'releaseKey': releaseKey,
        'releaseVersion': releaseVersion,
        'buildVersion': buildVersion,
        'status': status.name,
        'message': message,
        'apkPath': apkPath,
        'submittedAt': submittedAt?.toIso8601String(),
        'updatedAt': updatedAt?.toIso8601String(),
      };

  factory PrivacyDetectTask.fromJson(Map<String, dynamic> json) {
    return PrivacyDetectTask(
      releaseKey: '${json['releaseKey'] ?? ''}',
      releaseVersion: '${json['releaseVersion'] ?? ''}',
      buildVersion: '${json['buildVersion'] ?? ''}',
      status: PrivacyDetectStatusX.fromName('${json['status']}'),
      message: '${json['message'] ?? ''}',
      apkPath: '${json['apkPath'] ?? ''}',
      submittedAt: DateTime.tryParse('${json['submittedAt'] ?? ''}'),
      updatedAt: DateTime.tryParse('${json['updatedAt'] ?? ''}'),
    );
  }
}

/// 本机记录各 Winner 版本的检测状态。
class PrivacyDetectTaskStore {
  PrivacyDetectTaskStore._();
  static final instance = PrivacyDetectTaskStore._();

  static const _key = 'privacy_detect_tasks_v1';

  final Map<String, PrivacyDetectTask> _tasks = {};

  Map<String, PrivacyDetectTask> get tasks =>
      Map.unmodifiable(_tasks);

  Future<void> load() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_key);
    _tasks.clear();
    if (raw == null || raw.isEmpty) return;
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      for (final item in list) {
        if (item is! Map) continue;
        final t = PrivacyDetectTask.fromJson(Map<String, dynamic>.from(item));
        if (t.releaseKey.isEmpty) continue;
        _tasks[t.releaseKey] = t;
      }
    } catch (_) {}
  }

  Future<void> save() async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(
      _key,
      jsonEncode(_tasks.values.map((e) => e.toJson()).toList()),
    );
  }

  PrivacyDetectTask? get(String releaseKey) => _tasks[releaseKey];

  Future<PrivacyDetectTask> upsert(PrivacyDetectTask task) async {
    task.updatedAt = DateTime.now();
    _tasks[task.releaseKey] = task;
    await save();
    return task;
  }
}
