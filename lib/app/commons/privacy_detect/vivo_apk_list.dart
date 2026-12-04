import 'privacy_detect_config_store.dart';
import 'privacy_detect_task_store.dart';
import 'vivo_session.dart';

class VivoApkListResult {
  VivoApkListResult({
    required this.status,
    required this.message,
    this.releaseVersion = '',
    this.buildVersion = '',
    this.statusLabel = '',
    this.rawRow = const [],
  });

  final PrivacyDetectStatus status;
  final String message;
  final String releaseVersion;
  final String buildVersion;

  /// 列表页状态列原文（如「检测通过」「测试中」）。
  final String statusLabel;
  final List<String> rawRow;
}

/// 打开 vivo APK/任务列表页，取第一条（通常最新）的版本号与提审/检测状态。
class VivoApkList {
  VivoApkList({PrivacyDetectConfigStore? config})
      : _config = config ?? PrivacyDetectConfigStore.instance;

  final PrivacyDetectConfigStore _config;

  Future<VivoApkListResult> fetchLatest() async {
    final VivoSessionSnapshot snap;
    try {
      snap = await _probeWithRetry();
    } on VivoWebviewClosedException catch (e) {
      return VivoApkListResult(
        status: PrivacyDetectStatus.needLogin,
        message: '$e（查询时请保持「vivo · 任务列表」窗口打开，勿用 ⌘W 关闭）',
      );
    } catch (e) {
      if (VivoSession.isWebviewGone(e)) {
        return VivoApkListResult(
          status: PrivacyDetectStatus.needLogin,
          message: 'vivo WebView 窗口已关闭，请勿关闭弹窗后重试（查询时请保持窗口打开）',
        );
      }
      rethrow;
    }

    if (snap.needCaptcha) {
      return VivoApkListResult(
        status: PrivacyDetectStatus.needLogin,
        message: '任务列表页需要验证码，请在已打开的 vivo 窗口完成验证后重试',
      );
    }
    if (!snap.looksLoggedIn && VivoSession.looksLikeLogin(snap.pageText)) {
      return VivoApkListResult(
        status: PrivacyDetectStatus.needLogin,
        message: '任务列表页未登录，请在已打开的 vivo 窗口完成登录后重试',
      );
    }

    final parsed = _parseLatest(snap);
    if (parsed == null) {
      return VivoApkListResult(
        status: PrivacyDetectStatus.running,
        message: '任务列表页未解析到版本行，请打开列表页确认是否有提测记录',
      );
    }

    final verLabel = [
      if (parsed.version.isNotEmpty) parsed.version,
      if (parsed.build.isNotEmpty) '(${parsed.build})',
    ].join(' ');
    final statusBit = parsed.statusLabel.isEmpty
        ? parsed.verdict.message
        : '${parsed.verdict.message}（列表状态「${parsed.statusLabel}」）';
    final msg = verLabel.isEmpty
        ? statusBit
        : '$statusBit · $verLabel';

    return VivoApkListResult(
      status: parsed.verdict.status,
      message: msg,
      releaseVersion: parsed.version,
      buildVersion: parsed.build,
      statusLabel: parsed.statusLabel,
      rawRow: parsed.rawRow,
    );
  }

  Future<VivoSessionSnapshot> _probeWithRetry() async {
    try {
      return await VivoSession.probeSession(
        url: _config.vivoApkListUrl,
        config: _config,
        autoLogin: true,
        keepOpen: false,
        keepOpenOnAuth: true,
        settle: const Duration(seconds: 6),
        windowTitle: 'vivo · 任务列表（请勿关闭）',
      );
    } on VivoWebviewClosedException {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      return VivoSession.probeSession(
        url: _config.vivoApkListUrl,
        config: _config,
        autoLogin: true,
        keepOpen: false,
        keepOpenOnAuth: true,
        settle: const Duration(seconds: 6),
        windowTitle: 'vivo · 任务列表（请勿关闭）',
      );
    }
  }

  ({
    String version,
    String build,
    String statusLabel,
    List<String> rawRow,
    ({PrivacyDetectStatus status, String message}) verdict,
  })? _parseLatest(VivoSessionSnapshot snap) {
    final fromTable = _fromTable(snap.tableHeaders, snap.tableRows);
    if (fromTable != null) return fromTable;
    return _fromPageText(snap.pageText);
  }

  ({
    String version,
    String build,
    String statusLabel,
    List<String> rawRow,
    ({PrivacyDetectStatus status, String message}) verdict,
  })? _fromTable(List<String> headers, List<List<String>> rows) {
    if (rows.isEmpty) return null;

    final nameIdx = _headerIndex(headers, const [
      '名称',
      '任务名称',
      '文件名',
      '包名',
      'apk名称',
      '应用名称',
      'filename',
      'name',
    ]);
    final versionIdx = _headerIndex(headers, const [
      '版本号',
      '应用版本',
      '软件版本',
      '客户端版本',
      '版本',
      'version',
      'versionname',
    ]);
    final buildIdx = _headerIndex(headers, const [
      'build',
      '构建号',
      '内部版本',
      'versioncode',
      '版本码',
    ]);
    final statusIdx = _headerIndex(headers, const [
      '状态',
      '检测状态',
      '测试状态',
      '审核状态',
      '提审状态',
      '结果',
      '检测结果',
      '测试结果',
    ]);

    for (final row in rows) {
      if (row.every((c) => c.trim().isEmpty)) continue;
      final joined = row.join(' ');
      // 跳过空数据 / 表头误抓
      if (_looksLikeHeaderRow(joined)) continue;

      var version = '';
      var build = '';
      var statusLabel = '';

      // 优先从名称拆分：3.5.100_1795692808 → version / build
      final nameCandidates = <String>[
        if (nameIdx >= 0 && nameIdx < row.length) row[nameIdx],
        if (versionIdx >= 0 && versionIdx < row.length) row[versionIdx],
        ...row,
      ];
      for (final cell in nameCandidates) {
        final split = _splitVersionBuildFromName(cell);
        if (split != null) {
          version = split.version;
          build = split.build;
          break;
        }
      }

      if (version.isEmpty && versionIdx >= 0 && versionIdx < row.length) {
        version = _extractVersion(row[versionIdx]);
      }
      if (build.isEmpty && buildIdx >= 0 && buildIdx < row.length) {
        build = _extractBuild(row[buildIdx]);
      }
      if (statusIdx >= 0 && statusIdx < row.length) {
        statusLabel = row[statusIdx].trim();
      }

      if (version.isEmpty || build.isEmpty) {
        final combo = _extractVersionInfo(joined);
        if (version.isEmpty) version = combo.version;
        if (build.isEmpty) build = combo.build;
      }
      if (statusLabel.isEmpty) {
        statusLabel = _guessStatusLabel(joined);
      }

      if (version.isEmpty && build.isEmpty && statusLabel.isEmpty) continue;

      final verdict = _judge(statusLabel.isNotEmpty ? statusLabel : joined);
      return (
        version: version,
        build: build,
        statusLabel: statusLabel,
        rawRow: row,
        verdict: verdict,
      );
    }
    return null;
  }

  ({
    String version,
    String build,
    String statusLabel,
    List<String> rawRow,
    ({PrivacyDetectStatus status, String message}) verdict,
  })? _fromPageText(String text) {
    final lines = text
        .split(RegExp(r'[\r\n]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    // 优先找带版本号 + 状态关键词的行
    for (final line in lines) {
      if (_looksLikeHeaderRow(line)) continue;
      final info = _extractVersionInfo(line);
      final statusLabel = _guessStatusLabel(line);
      if (info.version.isEmpty && info.build.isEmpty) continue;
      if (statusLabel.isEmpty && !_hasAnyStatusHint(line)) continue;
      final verdict = _judge(statusLabel.isNotEmpty ? statusLabel : line);
      return (
        version: info.version,
        build: info.build,
        statusLabel: statusLabel,
        rawRow: [line],
        verdict: verdict,
      );
    }

    // 退一步：全文抠第一组版本号，再用全文判状态
    final info = _extractVersionInfo(text);
    if (info.version.isEmpty && info.build.isEmpty) return null;
    final statusLabel = _guessStatusLabel(text);
    final verdict = _judge(statusLabel.isNotEmpty ? statusLabel : text);
    return (
      version: info.version,
      build: info.build,
      statusLabel: statusLabel,
      rawRow: const [],
      verdict: verdict,
    );
  }

  int _headerIndex(List<String> headers, List<String> keys) {
    for (var i = 0; i < headers.length; i++) {
      final h = headers[i].toLowerCase().replaceAll(RegExp(r'\s+'), '');
      for (final k in keys) {
        final key = k.toLowerCase().replaceAll(RegExp(r'\s+'), '');
        if (h.contains(key) || key.contains(h)) return i;
      }
    }
    return -1;
  }

  bool _looksLikeHeaderRow(String text) {
    final t = text.replaceAll(RegExp(r'\s+'), '');
    var hits = 0;
    for (final k in ['版本号', '版本', '状态', '操作', '提交时间', '创建时间', '包名']) {
      if (t.contains(k)) hits++;
    }
    return hits >= 2;
  }

  /// 从名称拆分：`3.5.100_1795692808` / `3.5.100-1795692808` / `3.5.100(1795692808)`.
  ({String version, String build})? _splitVersionBuildFromName(String raw) {
    final text = raw
        .trim()
        .replaceAll(RegExp(r'\.apk$', caseSensitive: false), '');
    if (text.isEmpty) return null;

    final combo = RegExp(
      r'(?:^|[^\d.])v?(\d+(?:\.\d+){1,4})\s*[_\-(\[]\s*(\d{6,})\s*[)\]]?',
      caseSensitive: false,
    ).firstMatch(' $text');
    if (combo != null) {
      return (version: combo.group(1)!, build: combo.group(2)!);
    }

    // 整段就是 version_build
    final exact = RegExp(
      r'^v?(\d+(?:\.\d+){1,4})_(\d{6,})$',
      caseSensitive: false,
    ).firstMatch(text);
    if (exact != null) {
      return (version: exact.group(1)!, build: exact.group(2)!);
    }
    return null;
  }

  String _extractVersion(String cell) {
    final split = _splitVersionBuildFromName(cell);
    if (split != null) return split.version;

    final labeled = RegExp(
      r'(?:版本号|应用版本|软件版本|版本)\s*[：:]\s*(v?\d+(?:\.\d+){1,4})',
      caseSensitive: false,
    ).firstMatch(cell);
    if (labeled != null) {
      return labeled.group(1)!.replaceFirst(RegExp(r'^[vV]'), '');
    }
    final m = RegExp(r'v?(\d+(?:\.\d+){1,4})').firstMatch(cell);
    return m?.group(1) ?? '';
  }

  String _extractBuild(String cell) {
    final split = _splitVersionBuildFromName(cell);
    if (split != null) return split.build;

    final labeled = RegExp(
      r'(?:Build(?:\s*号)?|构建号|内部版本号?|build|versionCode)\s*[：:#]?\s*(\d{4,})',
      caseSensitive: false,
    ).firstMatch(cell);
    if (labeled != null) return labeled.group(1)!;
    final m = RegExp(r'\b(\d{6,})\b').firstMatch(cell);
    return m?.group(1) ?? '';
  }

  ({String version, String build}) _extractVersionInfo(String text) {
    final fromName = _splitVersionBuildFromName(text);
    if (fromName != null) return fromName;

    var version = '';
    var build = '';

    final versionLabeled = RegExp(
      r'(?:版本号|应用版本|软件版本|客户端版本|版本)\s*[：:]\s*(v?\d+(?:\.\d+){1,4})',
      caseSensitive: false,
    ).firstMatch(text);
    if (versionLabeled != null) {
      version = versionLabeled.group(1)!.replaceFirst(RegExp(r'^[vV]'), '');
    }

    final buildLabeled = RegExp(
      r'(?:Build(?:\s*号)?|构建号|内部版本号?|build)\s*[：:#]?\s*(\d{6,})',
      caseSensitive: false,
    ).firstMatch(text);
    if (buildLabeled != null) {
      build = buildLabeled.group(1)!;
    }

    if (version.isEmpty) {
      final m = RegExp(r'\b(\d+(?:\.\d+){1,4})\b').firstMatch(text);
      if (m != null) version = m.group(1)!;
    }
    if (build.isEmpty) {
      final m = RegExp(r'\b(\d{9,})\b').firstMatch(text);
      if (m != null) build = m.group(1)!;
    }
    return (version: version, build: build);
  }

  String _guessStatusLabel(String text) {
    const keys = [
      '检测通过',
      '测试通过',
      '合规通过',
      '已通过',
      '不通过',
      '未通过',
      '存在问题',
      '检测失败',
      '不合规',
      '驳回',
      '检测中',
      '测试中',
      '排队中',
      '排队',
      '进行中',
      '等待中',
      '执行中',
      '已完成',
      '审核中',
      '待审核',
      '通过',
    ];
    for (final k in keys) {
      if (text.contains(k)) return k;
    }
    return '';
  }

  bool _hasAnyStatusHint(String text) {
    return _guessStatusLabel(text).isNotEmpty;
  }

  ({PrivacyDetectStatus status, String message}) _judge(String scoped) {
    final failed = _matchAny(scoped, const [
      '不通过',
      '未通过',
      '存在问题',
      '检测失败',
      '不合规',
      '驳回',
    ]);
    if (failed != null) {
      return (
        status: PrivacyDetectStatus.failed,
        message: '列表显示不通过（命中「$failed」）',
      );
    }

    final passed = _matchAny(scoped, const [
      '检测通过',
      '测试通过',
      '已通过',
      '无问题',
      '合规通过',
    ]);
    if (passed != null ||
        (scoped.contains('通过') && !scoped.contains('不通过'))) {
      return (
        status: PrivacyDetectStatus.passed,
        message: '列表显示通过',
      );
    }

    final running = _matchAny(scoped, const [
      '检测中',
      '测试中',
      '排队',
      '进行中',
      '等待中',
      '执行中',
      '审核中',
      '待审核',
      '已完成',
    ]);
    if (running != null) {
      // 「已完成」未必等于通过，仍标检测中并提示去看详情
      if (running == '已完成') {
        return (
          status: PrivacyDetectStatus.running,
          message: '列表显示已完成，请确认结论（通过/不通过）',
        );
      }
      return (
        status: PrivacyDetectStatus.running,
        message: '仍在检测/审核中（命中「$running」）',
      );
    }

    return (
      status: PrivacyDetectStatus.running,
      message: '未匹配到明确结论，请打开任务列表页确认',
    );
  }

  String? _matchAny(String text, List<String> keys) {
    for (final k in keys) {
      if (text.contains(k)) return k;
    }
    return null;
  }
}
