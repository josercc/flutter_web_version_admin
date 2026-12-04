/// 一键提审过程中的结构化日志，按平台/阶段展示进度与结果。
enum StoreOpLogKind {
  /// 流程说明（开始、匹配、跳过等）
  info,
  /// 从 Jenkins / 本地取包
  download,
  /// 上传 APK 到商店
  upload,
  /// 鉴权 / 提交审核等中间阶段
  phase,
  /// HTTP / CLI 请求相关
  request,
  /// 最终成功/失败
  result,
  /// 错误
  error,
}

extension StoreOpLogKindX on StoreOpLogKind {
  String get label {
    switch (this) {
      case StoreOpLogKind.info:
        return '流程';
      case StoreOpLogKind.download:
        return '下载';
      case StoreOpLogKind.upload:
        return '上传';
      case StoreOpLogKind.phase:
        return '阶段';
      case StoreOpLogKind.request:
        return '请求';
      case StoreOpLogKind.result:
        return '结果';
      case StoreOpLogKind.error:
        return '错误';
    }
  }
}

class StoreOpLog {
  StoreOpLog({
    required this.kind,
    required this.message,
    DateTime? time,
    this.channelId = '',
    this.channelName = '',
    this.detail = '',
    this.progress,
    this.success,
  }) : time = time ?? DateTime.now();

  final DateTime time;
  final String channelId;
  final String channelName;
  final StoreOpLogKind kind;
  final String message;
  final String detail;

  /// 0~1，下载/上传字节进度；null 表示无确定进度。
  final double? progress;

  /// 仅 result / 部分错误使用。
  final bool? success;

  bool get isGlobal => channelId.isEmpty;

  String get timeLabel {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
  }

  String get platformLabel =>
      channelName.isNotEmpty ? channelName : (isGlobal ? '全局' : channelId);
}
