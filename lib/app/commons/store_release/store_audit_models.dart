enum StoreAuditStatus {
  reviewing,
  approved,
  released,
  rejected,
  withdrawn,
  unknown,
  error,
  needLogin,
}

extension StoreAuditStatusX on StoreAuditStatus {
  String get label {
    switch (this) {
      case StoreAuditStatus.reviewing:
        return '审核中';
      case StoreAuditStatus.approved:
        return '已通过待上架';
      case StoreAuditStatus.released:
        return '已上架';
      case StoreAuditStatus.rejected:
        return '被拒';
      case StoreAuditStatus.withdrawn:
        return '已撤回';
      case StoreAuditStatus.unknown:
        return '未知';
      case StoreAuditStatus.error:
        return '查询失败';
      case StoreAuditStatus.needLogin:
        return '需重新登录';
    }
  }

  /// 飞书汇总表用的状态图标。
  String get icon {
    switch (this) {
      case StoreAuditStatus.reviewing:
        return '⏳';
      case StoreAuditStatus.approved:
        return '🟦';
      case StoreAuditStatus.released:
        return '✅';
      case StoreAuditStatus.rejected:
        return '❌';
      case StoreAuditStatus.withdrawn:
        return '↩️';
      case StoreAuditStatus.unknown:
        return '❓';
      case StoreAuditStatus.error:
        return '⚠️';
      case StoreAuditStatus.needLogin:
        return '🔑';
    }
  }

  String get iconLabel => '$icon $label';
}

class StoreAuditResult {
  StoreAuditResult({
    required this.channelId,
    required this.channelName,
    required this.status,
    this.onlineVersion = '',
    this.reviewingVersion = '',
    this.rejectReason = '',
    this.consoleUrl = '',
    this.source = '',
    this.message = '',
  });

  final String channelId;
  final String channelName;
  final StoreAuditStatus status;
  final String onlineVersion;
  final String reviewingVersion;
  final String rejectReason;
  final String consoleUrl;
  final String source;
  final String message;
}

class StoreSubmitResult {
  StoreSubmitResult({
    required this.channelId,
    required this.channelName,
    required this.success,
    this.message = '',
    this.apkPath = '',
    this.detail = '',
  });

  final String channelId;
  final String channelName;
  final bool success;
  final String message;
  final String apkPath;
  final String detail;
}
