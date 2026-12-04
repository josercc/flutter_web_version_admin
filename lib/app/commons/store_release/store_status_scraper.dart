import 'dart:io';

import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../webview_autofill.dart';
import 'store_audit_models.dart';
import 'store_channel.dart';

/// 用持久化 WebView 打开商店后台页，抽取正文关键词判断审核态。
///
/// 首次需登录；可在设置预填网页账号密码，打开时自动填入。
/// 标题栏有「自动填充」按钮，可随时检测当前页输入框再填一次。
/// 之后复用 userData 目录。遇验证码/登录页返回 [needLogin]。
class StoreStatusScraper {
  StoreStatusScraper._();

  static Future<String> _profileDir(String channelId) async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory(
      p.join(support.path, 'store_release_webview', channelId),
    );
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir.path;
  }

  /// 探测 WebView 会话是否仍有效。
  /// `true` 已登录；`false` 需重新登录；`null` 探测失败（WebView 不可用等）。
  static Future<bool?> probeLoggedIn(StoreChannel channel) async {
    final result = await scrape(channel);
    if (result.status == StoreAuditStatus.needLogin) return false;
    if (result.status == StoreAuditStatus.error) return null;
    return true;
  }

  /// 仅打开登录/控制台页，方便完成登录或撤销审核。
  ///
  /// 若传入 [webUsername]/[webPassword]，会尝试自动填入并点击登录；
  /// 遇滑块/验证码时只填表单，留给人工完成。标题栏可再点「自动填充」。
  static Future<void> openForLogin(
    StoreChannel channel, {
    String? windowTitle,
    String? webUsername,
    String? webPassword,
  }) async {
    final available = await WebviewWindow.isWebviewAvailable();
    if (!available) {
      throw StateError('当前系统 WebView 不可用');
    }
    final profile = await _profileDir(channel.id);
    final webview = await WebviewWindow.create(
      configuration: CreateConfiguration(
        title: windowTitle ?? '${channel.name} · 登录商店后台',
        windowWidth: 1280,
        windowHeight: 860,
        titleBarHeight: 40,
        titleBarTopPadding: Platform.isMacOS ? 24 : 0,
        userDataFolderWindows: profile,
      ),
    );
    WebviewAutofill.install(
      webview,
      username: webUsername ?? '',
      password: webPassword ?? '',
    );
    webview.launch(
      channel.statusUrl.isNotEmpty ? channel.statusUrl : channel.consoleUrl,
      triggerOnUrlRequestEvent: !Platform.isWindows,
    );
  }

  static Future<StoreAuditResult> scrape(StoreChannel channel) async {
    final available = await WebviewWindow.isWebviewAvailable();
    if (!available) {
      return StoreAuditResult(
        channelId: channel.id,
        channelName: channel.name,
        status: StoreAuditStatus.error,
        consoleUrl: channel.consoleUrl,
        source: 'scrape',
        message: 'WebView 不可用，无法抓取',
      );
    }

    final profile = await _profileDir(channel.id);
    final webview = await WebviewWindow.create(
      configuration: CreateConfiguration(
        title: '${channel.name} · 抓取审核状态',
        windowWidth: 1100,
        windowHeight: 720,
        // 抓取窗口短暂存在，不需要标题栏/自动填充按钮。
        titleBarHeight: 0,
        titleBarTopPadding: 0,
        userDataFolderWindows: profile,
      ),
    );

    try {
      webview.launch(
        channel.statusUrl,
        triggerOnUrlRequestEvent: !Platform.isWindows,
      );

      // 等待页面加载稳定
      await Future<void>.delayed(const Duration(seconds: 4));
      for (var i = 0; i < 20; i++) {
        if (!webview.isNavigating.value) break;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      await Future<void>.delayed(const Duration(seconds: 2));

      final text = await webview.evaluateJavaScript(
        r'''
(function(){
  try {
    var body = document.body ? (document.body.innerText || '') : '';
    var title = document.title || '';
    var href = location.href || '';
    return JSON.stringify({title: title, href: href, text: body.slice(0, 20000)});
  } catch (e) {
    return JSON.stringify({error: String(e)});
  }
})()
''',
      );

      final parsed = _parseJsPayload(text);
      final pageText = '${parsed['text'] ?? ''}';
      final href = '${parsed['href'] ?? ''}';
      final title = '${parsed['title'] ?? ''}';
      final combined = '$title\n$href\n$pageText';

      if (_looksLikeLogin(combined)) {
        return StoreAuditResult(
          channelId: channel.id,
          channelName: channel.name,
          status: StoreAuditStatus.needLogin,
          consoleUrl: channel.consoleUrl,
          source: 'scrape',
          message: '页面疑似未登录，请先点「打开登录 · ${channel.name}」完成网页授权',
        );
      }

      final status = _matchStatus(channel, combined);
      return StoreAuditResult(
        channelId: channel.id,
        channelName: channel.name,
        status: status,
        consoleUrl: channel.consoleUrl,
        source: 'scrape',
        message: status == StoreAuditStatus.unknown
            ? '未匹配到明确状态关键词，请打开控制台确认'
            : '',
      );
    } catch (e) {
      return StoreAuditResult(
        channelId: channel.id,
        channelName: channel.name,
        status: StoreAuditStatus.error,
        consoleUrl: channel.consoleUrl,
        source: 'scrape',
        message: '$e',
      );
    } finally {
      try {
        webview.close();
      } catch (_) {}
    }
  }

  static Map<String, dynamic> _parseJsPayload(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    var s = raw.trim();
    if (s.startsWith('"') && s.endsWith('"')) {
      try {
        s = s.substring(1, s.length - 1).replaceAll(r'\"', '"');
      } catch (_) {}
    }
    try {
      // evaluateJavaScript 可能直接返回 JSON 字符串或再包一层引号
      final decoded = s.startsWith('{')
          ? s
          : s.replaceAll(r'\n', '\n').replaceAll(r'\"', '"');
      if (decoded.startsWith('{')) {
        // 轻量解析关键字段
        final text = _extractJsonStringField(decoded, 'text');
        final href = _extractJsonStringField(decoded, 'href');
        final title = _extractJsonStringField(decoded, 'title');
        return {'text': text, 'href': href, 'title': title};
      }
    } catch (_) {}
    return {'text': s};
  }

  static String _extractJsonStringField(String json, String key) {
    final re = RegExp('"$key"\\s*:\\s*"((?:\\\\.|[^"\\\\])*)"');
    final m = re.firstMatch(json);
    if (m == null) return '';
    return m
        .group(1)!
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\"', '"')
        .replaceAll(r'\\', r'\');
  }

  static bool _looksLikeLogin(String text) {
    final t = text.toLowerCase();
    const keys = [
      '登录',
      '登陆',
      'login',
      'sign in',
      '请输入密码',
      '验证码',
      '扫码',
    ];
    var hits = 0;
    for (final k in keys) {
      if (t.contains(k.toLowerCase())) hits++;
    }
    return hits >= 2 || t.contains('请先登录') || t.contains('重新登录');
  }

  static StoreAuditStatus _matchStatus(StoreChannel channel, String text) {
    // 开发者撤销常被后台写成「审核不通过 + 撤销原因」，先按撤回关键词判断。
    for (final k in channel.keywordsWithdrawn) {
      if (text.contains(k)) return StoreAuditStatus.withdrawn;
    }
    for (final k in channel.keywordsRejected) {
      if (text.contains(k)) return StoreAuditStatus.rejected;
    }
    for (final k in channel.keywordsReviewing) {
      if (text.contains(k)) return StoreAuditStatus.reviewing;
    }
    for (final k in channel.keywordsReleased) {
      if (text.contains(k)) return StoreAuditStatus.released;
    }
    return StoreAuditStatus.unknown;
  }
}
