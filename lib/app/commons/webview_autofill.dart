import 'dart:async';
import 'dart:convert';

import 'package:desktop_webview_window/desktop_webview_window.dart';

/// 第三方管理页 WebView：账号密码自动填充（脚本注入 + 标题栏「自动填充」按钮）。
class WebviewAutofill {
  WebviewAutofill._();

  /// 标题栏按钮触发：主 frame 执行，并向各 iframe 广播（跨域 / 嵌套登录框也能收到）。
  static const triggerScript = r'''
(function () {
  function ping(win) {
    try {
      if (win && win.__adminWebAutofillRun) win.__adminWebAutofillRun(true);
    } catch (e) {}
    try {
      win.postMessage({ type: '__adminWebAutofill', force: true }, '*');
    } catch (e) {}
  }
  function pingTree(win) {
    ping(win);
    try {
      var frames = win.document && win.document.querySelectorAll('iframe');
      if (frames) {
        for (var i = 0; i < frames.length; i++) {
          try { pingTree(frames[i].contentWindow); } catch (e) {}
        }
      }
    } catch (e) {}
    try {
      for (var j = 0; j < win.frames.length; j++) {
        try { ping(win.frames[j]); } catch (e) {}
      }
    } catch (e) {}
  }
  pingTree(window);
  return 'ok';
})();
''';

  /// 安装自动填充脚本，并绑定标题栏「自动填充」按钮。
  static void install(
    Webview webview, {
    required String username,
    required String password,
    bool autoRunOnLoad = true,
  }) {
    final script = buildScript(username: username, password: password);
    webview.addScriptToExecuteOnDocumentCreated(script);
    webview.setAutofillHandler(() async {
      try {
        await webview.evaluateJavaScript(triggerScript);
      } catch (_) {}
    });

    if (!autoRunOnLoad) return;
    webview.isNavigating.addListener(() {
      if (!webview.isNavigating.value) {
        Future<void>.delayed(
          const Duration(milliseconds: 500),
          () => _evalQuiet(webview, script),
        );
      }
    });
  }

  static void _evalQuiet(Webview webview, String script) {
    unawaited(() async {
      try {
        await webview.evaluateJavaScript(script);
      } catch (_) {}
    }());
  }

  /// 生成可注入各 frame 的自动填充脚本（含 postMessage 监听）。
  static String buildScript({
    required String username,
    required String password,
  }) {
    final userLit = jsonEncode(username.trim());
    final passLit = jsonEncode(password);
    return '''
(function () {
  var user = $userLit;
  var pass = $passLit;

  function setValue(el, value) {
    if (!el) return;
    el.focus();
    var proto = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value');
    if (proto && proto.set) proto.set.call(el, value);
    else el.value = value;
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
    el.dispatchEvent(new KeyboardEvent('keyup', { bubbles: true }));
  }

  function isVisible(el) {
    if (!el) return false;
    var style = window.getComputedStyle(el);
    if (!style || style.display === 'none' || style.visibility === 'hidden' || style.opacity === '0') {
      return false;
    }
    var rect = el.getBoundingClientRect();
    return rect.width > 0 && rect.height > 0;
  }

  function firstVisible(list) {
    for (var i = 0; i < list.length; i++) {
      if (isVisible(list[i])) return list[i];
    }
    return null;
  }

  // 穿透 Shadow DOM；属性选择器失败时降级，避免整段查找抛错。
  function queryAllDeep(selector, root) {
    root = root || document;
    var out = [];
    try {
      out = Array.prototype.slice.call(root.querySelectorAll(selector));
    } catch (e) {}
    var all;
    try { all = root.querySelectorAll('*'); } catch (e) { return out; }
    for (var i = 0; i < all.length; i++) {
      var sr = all[i].shadowRoot;
      if (sr) out = out.concat(queryAllDeep(selector, sr));
    }
    return out;
  }

  function queryFirstDeep(selectors) {
    for (var i = 0; i < selectors.length; i++) {
      var found = queryAllDeep(selectors[i]).filter(isVisible);
      if (found.length) return found[0];
    }
    return null;
  }

  function pingChildFrames(force) {
    var payload = { type: '__adminWebAutofill', force: !!force };
    function ping(win) {
      try {
        if (win && win.__adminWebAutofillRun) win.__adminWebAutofillRun(!!force);
      } catch (e) {}
      try { win.postMessage(payload, '*'); } catch (e) {}
    }
    try {
      var frames = document.querySelectorAll('iframe');
      for (var i = 0; i < frames.length; i++) {
        try { ping(frames[i].contentWindow); } catch (e) {}
      }
    } catch (e) {}
    try {
      for (var j = 0; j < window.frames.length; j++) {
        try { ping(window.frames[j]); } catch (e) {}
      }
    } catch (e) {}
  }

  function hasChildFrames() {
    try {
      if (document.querySelector('iframe')) return true;
    } catch (e) {}
    try {
      if (window.frames && window.frames.length > 0) return true;
    } catch (e) {}
    return false;
  }

  function switchToAccountLogin() {
    var byId = document.getElementById('switcher_plogin');
    if (byId && isVisible(byId)) {
      try { byId.click(); } catch (e) {}
      return true;
    }
    var nodes = queryAllDeep('a, span, div, li, button, label');
    for (var i = 0; i < nodes.length; i++) {
      var el = nodes[i];
      if (!isVisible(el)) continue;
      var t = (el.innerText || el.textContent || '').replace(/\\s+/g, '');
      if (t === '账号密码登录' || t === '帐号密码登录' || t === '账号登录' ||
          t === '帐号登录' || t === '密码登录' || t === 'QQ账号登录' || t === 'QQ帐号登录') {
        try { el.click(); } catch (e) {}
        return true;
      }
    }
    return false;
  }

  function findUser() {
    return queryFirstDeep([
      '#u',
      'input[name="u"]',
      'input[id*="uin" i]',
      'input[name*="uin" i]',
      'input[type="text"][name*="user" i]',
      'input[type="email"]',
      'input[type="text"][placeholder*="账号"]',
      'input[type="text"][placeholder*="帐号"]',
      'input[type="text"][placeholder*="用户"]',
      'input[type="text"][placeholder*="QQ"]',
      'input[type="text"][placeholder*="手机"]',
      'input[type="text"][placeholder*="邮箱"]',
      'input[placeholder*="邮箱"]',
      'input[placeholder*="账号"]',
      'input[placeholder*="帐号"]',
      'input[placeholder*="手机"]',
      'input[placeholder*="请输入"]',
      'input[type="tel"]',
      'input[name="username"]',
      'input[name="account"]',
      'input[name="email"]',
      'input[name="loginName"]',
      'input[name="phone"]',
      'input[autocomplete="username"]',
      'input[type="text"]'
    ]);
  }

  function findPass() {
    return queryFirstDeep([
      '#p',
      'input[name="p"]',
      'input[type="password"]',
      'input[placeholder*="密码"]',
      'input[autocomplete="current-password"]'
    ]);
  }

  function findAllFillableInputs() {
    return queryAllDeep(
      'input:not([type="hidden"]):not([type="submit"]):not([type="button"]):not([type="checkbox"]):not([type="radio"]):not([type="file"])'
    ).filter(isVisible);
  }

  function hasInteractiveCaptcha() {
    if (document.querySelector('.geetest, .geetest_panel, .nc-container, .nc_wrapper, #captcha, .captcha-box, .yidun_panel, .slide-verify, #tcaptcha_iframe, .tcaptcha')) {
      return true;
    }
    var t = (document.body && document.body.innerText || '');
    if (t.indexOf('拖动滑块') >= 0 || t.indexOf('滑动验证') >= 0 || t.indexOf('人机验证') >= 0) {
      return true;
    }
    return false;
  }

  function findLoginButton() {
    var byId = document.getElementById('login_button');
    if (byId && isVisible(byId)) return byId;
    var submit = queryFirstDeep([
      'a.login_button',
      '.login_button',
      'button[type="submit"]',
      'input[type="submit"]'
    ]);
    if (submit) return submit;
    var buttons = queryAllDeep('button, a, div[role="button"], input[type="button"]');
    for (var i = 0; i < buttons.length; i++) {
      var b = buttons[i];
      if (!isVisible(b)) continue;
      var t = (b.innerText || b.textContent || b.value || '').replace(/\\s+/g, '');
      if (t === '登录' || t === '登陆' || t === '登 录' || t.indexOf('登录') === 0 || t.indexOf('登陆') === 0) {
        return b;
      }
    }
    return null;
  }

  function toast(msg) {
    try {
      var id = '__adminWebAutofillToast';
      var old = document.getElementById(id);
      if (old) old.remove();
      var el = document.createElement('div');
      el.id = id;
      el.textContent = msg;
      el.style.cssText = 'position:fixed;z-index:2147483647;left:50%;top:24px;transform:translateX(-50%);'
        + 'background:rgba(20,20,20,.88);color:#fff;padding:8px 14px;border-radius:8px;'
        + 'font:13px/1.4 -apple-system,BlinkMacSystemFont,sans-serif;pointer-events:none;';
      (document.body || document.documentElement).appendChild(el);
      setTimeout(function () { try { el.remove(); } catch (e) {} }, 2200);
    } catch (e) {}
  }

  var fillRunning = false;
  function tryFill(force) {
    if (fillRunning) return false;
    if (!force && window.__adminWebAutofillDone) return true;
    if (!user || !pass) {
      if (force) toast('未配置网页账号密码');
      return false;
    }

    fillRunning = true;
    try {
      // 嵌套登录框：先把强制填充广播到子 iframe（OPPO/HeyTap 常见）。
      if (force) pingChildFrames(true);

      var u = findUser();
      var p = findPass();
      if (!u || !p) {
        switchToAccountLogin();
        u = findUser();
        p = findPass();
      }

      // 兜底：按页面可见输入框推断账号/密码位
      if (!u || !p) {
        var inputs = findAllFillableInputs();
        var pwd = null;
        var userLike = null;
        for (var i = 0; i < inputs.length; i++) {
          var inp = inputs[i];
          var type = (inp.getAttribute('type') || 'text').toLowerCase();
          if (type === 'password') {
            if (!pwd) pwd = inp;
            continue;
          }
          if (!userLike && (type === 'text' || type === 'email' || type === 'tel' || type === 'number')) {
            userLike = inp;
          }
        }
        if (!u) u = userLike;
        if (!p) p = pwd;
      }

      if (!u || !p) {
        // 本 frame 没有输入框但有子 iframe：多半是壳页面，避免误报双 toast。
        if (force && !hasChildFrames()) {
          toast('未检测到账号/密码输入框，请先切到账号登录');
        }
        return false;
      }

      setValue(u, user);
      setValue(p, pass);

      if (hasInteractiveCaptcha()) {
        window.__adminWebAutofillNeedCaptcha = true;
        window.__vivoPrivacyNeedCaptcha = true;
        window.__storeReleaseNeedCaptcha = true;
        if (force) toast('已填充账号密码，请完成验证码');
        return false;
      }

      var btn = findLoginButton();
      if (btn) {
        window.__adminWebAutofillDone = true;
        window.__vivoPrivacyAutoLoginDone = true;
        window.__storeReleaseAutoLoginDone = true;
        try { btn.click(); } catch (e) {}
        if (force) toast('已自动填充并尝试登录');
        return true;
      }
      if (force) toast('已填充账号密码');
      return false;
    } finally {
      fillRunning = false;
    }
  }

  window.__adminWebAutofillRun = tryFill;
  // 兼容旧脚本名
  window.__storeReleaseTryFill = function () { return tryFill(false); };
  window.__vivoPrivacyTryFill = function () { return tryFill(false); };

  if (window.__adminWebAutofillInstalled) {
    try { tryFill(false); } catch (e) {}
    return;
  }
  window.__adminWebAutofillInstalled = true;

  window.addEventListener('message', function (ev) {
    try {
      var data = ev && ev.data;
      if (!data || data.type !== '__adminWebAutofill') return;
      tryFill(!!data.force);
    } catch (e) {}
  });

  if (tryFill(false)) return;
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', function () { tryFill(false); });
  }
  var attempts = 0;
  var mo = null;
  var moTimer = null;
  function stopWatching() {
    try { if (timer) clearInterval(timer); } catch (e) {}
    try { if (moTimer) clearTimeout(moTimer); } catch (e) {}
    try { if (mo) mo.disconnect(); } catch (e) {}
  }
  var timer = setInterval(function () {
    attempts += 1;
    if (tryFill(false)) { stopWatching(); return; }
    if (attempts >= 150) clearInterval(timer);
  }, 400);
  try {
    mo = new MutationObserver(function () {
      if (window.__adminWebAutofillDone) { stopWatching(); return; }
      if (moTimer) return;
      moTimer = setTimeout(function () {
        moTimer = null;
        if (tryFill(false)) stopWatching();
      }, 200);
    });
    mo.observe(document.documentElement || document.body, { childList: true, subtree: true });
  } catch (e) {}
})();
''';
  }
}
