import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../webview_autofill.dart';
import 'privacy_detect_config_store.dart';

/// WebView 窗口已关闭（用户点了关闭或原生侧销毁），后续 JS/cookie 调用会失败。
class VivoWebviewClosedException implements Exception {
  VivoWebviewClosedException([
    this.message = 'vivo WebView 窗口已关闭，请勿关闭弹窗后重试',
  ]);

  final String message;

  @override
  String toString() => message;
}

class VivoSessionSnapshot {
  VivoSessionSnapshot({
    required this.cookieHeader,
    required this.looksLoggedIn,
    required this.pageHref,
    required this.pageText,
    this.needCaptcha = false,
    this.tableHeaders = const [],
    this.tableRows = const [],
  });

  final String cookieHeader;
  final bool looksLoggedIn;
  final String pageHref;
  final String pageText;
  final bool needCaptcha;

  /// 页面表格表头（如 apk/list 的 el-table）。
  final List<String> tableHeaders;

  /// 页面表格数据行；每行是单元格文本列表。
  final List<List<String>> tableRows;
}

class VivoOpenResult {
  VivoOpenResult({
    required this.ok,
    required this.message,
    this.needCaptcha = false,
    this.loggedIn = false,
  });

  final bool ok;
  final String message;
  final bool needCaptcha;
  final bool loggedIn;
}

/// vivo 开放平台 WebView 持久会话：先自动登录，再跳转目标页；验证码需人工。
class VivoSession {
  VivoSession._();

  static const loginUrl = 'https://dev.vivo.com.cn/';

  static Future<String> profileDir() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'privacy_detect_webview', 'vivo'));
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir.path;
  }

  static Future<Webview> _createWindow({
    required String title,
    int width = 1280,
    int height = 860,
  }) async {
    final available = await WebviewWindow.isWebviewAvailable();
    if (!available) {
      throw StateError('当前系统 WebView 不可用');
    }
    final profile = await profileDir();
    return WebviewWindow.create(
      configuration: CreateConfiguration(
        title: title,
        windowWidth: width,
        windowHeight: height,
        titleBarHeight: 40,
        titleBarTopPadding: Platform.isMacOS ? 24 : 0,
        userDataFolderWindows: profile,
      ),
    );
  }

  static void _installAutofill(
    Webview webview, {
    required String username,
    required String password,
    bool autoRunOnLoad = true,
  }) {
    WebviewAutofill.install(
      webview,
      username: username,
      password: password,
      autoRunOnLoad: autoRunOnLoad,
    );
  }

  static bool isWebviewGone(Object error) {
    if (error is VivoWebviewClosedException) return true;
    if (error is PlatformException) {
      final msg = '${error.message}'.toLowerCase();
      return msg.contains('can not find webview') ||
          msg.contains('cannot find webview') ||
          msg.contains('can not find webview window');
    }
    return '$error'.toLowerCase().contains('can not find webview');
  }

  /// 先打开首页自动登录，成功后再跳到 [url]（默认创建任务页）。
  static Future<VivoOpenResult> openForLogin({
    String? url,
    PrivacyDetectConfigStore? config,
    Duration timeout = const Duration(seconds: 50),
  }) async {
    final cfg = config ?? PrivacyDetectConfigStore.instance;
    if (!cfg.hasVivoLogin) {
      return VivoOpenResult(ok: false, message: '请先配置 vivo 账号密码');
    }

    final target = (url ?? cfg.vivoCreateTestUrl).trim().isEmpty
        ? cfg.vivoCreateTestUrl
        : url!.trim();
    final webview = await _createWindow(title: 'vivo · 自动登录');

    final script = WebviewAutofill.buildScript(
      username: cfg.vivoUsername.trim(),
      password: cfg.vivoPassword.trim(),
    );
    _installAutofill(
      webview,
      username: cfg.vivoUsername.trim(),
      password: cfg.vivoPassword.trim(),
    );

    webview.launch(loginUrl, triggerOnUrlRequestEvent: !Platform.isWindows);

    try {
      final wait = await _waitUntilLoggedIn(
        webview,
        timeout: timeout,
        reRunLoginScript: script,
      );

      if (wait.needCaptcha) {
        return VivoOpenResult(
          ok: false,
          needCaptcha: true,
          loggedIn: false,
          message: '检测到验证码，请在弹出窗口完成验证后，页面会保持打开',
        );
      }
      if (!wait.looksLoggedIn) {
        return VivoOpenResult(
          ok: false,
          loggedIn: false,
          message: '自动登录未完成，请在窗口中手动登录',
        );
      }

      if (target.isNotEmpty && target != loginUrl) {
        await _navigate(webview, target);
        await Future<void>.delayed(const Duration(seconds: 2));
      }

      return VivoOpenResult(
        ok: true,
        loggedIn: true,
        message: '已登录并打开目标页',
      );
    } on VivoWebviewClosedException catch (e) {
      return VivoOpenResult(ok: false, message: '$e');
    } catch (e) {
      if (isWebviewGone(e)) {
        return VivoOpenResult(
          ok: false,
          message: 'vivo WebView 窗口已关闭，请勿关闭弹窗后重试',
        );
      }
      rethrow;
    }
  }

  /// 打开指定页，等待加载后抽取 cookie + 页面文本，判断登录态。
  ///
  /// 优先直开 [url]（复用本机已有登录态）；未登录时再走首页自动登录。
  /// 遇验证码 / 需手动登录时默认保持窗口打开，便于人工完成。
  static Future<VivoSessionSnapshot> probeSession({
    required String url,
    PrivacyDetectConfigStore? config,
    bool autoLogin = true,
    bool keepOpen = false,
    /// 验证码或未登录时是否保持窗口（默认 true，避免闪关导致无法补登录）。
    bool keepOpenOnAuth = true,
    Duration settle = const Duration(seconds: 5),
    Duration loginTimeout = const Duration(seconds: 40),
    String windowTitle = 'vivo · 查询（请勿关闭）',
  }) async {
    final cfg = config ?? PrivacyDetectConfigStore.instance;
    final webview = await _createWindow(
      title: windowTitle,
      width: 1100,
      height: 720,
    );

    var closedByUser = false;
    var retainWindow = keepOpen;
    unawaited(webview.onClose.then((_) {
      closedByUser = true;
    }));

    try {
      try {
        webview.bringToForeground();
      } catch (_) {}

      String? loginScript;
      if (autoLogin && cfg.hasVivoLogin) {
        loginScript = WebviewAutofill.buildScript(
          username: cfg.vivoUsername.trim(),
          password: cfg.vivoPassword.trim(),
        );
        _installAutofill(
          webview,
          username: cfg.vivoUsername.trim(),
          password: cfg.vivoPassword.trim(),
          autoRunOnLoad: false,
        );
      } else {
        // 无预置账号也挂上标题栏按钮（点按会提示未配置）。
        _installAutofill(webview, username: '', password: '');
      }

      // 1) 先直开目标页：macOS 共享 WKWebView cookie，常已登录，可省掉 40s 登录等待
      webview.launch(url, triggerOnUrlRequestEvent: !Platform.isWindows);
      await _waitNavigatingSettled(webview, () => closedByUser);
      await Future<void>.delayed(settle);
      if (closedByUser) throw VivoWebviewClosedException();

      var snap = await _snapshotFromWebview(webview);
      if (snap.looksLoggedIn && !snap.needCaptcha) {
        return snap;
      }

      // 2) 未登录 / 失联页：回首页自动登录后再进目标页
      if (autoLogin && loginScript != null) {
        await _navigate(webview, loginUrl);
        await Future<void>.delayed(const Duration(seconds: 1));
        if (closedByUser) throw VivoWebviewClosedException();

        snap = await _waitUntilLoggedIn(
          webview,
          timeout: loginTimeout,
          reRunLoginScript: loginScript,
        );
        if (snap.needCaptcha || !snap.looksLoggedIn) {
          if (keepOpenOnAuth) retainWindow = true;
          return snap;
        }
        await _navigate(webview, url);
        await Future<void>.delayed(settle);
      } else if (snap.needCaptcha || !snap.looksLoggedIn) {
        if (keepOpenOnAuth) retainWindow = true;
        return snap;
      }

      if (closedByUser) throw VivoWebviewClosedException();
      await _waitNavigatingSettled(webview, () => closedByUser);
      await Future<void>.delayed(const Duration(seconds: 1));
      if (closedByUser) throw VivoWebviewClosedException();
      return _snapshotFromWebview(webview);
    } on VivoWebviewClosedException {
      rethrow;
    } catch (e) {
      if (closedByUser || isWebviewGone(e)) {
        throw VivoWebviewClosedException();
      }
      rethrow;
    } finally {
      if (!retainWindow) {
        try {
          webview.close();
        } catch (_) {}
      }
    }
  }

  static Future<void> _waitNavigatingSettled(
    Webview webview,
    bool Function() isClosed,
  ) async {
    for (var i = 0; i < 25; i++) {
      if (isClosed()) throw VivoWebviewClosedException();
      if (!webview.isNavigating.value) break;
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
  }

  /// 创建 WebView：先登录再进 [url]，供上传流程注入脚本；调用方负责 close。
  static Future<Webview> openManaged({
    required String url,
    required String title,
    PrivacyDetectConfigStore? config,
    bool autoLogin = true,
    Duration loginTimeout = const Duration(seconds: 40),
  }) async {
    final cfg = config ?? PrivacyDetectConfigStore.instance;
    final webview = await _createWindow(title: title);
    String? script;
    if (autoLogin && cfg.hasVivoLogin) {
      script = WebviewAutofill.buildScript(
        username: cfg.vivoUsername.trim(),
        password: cfg.vivoPassword.trim(),
      );
      _installAutofill(
        webview,
        username: cfg.vivoUsername.trim(),
        password: cfg.vivoPassword.trim(),
      );
    } else {
      _installAutofill(webview, username: '', password: '');
    }

    webview.launch(loginUrl, triggerOnUrlRequestEvent: !Platform.isWindows);

    if (autoLogin && script != null) {
      final snap = await _waitUntilLoggedIn(
        webview,
        timeout: loginTimeout,
        reRunLoginScript: script,
      );
      if (snap.looksLoggedIn) {
        await _navigate(webview, url);
      }
    } else {
      await _navigate(webview, url);
    }
    return webview;
  }

  static Future<void> _navigate(Webview webview, String url) async {
    final lit = jsonEncode(url);
    try {
      await webview.evaluateJavaScript('location.href = $lit;');
    } catch (e) {
      if (isWebviewGone(e)) throw VivoWebviewClosedException();
      try {
        webview.launch(url, triggerOnUrlRequestEvent: !Platform.isWindows);
      } catch (_) {}
    }
  }

  static Future<VivoSessionSnapshot> _waitUntilLoggedIn(
    Webview webview, {
    required Duration timeout,
    String? reRunLoginScript,
  }) async {
    final deadline = DateTime.now().add(timeout);
    var closed = false;
    unawaited(webview.onClose.then((_) {
      closed = true;
    }));

    VivoSessionSnapshot last = VivoSessionSnapshot(
      cookieHeader: '',
      looksLoggedIn: false,
      pageHref: '',
      pageText: '',
    );

    while (DateTime.now().isBefore(deadline)) {
      if (closed) throw VivoWebviewClosedException();

      if (reRunLoginScript != null && !webview.isNavigating.value) {
        try {
          await webview.evaluateJavaScript(reRunLoginScript);
        } catch (e) {
          if (isWebviewGone(e) || closed) {
            throw VivoWebviewClosedException();
          }
        }
      }

      await Future<void>.delayed(const Duration(milliseconds: 800));
      if (closed) throw VivoWebviewClosedException();

      try {
        last = await _snapshotFromWebview(webview);
      } catch (e) {
        if (isWebviewGone(e) || closed) {
          throw VivoWebviewClosedException();
        }
        rethrow;
      }

      if (last.needCaptcha && !last.looksLoggedIn) {
        // 再等一会儿：验证码可能刚出来，也可能登录后页面仍残留文案
        await Future<void>.delayed(const Duration(seconds: 2));
        if (closed) throw VivoWebviewClosedException();
        try {
          last = await _snapshotFromWebview(webview);
        } catch (e) {
          if (isWebviewGone(e) || closed) {
            throw VivoWebviewClosedException();
          }
          rethrow;
        }
        if (last.looksLoggedIn) return last;
        if (last.needCaptcha) return last;
      }
      if (last.looksLoggedIn) return last;
    }
    return last;
  }

  /// 从已打开的 WebView 抽取 cookie / 登录态（供上传流程复用同一窗口）。
  static Future<VivoSessionSnapshot> snapshotFromWebview(Webview webview) =>
      _snapshotFromWebview(webview);

  static Future<VivoSessionSnapshot> _snapshotFromWebview(Webview webview) async {
    List<dynamic> cookies;
    try {
      cookies = await webview.getAllCookies();
    } catch (e) {
      if (isWebviewGone(e)) throw VivoWebviewClosedException();
      rethrow;
    }
    final cookieHeader = cookieHeaderFromList(cookies);

    final String? raw;
    try {
      raw = await webview.evaluateJavaScript(r'''
(function(){
  try {
    var body = document.body ? (document.body.innerText || '') : '';
    var href = location.href || '';
    var hasPwd = !!document.querySelector('input[type="password"]');
    var lost = body.indexOf('页面失联') >= 0 || body.indexOf('网址已失效') >= 0;
    function norm(s){
      return String(s || '').replace(/\s+/g, ' ').trim();
    }
    var headers = [];
    var headerCells = document.querySelectorAll(
      '.el-table__header-wrapper th .cell, .el-table__header th .cell, table thead th'
    );
    for (var h = 0; h < headerCells.length; h++) {
      var ht = norm(headerCells[h].innerText || headerCells[h].textContent);
      if (ht) headers.push(ht);
    }
    var rows = [];
    var trs = document.querySelectorAll(
      '.el-table__body-wrapper .el-table__body tbody tr, .el-table__body tbody tr, table tbody tr'
    );
    for (var i = 0; i < Math.min(trs.length, 40); i++) {
      var tr = trs[i];
      var cells = tr.querySelectorAll('td .cell, td');
      var texts = [];
      if (cells.length) {
        for (var j = 0; j < cells.length; j++) {
          texts.push(norm(cells[j].innerText || cells[j].textContent));
        }
      } else {
        var rowText = norm(tr.innerText || tr.textContent);
        if (rowText) texts.push(rowText.slice(0, 240));
      }
      if (texts.some(function(t){ return !!t; })) rows.push(texts);
    }
    // 无标准表格时：尝试常见列表卡片
    if (!rows.length) {
      var items = document.querySelectorAll(
        '.history-item, .apk-item, .list-item, .el-card, [class*="apk"] [class*="item"]'
      );
      for (var k = 0; k < Math.min(items.length, 20); k++) {
        var it = norm(items[k].innerText || items[k].textContent);
        if (it) rows.push([it.slice(0, 240)]);
      }
    }
    return JSON.stringify({
      title: document.title || '',
      href: href,
      text: body.slice(0, 16000),
      hasPassword: hasPwd,
      pageLost: lost,
      captchaFlag: !!window.__vivoPrivacyNeedCaptcha,
      loginDone: !!window.__vivoPrivacyAutoLoginDone,
      tableHeaders: headers,
      tableRows: rows
    });
  } catch (e) {
    return JSON.stringify({error: String(e)});
  }
})()
''');
    } catch (e) {
      if (isWebviewGone(e)) throw VivoWebviewClosedException();
      rethrow;
    }

    final parsed = _parseJsPayload(raw);
    final text = '${parsed['text'] ?? ''}';
    final href = '${parsed['href'] ?? ''}';
    final combined = '${parsed['title'] ?? ''}\n$href\n$text';
    final hasPassword = parsed['hasPassword'] == true;
    final pageLost = parsed['pageLost'] == true;
    final captchaFlag = parsed['captchaFlag'] == true;
    final needCaptcha =
        captchaFlag || looksLikeInteractiveCaptcha(combined);
    final onLoginPage = looksLikeLogin(combined) || hasPassword;
    final hasSessionCookie = _hasLikelySessionCookie(cookieHeader);

    // 已有会话 cookie，且不在登录表单 / 失联页 → 视为已登录
    final looksLoggedIn = hasSessionCookie &&
        !pageLost &&
        !hasPassword &&
        !onLoginPage;

    return VivoSessionSnapshot(
      cookieHeader: cookieHeader,
      looksLoggedIn: looksLoggedIn,
      pageHref: href,
      pageText: text,
      needCaptcha: needCaptcha && !looksLoggedIn,
      tableHeaders: _stringList(parsed['tableHeaders']),
      tableRows: _stringMatrix(parsed['tableRows']),
    );
  }

  static List<String> _stringList(dynamic raw) {
    if (raw is! List) return const [];
    return raw.map((e) => '$e'.trim()).where((e) => e.isNotEmpty).toList();
  }

  static List<List<String>> _stringMatrix(dynamic raw) {
    if (raw is! List) return const [];
    final out = <List<String>>[];
    for (final row in raw) {
      if (row is List) {
        out.add(row.map((e) => '$e'.trim()).toList());
      } else if (row != null) {
        final s = '$row'.trim();
        if (s.isNotEmpty) out.add([s]);
      }
    }
    return out;
  }

  static bool _hasLikelySessionCookie(String header) {
    if (header.trim().isEmpty) return false;
    final lower = header.toLowerCase();
    const keys = [
      'token',
      'session',
      'sid',
      'uid',
      'user',
      'auth',
      'login',
      'jsessionid',
      'vivo',
    ];
    for (final k in keys) {
      if (lower.contains(k)) return true;
    }
    // 至少有若干 cookie 字段也算有会话痕迹
    return header.split(';').where((e) => e.trim().isNotEmpty).length >= 2;
  }

  static String cookieHeaderFromList(List<dynamic> cookies) {
    return cookies
        .map((c) {
          try {
            final domain = '${(c as dynamic).domain}';
            final name = '${(c as dynamic).name}';
            final value = '${(c as dynamic).value}';
            if (domain.contains('vivo.com.cn') || domain.contains('vivo.com')) {
              return '$name=$value';
            }
          } catch (_) {}
          return null;
        })
        .whereType<String>()
        .join('; ');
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
      final decoded = jsonDecode(s);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    if (s.startsWith('{')) {
      try {
        final decoded = jsonDecode(s.replaceAll(r'\n', '\n'));
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return {'text': s};
  }

  static bool looksLikeLogin(String text) {
    final t = text.toLowerCase();
    const keys = ['登录', '登陆', 'login', 'sign in', '请输入密码', '验证码', '扫码'];
    var hits = 0;
    for (final k in keys) {
      if (t.contains(k.toLowerCase())) hits++;
    }
    return hits >= 2 || t.contains('请先登录') || t.contains('重新登录');
  }

  static bool looksLikeCaptcha(String text) {
    return looksLikeInteractiveCaptcha(text) ||
        text.toLowerCase().contains('验证码');
  }

  static bool looksLikeInteractiveCaptcha(String text) {
    final t = text.toLowerCase();
    return t.contains('拖动滑块') ||
        t.contains('滑动验证') ||
        t.contains('人机验证') ||
        t.contains('geetest') ||
        t.contains('滑块验证');
  }
}
