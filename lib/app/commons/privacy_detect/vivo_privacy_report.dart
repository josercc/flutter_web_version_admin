import 'privacy_detect_config_store.dart';
import 'privacy_detect_task_store.dart';
import 'vivo_session.dart';

class VivoPrivacyReportResult {
  VivoPrivacyReportResult({
    required this.status,
    required this.message,
    this.matchedSnippet = '',
    this.releaseVersion = '',
    this.buildVersion = '',
    this.versionMatched = true,
  });

  final PrivacyDetectStatus status;
  final String message;
  final String matchedSnippet;

  /// 从报告页解析出的版本 / Build（可能为空）。
  final String releaseVersion;
  final String buildVersion;

  /// 若调用方指定了期望版本，是否与报告页一致。
  final bool versionMatched;
}

/// 打开隐私测试报告页，根据正文关键词判断通过 / 不通过 / 检测中。
class VivoPrivacyReport {
  VivoPrivacyReport({PrivacyDetectConfigStore? config})
      : _config = config ?? PrivacyDetectConfigStore.instance;

  final PrivacyDetectConfigStore _config;

  Future<VivoPrivacyReportResult> fetchStatus({
    String? releaseVersion,
    String? buildVersion,
  }) async {
    final VivoSessionSnapshot snap;
    try {
      snap = await _probeWithRetry();
    } on VivoWebviewClosedException catch (e) {
      return VivoPrivacyReportResult(
        status: PrivacyDetectStatus.needLogin,
        message: '$e（查询时请保持「vivo · 查询报告」窗口打开，勿用 ⌘W 关闭）',
      );
    } catch (e) {
      if (VivoSession.isWebviewGone(e)) {
        return VivoPrivacyReportResult(
          status: PrivacyDetectStatus.needLogin,
          message: 'vivo WebView 窗口已关闭，请勿关闭弹窗后重试（查询时请保持窗口打开）',
        );
      }
      rethrow;
    }

    if (snap.needCaptcha) {
      return VivoPrivacyReportResult(
        status: PrivacyDetectStatus.needLogin,
        message: '报告页需要验证码，请在已打开的 vivo 窗口完成验证后重试「查报告」',
      );
    }
    if (!snap.looksLoggedIn && VivoSession.looksLikeLogin(snap.pageText)) {
      return VivoPrivacyReportResult(
        status: PrivacyDetectStatus.needLogin,
        message: '报告页未登录，请在已打开的 vivo 窗口完成登录后重试「查报告」',
      );
    }

    final text = snap.pageText;
    final pageInfo = _extractVersionInfo(text);
    final expectV = (releaseVersion ?? '').trim();
    final expectB = (buildVersion ?? '').trim();
    final pageV = pageInfo.version;
    final pageB = pageInfo.build;

    final hasExpect = expectV.isNotEmpty || expectB.isNotEmpty;
    final hasPage = pageV.isNotEmpty || pageB.isNotEmpty;
    final matched = !hasExpect ||
        !hasPage ||
        _sameVersion(
          expectV: expectV,
          expectB: expectB,
          pageV: pageV,
          pageB: pageB,
          text: text,
        );

    // 结论以「报告页当前这条」为准：优先围着页面解析出的版本看，
    // 不要拿本地旧版本号去全文搜「通过」（会把 3.5.2 的通过记到 3.5.100 上）。
    final scopeNeedle = pageV.isNotEmpty
        ? pageV
        : (pageB.isNotEmpty
            ? pageB
            : (matched && expectV.isNotEmpty
                ? expectV
                : (matched && expectB.isNotEmpty ? expectB : '')));
    final scoped =
        scopeNeedle.isEmpty ? text : _scopeAround(text, scopeNeedle, fallbackToFull: true);

    final verdict = _judge(scoped, needle: scopeNeedle);
    final shownV = pageV.isNotEmpty ? pageV : expectV;
    final shownB = pageB.isNotEmpty ? pageB : expectB;
    final verLabel = [
      if (shownV.isNotEmpty) shownV,
      if (shownB.isNotEmpty) '($shownB)',
    ].join(' ');

    if (!matched && hasPage) {
      // 最新结果页还是别的版本：把页面真实版本/结论带回去，由调用方决定是否覆盖本地槽位
      final suffix = verLabel.isEmpty ? '' : '（报告版本 $verLabel）';
      return VivoPrivacyReportResult(
        status: verdict.status,
        message: '${verdict.message}$suffix',
        matchedSnippet: verdict.snippet,
        releaseVersion: pageV,
        buildVersion: pageB,
        versionMatched: false,
      );
    }

    final msg = verLabel.isEmpty
        ? verdict.message
        : '${verdict.message} · $verLabel';
    return VivoPrivacyReportResult(
      status: verdict.status,
      message: msg,
      matchedSnippet: verdict.snippet,
      releaseVersion: pageV.isNotEmpty ? pageV : expectV,
      buildVersion: pageB.isNotEmpty ? pageB : expectB,
      versionMatched: true,
    );
  }

  /// 窗口被误关时自动重开一次，避免一次 ⌘W / 点关就整次失败。
  Future<VivoSessionSnapshot> _probeWithRetry() async {
    try {
      return await VivoSession.probeSession(
        url: _config.vivoPrivacyReportUrl,
        config: _config,
        autoLogin: true,
        keepOpen: false,
        keepOpenOnAuth: true,
        settle: const Duration(seconds: 6),
      );
    } on VivoWebviewClosedException {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      return VivoSession.probeSession(
        url: _config.vivoPrivacyReportUrl,
        config: _config,
        autoLogin: true,
        keepOpen: false,
        keepOpenOnAuth: true,
        settle: const Duration(seconds: 6),
      );
    }
  }

  ({PrivacyDetectStatus status, String message, String snippet}) _judge(
    String scoped, {
    required String needle,
  }) {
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
        message: '报告显示不通过（命中「$failed」）',
        snippet: _snippet(scoped, failed),
      );
    }

    final passed = _matchAny(scoped, const [
      '检测通过',
      '测试通过',
      '已通过',
      '无问题',
      '合规通过',
    ]);
    // 单独的「通过」容易误伤，仅在有版本上下文或明确短语时使用
    if (passed != null ||
        (needle.isNotEmpty &&
            scoped.contains('通过') &&
            !scoped.contains('不通过'))) {
      return (
        status: PrivacyDetectStatus.passed,
        message: '报告显示通过',
        snippet: _snippet(scoped, passed ?? '通过'),
      );
    }

    final running = _matchAny(scoped, const [
      '检测中',
      '测试中',
      '排队',
      '进行中',
      '等待中',
      '执行中',
    ]);
    if (running != null) {
      return (
        status: PrivacyDetectStatus.running,
        message: '仍在检测中（命中「$running」）',
        snippet: _snippet(scoped, running),
      );
    }

    return (
      status: PrivacyDetectStatus.running,
      message: needle.isEmpty
          ? '未匹配到明确结论，请打开报告页确认'
          : '未在报告中定位到明确结论，可能仍在排队',
      snippet: scoped.length > 400 ? scoped.substring(0, 400) : scoped,
    );
  }

  /// 从报告页正文尽量抠出版本号 / Build。
  ({String version, String build}) _extractVersionInfo(String text) {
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

    // 形如 3.5.2_1795692808 / 3.5.2(1795692808)
    final combo = RegExp(
      r'(\d+(?:\.\d+){1,4})\s*[_\-(\[]\s*(\d{6,})\s*[)\]]?',
    ).firstMatch(text);
    if (combo != null) {
      if (version.isEmpty) version = combo.group(1)!;
      if (build.isEmpty) build = combo.group(2)!;
    }

    if (version.isEmpty) {
      // 回退：正文里出现的 x.y.z 版本，优先取靠近「通过/不通过」的
      final nearby = _versionNearVerdict(text);
      if (nearby.isNotEmpty) version = nearby;
    }

    if (build.isEmpty) {
      final nearBuild = RegExp(r'\b(\d{9,})\b').firstMatch(text);
      if (nearBuild != null) build = nearBuild.group(1)!;
    }

    return (version: version, build: build);
  }

  String _versionNearVerdict(String text) {
    final keys = ['检测通过', '测试通过', '已通过', '不通过', '未通过', '通过', '检测中'];
    var bestIdx = -1;
    for (final k in keys) {
      final i = text.indexOf(k);
      if (i >= 0 && (bestIdx < 0 || i < bestIdx)) bestIdx = i;
    }
    final window = bestIdx < 0
        ? text
        : text.substring(
            (bestIdx - 200).clamp(0, text.length),
            (bestIdx + 80).clamp(0, text.length),
          );
    final m = RegExp(r'\b(\d+(?:\.\d+){1,4})\b').firstMatch(window);
    return m?.group(1) ?? '';
  }

  bool _sameVersion({
    required String expectV,
    required String expectB,
    required String pageV,
    required String pageB,
    required String text,
  }) {
    if (expectV.isNotEmpty && pageV.isNotEmpty) {
      if (_normVer(expectV) == _normVer(pageV)) return true;
      // 页面解析可能不准，再用原文是否包含期望版本兜底
      if (text.contains(expectV)) return true;
      return false;
    }
    if (expectB.isNotEmpty && pageB.isNotEmpty) {
      return expectB == pageB || text.contains(expectB);
    }
    if (expectV.isNotEmpty) return text.contains(expectV);
    if (expectB.isNotEmpty) return text.contains(expectB);
    return true;
  }

  String _normVer(String v) => v.trim().replaceFirst(RegExp(r'^[vV]'), '');

  /// [fallbackToFull]：找不到 needle 时是否退回全文。
  /// 查「最新结果」时可以退回；按指定版本校验时不要退回，避免串版本。
  String _scopeAround(
    String text,
    String needle, {
    bool fallbackToFull = true,
  }) {
    final idx = text.indexOf(needle);
    if (idx < 0) {
      final short = needle.split(RegExp(r'[_\s]')).first;
      final i2 = short.isEmpty ? -1 : text.indexOf(short);
      if (i2 < 0) return fallbackToFull ? text : '';
      final start = (i2 - 120).clamp(0, text.length);
      final end = (i2 + short.length + 240).clamp(0, text.length);
      return text.substring(start, end);
    }
    final start = (idx - 120).clamp(0, text.length);
    final end = (idx + needle.length + 240).clamp(0, text.length);
    return text.substring(start, end);
  }

  String? _matchAny(String text, List<String> keys) {
    for (final k in keys) {
      if (text.contains(k)) return k;
    }
    return null;
  }

  String _snippet(String text, String key) {
    final idx = text.indexOf(key);
    if (idx < 0) {
      return text.length > 180 ? text.substring(0, 180) : text;
    }
    final start = (idx - 40).clamp(0, text.length);
    final end = (idx + key.length + 80).clamp(0, text.length);
    return text.substring(start, end).replaceAll('\n', ' ');
  }
}
