import 'dart:convert';
import 'dart:io';

import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:path/path.dart' as p;

import 'privacy_detect_config_store.dart';
import 'vivo_session.dart';

class VivoUploadResult {
  VivoUploadResult({
    required this.ok,
    required this.message,
    this.needLogin = false,
    this.needCaptcha = false,
    this.raw = '',
  });

  final bool ok;
  final String message;
  final bool needLogin;
  final bool needCaptcha;
  final String raw;
}

/// 用 WebView 会话，在云测「创建任务」页填表并触发页面 VUpload 上传后提交隐私测试。
///
/// 页面改版时主要改注入脚本与 [PrivacyDetectConfigStore.vivoCreateTestUrl]。
class VivoPrivacyUploader {
  VivoPrivacyUploader({
    PrivacyDetectConfigStore? config,
  }) : _config = config ?? PrivacyDetectConfigStore.instance;

  final PrivacyDetectConfigStore _config;

  Future<VivoUploadResult> submitPrivacyTest({
    String apkPath = '',
    String taskName = '',
    /// 为 true 时不注入/上传 APK，直接选已有历史版本并提交（便于测选版本/填表）。
    bool skipUpload = false,
    /// 跳过上传时优先匹配的版本/文件名关键字（如 3.5.100）；空则选列表第一项。
    String preferVersionName = '',
    void Function(String message)? onProgress,
  }) async {
    File? file;
    if (!skipUpload) {
      file = File(apkPath);
      if (!file.existsSync()) {
        return VivoUploadResult(ok: false, message: 'APK 不存在: $apkPath');
      }
    }

    // 正式站上传走 VUploader（file-parse.vivo.com.cn 分片），
    // 旧的 /api/cloudtest/upload 等候选均为 404，探测只会空耗带宽。
    // 这里直接走创建页 WebView 注入填表 + 触发页面上传组件。
    onProgress?.call(
      skipUpload
          ? '打开 vivo 创建任务页（跳过上传，选已有版本）…'
          : '打开 vivo 创建任务页并登录（请保持弹出窗口打开）…',
    );
    Webview? webview;
    var keepWebviewOpen = false;
    try {
      webview = await VivoSession.openManaged(
        url: _config.vivoCreateTestUrlWithPrivacy,
        title: 'vivo · 隐私检测提交',
        config: _config,
        autoLogin: true,
      );

      await Future<void>.delayed(const Duration(seconds: 2));
      for (var i = 0; i < 20; i++) {
        if (!webview.isNavigating.value) break;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }

      final probe = await VivoSession.snapshotFromWebview(webview);
      if (probe.needCaptcha) {
        keepWebviewOpen = true;
        return VivoUploadResult(
          ok: false,
          needCaptcha: true,
          needLogin: true,
          message: '检测到验证码，请在弹出窗口完成验证后重试',
        );
      }
      if (!probe.looksLoggedIn && probe.cookieHeader.isEmpty) {
        keepWebviewOpen = true;
        return VivoUploadResult(
          ok: false,
          needLogin: true,
          message: '未登录 vivo，请在弹出窗口完成登录后重试',
        );
      }

      onProgress?.call(
        skipUpload ? '填写任务信息并选择已有版本…' : '填写任务信息并上传 APK…',
      );
      final injectResult = await _tryWebViewInjectUpload(
        apkFile: file,
        taskName: taskName,
        skipUpload: skipUpload,
        preferVersionName: preferVersionName,
        onProgress: onProgress,
        existingWebview: webview,
      );
      if (injectResult.needCaptcha || injectResult.needLogin) {
        keepWebviewOpen = true;
      }
      return injectResult;
    } on VivoWebviewClosedException catch (e) {
      return VivoUploadResult(
        ok: false,
        needLogin: true,
        message: '$e（检测过程中请保持弹出窗口打开）',
      );
    } catch (e) {
      if (VivoSession.isWebviewGone(e)) {
        return VivoUploadResult(
          ok: false,
          needLogin: true,
          message: 'vivo WebView 窗口已关闭，请勿关闭弹窗后重试',
        );
      }
      rethrow;
    } finally {
      if (!keepWebviewOpen && webview != null) {
        try {
          webview.close();
        } catch (_) {}
      }
    }
  }

  Future<VivoUploadResult> _tryWebViewInjectUpload({
    File? apkFile,
    required String taskName,
    bool skipUpload = false,
    String preferVersionName = '',
    void Function(String message)? onProgress,
    Webview? existingWebview,
  }) async {
    Webview? webview = existingWebview;
    final ownsWebview = existingWebview == null;
    try {
      final fileName = skipUpload
          ? (preferVersionName.trim().isNotEmpty
              ? preferVersionName.trim()
              : taskName.trim())
          : p.basename(apkFile!.path);

      List<int>? apkBytes;
      if (!skipUpload) {
        apkBytes = await apkFile!.readAsBytes();
        if (apkBytes.length < 1024 ||
            apkBytes[0] != 0x50 ||
            apkBytes[1] != 0x4B) {
          return VivoUploadResult(
            ok: false,
            message: '本地文件不是有效 APK（${apkBytes.length} bytes），请重新下载',
          );
        }
      }

      if (webview == null) {
        webview = await VivoSession.openManaged(
          url: _config.vivoCreateTestUrlWithPrivacy,
          title: 'vivo · 隐私检测提交',
          config: _config,
          autoLogin: true,
        );
        await Future<void>.delayed(const Duration(seconds: 6));
        for (var i = 0; i < 30; i++) {
          if (!webview.isNavigating.value) break;
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
      } else {
        await Future<void>.delayed(const Duration(seconds: 2));
      }

      final page = await _readPage(webview);
      if (VivoSession.looksLikeCaptcha('${page['text']}')) {
        return VivoUploadResult(
          ok: false,
          needCaptcha: true,
          needLogin: true,
          message: '验证码未通过，请人工完成后再点检测',
        );
      }
      if (VivoSession.looksLikeLogin('${page['text']}')) {
        return VivoUploadResult(
          ok: false,
          needLogin: true,
          message: '仍在登录页，请先打开登录完成验证',
        );
      }

      if (!skipUpload) {
        // HTTPS 页无法 fetch 本机 HTTP（mixed content），
        // 把 APK 按 base64 分块注入页面，再交给页面 VUpload 组件上传。
        onProgress?.call(
          '注入 APK 到页面（${(apkBytes!.length / (1024 * 1024)).toStringAsFixed(1)} MB）…',
        );
        await _pushApkBytesToPage(webview, apkBytes!, onProgress: onProgress);
        onProgress?.call('填写任务名 / 分类 / 隐私项并触发上传…');
      } else {
        onProgress?.call('跳过上传：填表并选择已有版本…');
      }
      var inject = await _runInjectAndWait(
        webview,
        fileName: fileName,
        taskName: taskName,
        skipUpload: skipUpload,
      );

      if (inject['needLogin'] == true) {
        return VivoUploadResult(
          ok: false,
          needLogin: true,
          message: '${inject['message'] ?? '需要登录'}',
        );
      }
      final fillStarted =
          inject['ok'] == true || inject['uploading'] == true;
      if (!fillStarted) {
        await Future<void>.delayed(const Duration(seconds: 4));
        inject = await _runInjectAndWait(
          webview,
          fileName: fileName,
          taskName: taskName,
          skipUpload: skipUpload,
        );
        if (inject['needLogin'] == true) {
          return VivoUploadResult(
            ok: false,
            needLogin: true,
            message: '${inject['message'] ?? '需要登录'}',
          );
        }
        if (inject['ok'] != true && inject['uploading'] != true) {
          return VivoUploadResult(
            ok: false,
            message: '${inject['message'] ?? 'WebView 注入上传失败'}'
                '（请确认设置里的分类名、隐私政策链接，以及创建任务 URL）',
            raw: '$inject',
          );
        }
      }

      // 上传走页面 VUploader：大包常超 3 分钟。
      // 分片重试时官网进度会回落，只要百分比有变化或有上传网络活动就算进展。
      onProgress?.call('等待页面上传与提交…');
      const maxWaitSec = 900;
      const stallLimitSec = 180;
      const stallLimitNearEndSec = 360; // ≥85% 常进入合并/解析，进度条不动更久
      var lastPct = -1;
      var lastSeenPct = -1;
      var lastNetAt = 0;
      var lastProgressAt = DateTime.now();
      Map<String, dynamic>? lastUpload;
      for (var i = 0; i < maxWaitSec; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        final String? raw;
        try {
          raw = await webview.evaluateJavaScript(
            r'''
(function(){
  try {
    return window.__vivoPrivacyUploadResult
      ? JSON.stringify(window.__vivoPrivacyUploadResult)
      : JSON.stringify({pending:true});
  } catch (e) {
    return JSON.stringify({ok:false, message:String(e)});
  }
})()
''',
          );
        } catch (e) {
          if (VivoSession.isWebviewGone(e)) throw VivoWebviewClosedException();
          rethrow;
        }
        final map = _parseJsonMap(raw);
        if (map['pending'] == true) continue;
        if (map['uploading'] == true) {
          lastUpload = map;
          final pct = _asInt(map['percent']);
          final peak = _asInt(map['peakPercent']) ?? pct;
          final netAt = _asInt(map['netAt']) ?? 0;
          final phaseMsg = '${map['message'] ?? ''}'.trim();
          if (phaseMsg.contains('选择') || phaseMsg.contains('跳过')) {
            onProgress?.call(phaseMsg);
            lastProgressAt = DateTime.now();
            continue;
          }
          if (pct != null) {
            final peakVal = peak ?? pct;
            onProgress?.call(
              pct < peakVal
                  ? '页面上传中 $pct%（峰值 $peakVal%，分片重试会回落）'
                  : '页面上传中 $pct%',
            );
            // 进度升高、回落（分片重试）或仍有 file-parse 网络活动，都续命
            final moved = pct != lastSeenPct ||
                netAt > lastNetAt ||
                peakVal > lastPct;
            if (moved) {
              lastSeenPct = pct;
              if (peakVal > lastPct) lastPct = peakVal;
              if (netAt > lastNetAt) lastNetAt = netAt;
              lastProgressAt = DateTime.now();
            }
          } else if (netAt > lastNetAt) {
            lastNetAt = netAt;
            lastProgressAt = DateTime.now();
          }
          final limit =
              lastPct >= 85 ? stallLimitNearEndSec : stallLimitSec;
          final stalled =
              DateTime.now().difference(lastProgressAt).inSeconds >= limit;
          if (stalled && lastPct >= 0) {
            return VivoUploadResult(
              ok: false,
              message: '页面上传卡住（停在 $lastPct%，${limit}s 无进展）',
              raw: '$map',
            );
          }
          continue;
        }
        inject = map;
        break;
      }

      // 轮询耗尽仍停在 uploading：用最后一次进度报错（避免仍显示 percent:0）
      if (inject['uploading'] == true) {
        final stuck = lastUpload ?? inject;
        final pct = _asInt(stuck['percent']);
        return VivoUploadResult(
          ok: false,
          message: pct == null
              ? '页面上传超时（VUpload 未完成）'
              : '页面上传超时（停在 $pct%）',
          raw: '$stuck',
        );
      }

      if (inject['ok'] != true) {
        return VivoUploadResult(
          ok: false,
          message: '${inject['message'] ?? '页面上传/提交未完成'}',
          raw: '$inject',
        );
      }

      onProgress?.call('等待提交结果…');
      await Future<void>.delayed(const Duration(seconds: 5));
      final after = await _readPage(webview);
      final text = '${after['text'] ?? ''}';
      if (_looksLikeSubmitSuccess(text) || inject['submitted'] == true) {
        return VivoUploadResult(
          ok: true,
          message: '${inject['message'] ?? '已提交隐私测试'}',
          raw: '$inject',
        );
      }
      if ((text.contains('次数') && text.contains('上限')) ||
          text.contains('最多5')) {
        return VivoUploadResult(
          ok: false,
          message: '可能已达今日隐私测试次数上限（约 5 次）',
          raw: text.length > 1500 ? text.substring(0, 1500) : text,
        );
      }
      return VivoUploadResult(
        ok: true,
        message: '已触发提交，请随后刷新报告状态确认',
        raw: text.length > 1500 ? text.substring(0, 1500) : text,
      );
    } on VivoWebviewClosedException catch (e) {
      return VivoUploadResult(
        ok: false,
        needLogin: true,
        message: '$e（上传过程中请保持弹出窗口打开）',
      );
    } catch (e) {
      if (VivoSession.isWebviewGone(e)) {
        return VivoUploadResult(
          ok: false,
          needLogin: true,
          message: 'vivo WebView 窗口已关闭，请勿关闭弹窗后重试',
        );
      }
      return VivoUploadResult(ok: false, message: 'WebView 上传异常: $e');
    } finally {
      if (ownsWebview) {
        try {
          webview?.close();
        } catch (_) {}
      }
    }
  }

  /// 分块把 APK bytes 注入页面，避免 HTTPS→HTTP mixed content。
  Future<void> _pushApkBytesToPage(
    Webview webview,
    List<int> bytes, {
    void Function(String message)? onProgress,
  }) async {
    const chunkSize = 256 * 1024; // 256KB raw → ~350KB base64
    try {
      await webview.evaluateJavaScript('''
(function(){
  window.__vivoApkBytes = new Uint8Array(${bytes.length});
  window.__vivoApkOffset = 0;
  window.__vivoApkAppendB64 = function(b64) {
    var bin = atob(b64);
    var out = window.__vivoApkBytes;
    var off = window.__vivoApkOffset;
    for (var i = 0; i < bin.length; i++) {
      out[off++] = bin.charCodeAt(i);
    }
    window.__vivoApkOffset = off;
    return off;
  };
  return 'ok';
})()
''');
    } catch (e) {
      if (VivoSession.isWebviewGone(e)) throw VivoWebviewClosedException();
      rethrow;
    }

    final total = bytes.length;
    var sent = 0;
    while (sent < total) {
      final end = (sent + chunkSize > total) ? total : sent + chunkSize;
      final chunk = base64Encode(bytes.sublist(sent, end));
      try {
        await webview.evaluateJavaScript(
          'window.__vivoApkAppendB64(${jsonEncode(chunk)})',
        );
      } catch (e) {
        if (VivoSession.isWebviewGone(e)) throw VivoWebviewClosedException();
        rethrow;
      }
      sent = end;
      // 约每 2MB 报一次，避免高频回调在 layout 阶段触发 setState
      if (sent == total ||
          (sent % (chunkSize * 8) < chunkSize && sent > chunkSize)) {
        final pct = (sent * 100 / total).toStringAsFixed(0);
        onProgress?.call('注入 APK $pct%');
      }
    }

    try {
      final check = await webview.evaluateJavaScript(
        r'(window.__vivoApkOffset === window.__vivoApkBytes.length) ? "ok" : ("len="+window.__vivoApkOffset+"/"+window.__vivoApkBytes.length)',
      );
      if (check == null || !check.contains('ok')) {
        throw StateError('APK 注入校验失败: $check');
      }
    } catch (e) {
      if (VivoSession.isWebviewGone(e)) throw VivoWebviewClosedException();
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _runInjectAndWait(
    Webview webview, {
    required String fileName,
    required String taskName,
    bool skipUpload = false,
  }) async {
    final startScript = _buildInjectUploadScript(
      fileName: fileName,
      taskName: taskName,
      skipUpload: skipUpload,
    );
    try {
      await webview.evaluateJavaScript(startScript);
    } catch (e) {
      if (VivoSession.isWebviewGone(e)) throw VivoWebviewClosedException();
      rethrow;
    }

    // 填表阶段很快；上传阶段由外层长轮询。这里等到「已开始上传」或终态。
    for (var i = 0; i < 60; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final String? raw;
      try {
        raw = await webview.evaluateJavaScript(
          r'''
(function(){
  try {
    return window.__vivoPrivacyUploadResult
      ? JSON.stringify(window.__vivoPrivacyUploadResult)
      : JSON.stringify({pending:true});
  } catch (e) {
    return JSON.stringify({ok:false, message:String(e)});
  }
})()
''',
        );
      } catch (e) {
        if (VivoSession.isWebviewGone(e)) throw VivoWebviewClosedException();
        rethrow;
      }
      final map = _parseJsonMap(raw);
      if (map['pending'] == true) continue;
      // uploading / ok / fail 都返回，外层继续等上传
      return map;
    }
    return {
      'ok': false,
      'message': '注入填表超时（页面控件未就绪）',
    };
  }

  String _buildInjectUploadScript({
    required String fileName,
    required String taskName,
    bool skipUpload = false,
  }) {
    final nameLit = jsonEncode(fileName);
    final taskLit = jsonEncode(
      taskName.trim().isEmpty ? fileName.replaceAll('.apk', '') : taskName.trim(),
    );
    final privacyUrlLit = jsonEncode(_config.vivoPrivacyPolicyUrl.trim());
    final firstTypeLit = jsonEncode(_config.vivoFirstTypeName.trim());
    final secondTypeLit = jsonEncode(_config.vivoSecondTypeName.trim());
    final skipLit = skipUpload ? 'true' : 'false';
    return '''
(function(){
  if (window.__vivoPrivacyUploadRunning) return 'busy';
  window.__vivoPrivacyUploadRunning = true;
  window.__vivoPrivacyUploadResult = {pending:true, phase:'start'};
  function done(obj){
    window.__vivoPrivacyUploadResult = obj;
    window.__vivoPrivacyUploadRunning = false;
  }
  function setProgress(obj){
    window.__vivoPrivacyUploadResult = obj;
  }
  function sleep(ms){ return new Promise(function(r){ setTimeout(r, ms); }); }
  function setInputValue(el, value){
    if (!el) return false;
    var proto = el.tagName === 'TEXTAREA'
      ? HTMLTextAreaElement.prototype
      : HTMLInputElement.prototype;
    var desc = Object.getOwnPropertyDescriptor(proto, 'value');
    if (desc && desc.set) desc.set.call(el, value);
    else el.value = value;
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
    return true;
  }
  function textOf(el){ return ((el && (el.innerText || el.textContent)) || '').trim(); }
  function matchLabel(text, prefer){
    if (!prefer) return true;
    return text === prefer || text.indexOf(prefer) >= 0 || prefer.indexOf(text) >= 0;
  }
  async function pickSelectByPlaceholder(placeholder, preferLabel){
    var wraps = Array.prototype.slice.call(document.querySelectorAll('.el-select'));
    var wrap = wraps.find(function(w){
      var input = w.querySelector('input');
      var ph = (input && (input.getAttribute('placeholder') || input.placeholder)) || '';
      return ph.indexOf(placeholder) >= 0;
    });
    if (!wrap) return {ok:false, message:'未找到下拉: '+placeholder};
    var input = wrap.querySelector('input') || wrap;
    input.click();
    await sleep(400);
    var dropdowns = Array.prototype.slice.call(document.querySelectorAll('.el-select-dropdown'));
    var visible = dropdowns.filter(function(d){
      return d.offsetParent !== null || (d.style && d.style.display !== 'none');
    });
    var dd = visible[visible.length - 1] || dropdowns[dropdowns.length - 1];
    if (!dd) return {ok:false, message:'下拉未展开: '+placeholder};
    var options = Array.prototype.slice.call(dd.querySelectorAll('.el-select-dropdown__item'));
    if (!options.length) return {ok:false, message:'下拉无选项: '+placeholder};
    var target = options.find(function(o){ return matchLabel(textOf(o), preferLabel); }) || options[0];
    target.click();
    await sleep(500);
    return {ok:true, selected: textOf(target)};
  }
  function ensurePrivacyModule(){
    var boxes = Array.prototype.slice.call(document.querySelectorAll('.el-checkbox'));
    var hit = false;
    boxes.forEach(function(box){
      var t = textOf(box);
      if (t.indexOf('隐私') < 0) return;
      hit = true;
      var input = box.querySelector('input[type="checkbox"]');
      var checked = (input && input.checked) || box.className.indexOf('is-checked') >= 0;
      if (!checked) {
        try { (input || box).click(); } catch(e) { try { box.click(); } catch(_){} }
      }
    });
    return hit;
  }
  function fillPrivacyUrl(url){
    if (!url) return false;
    var labels = Array.prototype.slice.call(document.querySelectorAll('.el-form-item'));
    for (var i = 0; i < labels.length; i++) {
      var item = labels[i];
      var label = textOf(item.querySelector('.el-form-item__label'));
      if (label.indexOf('隐私政策') < 0) continue;
      var input = item.querySelector('input');
      return setInputValue(input, url);
    }
    // fallback: placeholder
    var inputs = Array.prototype.slice.call(document.querySelectorAll('input'));
    var target = inputs.find(function(inp){
      var ph = inp.getAttribute('placeholder') || '';
      return ph.indexOf('http') >= 0 && ph.indexOf('隐私') < 0;
    });
    // prefer the long privacy placeholder
    target = inputs.find(function(inp){
      var ph = inp.getAttribute('placeholder') || '';
      return ph.indexOf('http://') >= 0 || ph.indexOf('https://') >= 0;
    }) || target;
    return setInputValue(target, url);
  }
  function fillTaskName(name){
    var items = Array.prototype.slice.call(document.querySelectorAll('.el-form-item'));
    for (var i = 0; i < items.length; i++) {
      var item = items[i];
      var label = textOf(item.querySelector('.el-form-item__label'));
      if (label.indexOf('任务名称') < 0) continue;
      return setInputValue(item.querySelector('input'), name);
    }
    var input = document.querySelector('input[placeholder*="测试任务名称"]');
    return setInputValue(input, name);
  }
  function ensureAgree(){
    var boxes = Array.prototype.slice.call(document.querySelectorAll('.el-checkbox'));
    for (var i = 0; i < boxes.length; i++) {
      var box = boxes[i];
      var t = textOf(box.parentElement || box);
      if (t.indexOf('同意') < 0 && t.indexOf('云服务条款') < 0) continue;
      var input = box.querySelector('input[type="checkbox"]');
      var checked = (input && input.checked) || box.className.indexOf('is-checked') >= 0;
      if (!checked) {
        try { (input || box).click(); } catch(e) {}
      }
      return true;
    }
    return false;
  }
  function findFileInput(){
    return document.querySelector('.common-upload input[type="file"]')
      || document.querySelector('input[type="file"]');
  }
  function clickSubmit(){
    var buttons = Array.prototype.slice.call(document.querySelectorAll('button, a, input[type="button"], input[type="submit"]'));
    var btn = buttons.find(function(b){
      var t = (b.innerText || b.textContent || b.value || '').trim();
      return t === '提交' || t.indexOf('提交测试') >= 0 || t.indexOf('开始测试') >= 0;
    });
    if (btn) { try { btn.click(); return true; } catch(e) { return false; } }
    return false;
  }
  function uploadRoot(){
    return document.querySelector('.common-upload')
      || document.querySelector('.el-upload')
      || document.body;
  }
  function historyItems(){
    return Array.prototype.slice.call(
      document.querySelectorAll('.history-item, .upload-history-item, .file-history-item')
    );
  }
  function historyItemMatches(el, name){
    if (!el || !name) return false;
    var t = textOf(el);
    if (!t) return false;
    if (t.indexOf(name) >= 0) return true;
    // 文件名无扩展名也能对上
    var base = String(name).replace(/\\.apk\$/i, '');
    return base && t.indexOf(base) >= 0;
  }
  function findHistoryItem(name){
    var items = historyItems();
    if (!items.length) return null;
    // 优先精确匹配本次文件名；否则取列表第一项（通常最新）
    return items.find(function(el){ return historyItemMatches(el, name); }) || null;
  }
  function isHistoryItemActive(el){
    if (!el) return false;
    var cls = el.className || '';
    return (typeof cls === 'string' ? cls : String(cls)).indexOf('active') >= 0
      || el.getAttribute('aria-selected') === 'true'
      || !!el.querySelector('.is-active, .active, .el-radio.is-checked');
  }
  async function selectUploadedVersion(name){
    // 上传完成后必须点选刚传的包，否则提交会用旧版本或空选
    // skipUpload 时 name 可能是版本号；匹配不到则点列表第一项（通常最新）
    for (var attempt = 0; attempt < 20; attempt++) {
      var items = historyItems();
      var item = findHistoryItem(name);
      if (!item && items.length) {
        item = items[0];
      }
      if (item) {
        if (!isHistoryItemActive(item)) {
          try { item.click(); } catch (e) {}
          await sleep(400);
        }
        if (isHistoryItemActive(item) || historyItemMatches(item, name) || !name) {
          if (!isHistoryItemActive(item)) {
            try { item.click(); } catch (e2) {}
            await sleep(300);
          }
          return {
            ok: true,
            selected: textOf(item).slice(0, 120),
            via: historyItemMatches(item, name) ? 'name' : 'first'
          };
        }
      }
      // 没有历史列表时：上传区已显示本文件名 / 「重新上传」也算已选中当前包
      var root = uploadRoot();
      var rootText = textOf(root) || '';
      if (rootText.indexOf('重新上传') >= 0 &&
          (!name || historyItemMatches(root, name) || /\\.apk/i.test(rootText))) {
        return {ok:true, selected: name || textOf(root).slice(0, 120), via:'upload-area'};
      }
      await sleep(500);
    }
    var still = historyItems();
    return {
      ok: false,
      message: still.length
        ? ('未选中目标版本（列表 ' + still.length + ' 项，目标: ' + (name || '(最新)') + '）')
        : ('未出现可选版本（目标: ' + (name || '(最新)') + '）')
    };
  }
  function uploadLooksDone(expectedName){
    var root = uploadRoot();
    var text = textOf(root) || ((document.body && document.body.innerText) || '');
    if (text.indexOf('重新上传') >= 0) return true;
    // 仅当 active 的历史项对得上本次文件名时，才算本次上传完成
    // （旧包残留 active 会导致误判「已完成」并跳过选版本）
    var active = document.querySelector('.history-item.active, .upload-history-item.active, .file-history-item.active');
    if (active && historyItemMatches(active, expectedName)) return true;
    var matched = findHistoryItem(expectedName);
    if (matched && isHistoryItemActive(matched)) return true;
    // 成功态：列表里出现成功图标 / 已上传文件名
    if (root.querySelector('.el-icon-circle-check, .el-icon-success, .el-upload-list__item.is-success')) {
      return true;
    }
    var pctNodes = root.querySelectorAll('.el-progress__text, .upload-progress, .el-progress');
    for (var i = 0; i < pctNodes.length; i++) {
      var m = textOf(pctNodes[i]).match(/(\\d+)\\s*%/);
      if (m && Number(m[1]) >= 100) return true;
    }
    // 进度条消失且上传区已有文件名（.apk），视为完成
    var progressVisible = !!root.querySelector('.el-progress');
    if (!progressVisible) {
      var tip = root.querySelector('.upload-tips, .el-upload-list__item-name, .file-name');
      var tipText = textOf(tip);
      if (tipText && /\\.apk/i.test(tipText) && tipText.indexOf('点击或拖拽') < 0) return true;
    }
    return false;
  }
  function uploadPercent(){
    var root = uploadRoot();
    var nodes = root.querySelectorAll('.el-progress__text, .upload-progress, .el-progress__text span');
    var best = null;
    for (var i = 0; i < nodes.length; i++) {
      var m = textOf(nodes[i]).match(/(\\d+)\\s*%/);
      if (!m) continue;
      var n = Number(m[1]);
      if (best == null || n > best) best = n;
    }
    // 兜底：整页第一个带 % 的进度（旧逻辑），但仍取最大
    if (best == null) {
      var all = document.querySelectorAll('.el-progress__text, .upload-progress');
      for (var j = 0; j < all.length; j++) {
        var m2 = textOf(all[j]).match(/(\\d+)\\s*%/);
        if (!m2) continue;
        var n2 = Number(m2[1]);
        if (best == null || n2 > best) best = n2;
      }
    }
    return best;
  }
  // 监听 file-parse 分片请求：进度条回落/停滞时，有网络活动仍算「在传」
  if (!window.__vivoUploadNetHooked) {
    window.__vivoUploadNetHooked = true;
    window.__vivoUploadNetAt = 0;
    function markNet(){ window.__vivoUploadNetAt = Date.now(); }
    function isUploadUrl(u){
      try {
        var s = String(u || '');
        // 正式站分片走 file-parse；其它候选只认明显的上传路径
        return s.indexOf('file-parse') >= 0
          || /\\/(chunk|part|merge|multipart)/i.test(s)
          || (s.indexOf('upload') >= 0 && s.indexOf('vivo') >= 0);
      } catch (e) { return false; }
    }
    try {
      var XO = XMLHttpRequest.prototype.open;
      var XS = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.open = function(method, url){
        this.__vivoUploadUrl = url;
        return XO.apply(this, arguments);
      };
      XMLHttpRequest.prototype.send = function(){
        if (isUploadUrl(this.__vivoUploadUrl)) {
          markNet();
          try {
            this.addEventListener('progress', markNet);
            this.upload && this.upload.addEventListener('progress', markNet);
            this.addEventListener('loadend', markNet);
          } catch (e) {}
        }
        return XS.apply(this, arguments);
      };
    } catch (e) {}
    try {
      var ofetch = window.fetch;
      if (typeof ofetch === 'function') {
        window.fetch = function(input, init){
          var url = (typeof input === 'string') ? input : (input && input.url);
          if (isUploadUrl(url)) markNet();
          return ofetch.apply(this, arguments);
        };
      }
    } catch (e) {}
  }

  (async function(){
    try {
      var bodyText = (document.body && document.body.innerText) || '';
      if (bodyText.indexOf('请先登录') >= 0 || bodyText.indexOf('重新登录') >= 0) {
        done({ok:false, needLogin:true, message:'需要登录'});
        return;
      }
      var fileName = $nameLit;
      var taskName = $taskLit;
      var privacyUrl = $privacyUrlLit;
      var firstType = $firstTypeLit;
      var secondType = $secondTypeLit;
      var skipUpload = $skipLit;
      if (!skipUpload && (!window.__vivoApkBytes || !window.__vivoApkBytes.length)) {
        done({ok:false, message:'页面内 APK 数据未就绪'});
        return;
      }

      // 等表单渲染
      for (var w = 0; w < 40; w++) {
        if (document.querySelector('.el-form') && (document.body.innerText || '').indexOf('应用分类') >= 0) break;
        await sleep(250);
      }
      var pageText = document.body.innerText || '';
      if (pageText.indexOf('应用分类') < 0 && pageText.indexOf('文件上传') < 0) {
        done({ok:false, message:'未进入创建任务表单页，请检查创建任务 URL / 登录态'});
        return;
      }

      fillTaskName(taskName);
      await sleep(200);

      var first = await pickSelectByPlaceholder('一级分类', firstType);
      if (!first.ok) { done({ok:false, message:first.message || '一级分类选择失败'}); return; }
      var second = await pickSelectByPlaceholder('二级分类', secondType);
      if (!second.ok) { done({ok:false, message:second.message || '二级分类选择失败'}); return; }

      ensurePrivacyModule();
      await sleep(300);
      if (privacyUrl) fillPrivacyUrl(privacyUrl);
      ensureAgree();

      var lastPct = 100;
      if (!skipUpload) {
        var file = new File([window.__vivoApkBytes], fileName, {
          type: 'application/vnd.android.package-archive'
        });
        var input = findFileInput();
        if (!input) {
          done({ok:false, message:'页面未找到文件上传控件（common-upload）'});
          return;
        }
        var dt = new DataTransfer();
        dt.items.add(file);
        input.files = dt.files;
        input.dispatchEvent(new Event('input', { bubbles: true }));
        input.dispatchEvent(new Event('change', { bubbles: true }));
        setProgress({
          uploading: true,
          percent: 0,
          message: '已触发页面上传: 分类=' + (first.selected||'') + '/' + (second.selected||'')
        });

        // 等 VUploader：分片重试进度会回落，百分比变化或 file-parse 网络活动都续命
        var uploaded = false;
        lastPct = -1;      // 峰值（展示/报错用）
        var lastSeenPct = -1;  // 最近一次读到的原始进度
        var lastNetAt = 0;
        var stall = 0;
        var maxWait = 900;
        for (var i = 0; i < maxWait; i++) {
          await sleep(1000);
          var pct = uploadPercent();
          var netAt = window.__vivoUploadNetAt || 0;
          var shown = pct == null ? (lastPct >= 0 ? lastPct : 0) : pct;
          var peak = Math.max(lastPct, shown);
          setProgress({
            uploading: true,
            percent: shown,
            peakPercent: peak,
            netAt: netAt,
            message: '页面上传中'
          });
          var moved = false;
          if (pct != null) {
            if (pct !== lastSeenPct) { lastSeenPct = pct; moved = true; }
            if (pct > lastPct) { lastPct = pct; moved = true; }
          }
          if (netAt > lastNetAt) { lastNetAt = netAt; moved = true; }
          if (moved) stall = 0; else stall++;
          if (uploadLooksDone(fileName)) { uploaded = true; break; }
          var t = (document.body && document.body.innerText) || '';
          if (t.indexOf('上传失败') >= 0 || t.indexOf('鉴权失败') >= 0) {
            done({ok:false, message:'页面上传失败: ' + t.slice(0, 200), percent: lastPct});
            return;
          }
          // ≥85% 常卡在合并/APK 解析，放宽到 360s；此前 180s
          var stallLimit = lastPct >= 85 ? 360 : 180;
          if (lastPct >= 0 && stall >= stallLimit) {
            done({
              ok:false,
              message:'页面上传卡住（停在 ' + lastPct + '%，' + stallLimit + 's 无进展）',
              percent: lastPct
            });
            return;
          }
          if (lastPct < 0 && stall >= 180) {
            done({ok:false, message:'页面上传无响应（未出现进度）'});
            return;
          }
        }
        if (!uploaded) {
          done({
            ok:false,
            message: lastPct >= 0
              ? ('页面上传超时（停在 ' + lastPct + '%）')
              : '页面上传超时（VUpload 未完成）',
            percent: lastPct >= 0 ? lastPct : 0
          });
          return;
        }
      }

      setProgress({
        uploading: true,
        percent: 100,
        peakPercent: Math.max(lastPct, 100),
        message: skipUpload
          ? '跳过上传，选择已有版本…'
          : '上传完毕，选择刚上传的版本…'
      });
      var picked = await selectUploadedVersion(fileName);
      if (!picked.ok) {
        done({
          ok: false,
          message: picked.message || (skipUpload
            ? '未选中已有版本（请确认创建页已有历史包）'
            : '上传完毕但未选中刚上传的版本'),
          percent: 100
        });
        return;
      }

      ensurePrivacyModule();
      if (privacyUrl) fillPrivacyUrl(privacyUrl);
      ensureAgree();
      await sleep(500);
      var submitted = clickSubmit();
      done({
        ok: true,
        submitted: submitted,
        skipUpload: skipUpload,
        selectedVersion: picked.selected || fileName,
        message: submitted
          ? ((skipUpload ? '已跳过上传并提交' : '已选版本并提交')
            + '（' + (first.selected||'') + '/' + (second.selected||'') + '）')
          : (skipUpload
            ? '已跳过上传并选中版本，但未找到提交按钮（请人工点提交）'
            : '已选版本并完成上传，但未找到提交按钮（请人工点提交）')
      });
    } catch (e) {
      done({ok:false, message: String(e && e.message ? e.message : e)});
    }
  })();
  return 'started';
})()
''';
  }

  Future<Map<String, dynamic>> _readPage(Webview webview) async {
    try {
      final raw = await webview.evaluateJavaScript(r'''
(function(){
  try {
    var body = document.body ? (document.body.innerText || '') : '';
    return JSON.stringify({
      title: document.title || '',
      href: location.href || '',
      text: body.slice(0, 16000)
    });
  } catch (e) {
    return JSON.stringify({error: String(e)});
  }
})()
''');
      return _parseJsonMap(raw);
    } catch (e) {
      if (VivoSession.isWebviewGone(e)) throw VivoWebviewClosedException();
      rethrow;
    }
  }

  int? _asInt(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v.trim());
    return null;
  }

  Map<String, dynamic> _parseJsonMap(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    var s = raw.trim();
    // Promise 结果有时被包成带引号 JSON
    for (var i = 0; i < 2; i++) {
      if (s.startsWith('"') && s.endsWith('"')) {
        try {
          s = jsonDecode(s) as String;
        } catch (_) {
          break;
        }
      }
    }
    try {
      final decoded = jsonDecode(s);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return {'raw': s};
  }

  bool _looksLikeSubmitSuccess(String text) {
    return text.contains('提交成功') ||
        text.contains('创建成功') ||
        text.contains('测试中') ||
        text.contains('排队') ||
        text.contains('已提交');
  }
}
