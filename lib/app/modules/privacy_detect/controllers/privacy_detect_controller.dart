import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:flutter_web_version_admin/app/commons/auth_session.dart';
import 'package:flutter_web_version_admin/app/commons/error_dialog.dart';
import 'package:flutter_web_version_admin/app/commons/privacy_detect/privacy_detect_config_store.dart';
import 'package:flutter_web_version_admin/app/commons/privacy_detect/privacy_detect_task_store.dart';
import 'package:flutter_web_version_admin/app/commons/privacy_detect/vivo_apk_list.dart';
import 'package:flutter_web_version_admin/app/commons/privacy_detect/vivo_privacy_uploader.dart';
import 'package:flutter_web_version_admin/app/commons/privacy_detect/vivo_session.dart';
import 'package:flutter_web_version_admin/app/commons/privacy_detect/zealot_client.dart';
import 'package:flutter_web_version_admin/app/routes/app_pages.dart';

enum _DetectApkSource { cancel, localPick, cache, download, skipUpload }

/// 当前检测槽位（不跟版本列表逐条挂钩，只跟踪「最新一次检测」）。
const _kCurrentSlotKey = '__current__';

const _kMaxLogs = 200;

enum PrivacyLogLevel { info, warn, error }

class PrivacyDetectLogEntry {
  PrivacyDetectLogEntry({
    required this.at,
    required this.level,
    required this.message,
  });

  final DateTime at;
  final PrivacyLogLevel level;
  final String message;

  String get timeLabel {
    final h = at.hour.toString().padLeft(2, '0');
    final m = at.minute.toString().padLeft(2, '0');
    final s = at.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  String get levelLabel => switch (level) {
        PrivacyLogLevel.info => 'INFO',
        PrivacyLogLevel.warn => 'WARN',
        PrivacyLogLevel.error => 'ERROR',
      };

  String get plainText => '[$timeLabel][$levelLabel] $message';
}

class PrivacyDetectController extends GetxController {
  final config = PrivacyDetectConfigStore.instance;
  final taskStore = PrivacyDetectTaskStore.instance;

  late final ZealotClient _zealot;
  late final VivoPrivacyUploader _uploader;
  late final VivoApkList _apkList;

  final zealotBaseUrlController = TextEditingController();
  final zealotTokenController = TextEditingController();
  final zealotChannelKeyController = TextEditingController();
  final zealotChannelPasswordController = TextEditingController();
  final vivoUserController = TextEditingController();
  final vivoPassController = TextEditingController();
  final packageNameController = TextEditingController();
  final createTestUrlController = TextEditingController();
  final privacyReportUrlController = TextEditingController();
  final apkListUrlController = TextEditingController();
  final privacyPolicyUrlController = TextEditingController();
  final firstTypeNameController = TextEditingController();
  final secondTypeNameController = TextEditingController();

  final isAdmin = false.obs;
  final busy = false.obs;
  final statusText = ''.obs;
  final releases = <ZealotRelease>[].obs;
  final detectingKey = ''.obs;

  /// 界面展示的当前检测（版本 / build / 通过失败）。
  final currentTask = Rxn<PrivacyDetectTask>();

  /// 最近一次用于检测的 Winner 包（查缓存 APK 用）。
  final latestRelease = Rxn<ZealotRelease>();

  /// 最近操作日志（新在前），可复制、持久查看。
  final logs = <PrivacyDetectLogEntry>[].obs;

  DateTime? _lastStatusAt;
  DateTime? _lastInfoLogAt;
  String? _pendingStatus;
  bool _statusFrameScheduled = false;

  @override
  void onInit() {
    super.onInit();
    _zealot = ZealotClient(config: config);
    _uploader = VivoPrivacyUploader(config: config);
    _apkList = VivoApkList(config: config);
    _bootstrap();
  }

  @override
  void onClose() {
    zealotBaseUrlController.dispose();
    zealotTokenController.dispose();
    zealotChannelKeyController.dispose();
    zealotChannelPasswordController.dispose();
    vivoUserController.dispose();
    vivoPassController.dispose();
    packageNameController.dispose();
    createTestUrlController.dispose();
    privacyReportUrlController.dispose();
    apkListUrlController.dispose();
    privacyPolicyUrlController.dispose();
    firstTypeNameController.dispose();
    secondTypeNameController.dispose();
    super.onClose();
  }

  Future<void> _bootstrap() async {
    final auth = Get.find<AuthSession>();
    try {
      await auth.loadFromAppwrite();
    } catch (_) {}
    final ok = auth.isAdmin.value;
    isAdmin.value = ok;
    if (!ok) {
      SmartDialog.showToast('仅管理员可使用安卓隐私检测');
      Get.offNamed(Routes.HOME);
      return;
    }
    await config.load();
    await taskStore.load();
    _syncControllersFromConfig();
    // 进页不读本地缓存结论，直接从任务列表取最新版本与提审状态
    if (config.hasVivoLogin) {
      unawaited(_autoCheckReportOnEnter());
    } else {
      currentTask.value = null;
      _setStatus('请先在设置中配置 vivo 账号', logLevel: PrivacyLogLevel.warn);
    }
    // 进页自动拉 Winner 列表，避免「没有版本列表」的空态
    if (config.hasZealotConfig) {
      unawaited(refreshReleases());
    }
  }

  /// 进入界面：忽略本地任务缓存，拉取 vivo 任务列表最新一条。
  Future<void> _autoCheckReportOnEnter() async {
    currentTask.value = PrivacyDetectTask(
      releaseKey: _kCurrentSlotKey,
      releaseVersion: '',
      buildVersion: '',
      status: PrivacyDetectStatus.running,
      message: '正在查询 vivo 任务列表…',
    );
    _setStatus('正在查询 vivo 任务列表最新版本…');
    await refreshCurrentReport(silent: true, fromEnter: true);
  }

  void _syncControllersFromConfig() {
    zealotBaseUrlController.text = config.zealotBaseUrl;
    zealotTokenController.text = config.zealotToken;
    zealotChannelKeyController.text = config.zealotWinnerChannelKey;
    zealotChannelPasswordController.text = config.zealotChannelPassword;
    vivoUserController.text = config.vivoUsername;
    vivoPassController.text = config.vivoPassword;
    packageNameController.text = config.packageName;
    createTestUrlController.text = config.vivoCreateTestUrl;
    privacyReportUrlController.text = config.vivoPrivacyReportUrl;
    apkListUrlController.text = config.vivoApkListUrl;
    privacyPolicyUrlController.text = config.vivoPrivacyPolicyUrl;
    firstTypeNameController.text = config.vivoFirstTypeName;
    secondTypeNameController.text = config.vivoSecondTypeName;
  }

  Future<void> saveSettings({bool toast = true}) async {
    config.zealotBaseUrl = zealotBaseUrlController.text.trim().isEmpty
        ? 'https://app.winnermedical.com'
        : zealotBaseUrlController.text.trim();
    config.zealotToken = zealotTokenController.text.trim();
    config.zealotWinnerChannelKey = zealotChannelKeyController.text.trim();
    config.zealotChannelPassword = zealotChannelPasswordController.text;
    config.vivoUsername = vivoUserController.text.trim();
    config.vivoPassword = vivoPassController.text;
    config.packageName = packageNameController.text.trim().isEmpty
        ? 'com.winner.metaapp'
        : packageNameController.text.trim();
    config.vivoCreateTestUrl = createTestUrlController.text.trim().isEmpty
        ? 'https://dev.vivo.com.cn/vcl/#/auto-test/task/create'
        : createTestUrlController.text.trim();
    config.vivoPrivacyReportUrl = privacyReportUrlController.text.trim().isEmpty
        ? 'https://dev.vivo.com.cn/vcl/#/auto-test/latest-result/result'
        : privacyReportUrlController.text.trim();
    config.vivoApkListUrl = apkListUrlController.text.trim().isEmpty
        ? 'https://dev.vivo.com.cn/vcl/#/auto-test/apk/list'
        : apkListUrlController.text.trim();
    config.vivoPrivacyPolicyUrl = privacyPolicyUrlController.text.trim();
    config.vivoFirstTypeName = firstTypeNameController.text.trim();
    config.vivoSecondTypeName = secondTypeNameController.text.trim();
    await config.save();
    if (toast) SmartDialog.showToast('已保存本机配置');
  }

  Future<void> refreshReleases() async {
    if (busy.value) return;
    await saveSettings(toast: false);
    if (!config.hasZealotConfig) {
      SmartDialog.showToast('请先填写 Winner channel_key');
      return;
    }
    busy.value = true;
    _setStatus('拉取 Zealot Winner 版本…');
    try {
      final list = await _loadSortedReleases();
      releases
        ..clear()
        ..addAll(list);
      releases.refresh();
      if (list.isNotEmpty) latestRelease.value = list.first;
      _setStatus('共 ${list.length} 个版本');
      if (list.isEmpty) {
        SmartDialog.showToast('未拉到版本，请检查 token / channel_key');
      }
    } catch (e, st) {
      _setStatus('拉取失败: $e', logLevel: PrivacyLogLevel.error);
      appendLog(
        '拉取 Winner 版本失败\n$e\n$st',
        level: PrivacyLogLevel.error,
      );
      SmartDialog.showToast('拉取失败');
      await showCopyableErrorDialog(
        title: '拉取 Winner 版本失败',
        error: e,
        stackTrace: st,
        context: 'Zealot listWinnerVersions',
      );
    } finally {
      busy.value = false;
    }
  }

  Future<List<ZealotRelease>> _loadSortedReleases() async {
    if (!config.hasZealotConfig) {
      throw StateError('请先在设置中填写 Winner channel_key');
    }
    final list = await _zealot.listWinnerVersions(page: 1, perPage: 50);
    final sorted = [...list]
      ..sort((a, b) {
        final byVersion = b.version.compareTo(a.version);
        if (byVersion != 0) return byVersion;
        return b.buildVersion.compareTo(a.buildVersion);
      });
    return sorted;
  }

  Future<ZealotRelease> _fetchLatestRelease() async {
    final list = await _loadSortedReleases();
    if (list.isEmpty) {
      throw StateError('未拉到 Winner 版本，请检查 token / channel_key');
    }
    releases
      ..clear()
      ..addAll(list);
    releases.refresh();
    return list.first;
  }

  /// 一键检测 Winner 最新包。
  Future<void> detectLatest() async {
    if (busy.value) return;
    await saveSettings(toast: false);
    if (!config.hasVivoLogin) {
      SmartDialog.showToast('请先配置 vivo 账号密码');
      return;
    }

    busy.value = true;
    _setStatus('拉取最新 Winner 版本…');
    ZealotRelease release;
    try {
      release = await _fetchLatestRelease();
      latestRelease.value = release;
    } catch (e, st) {
      busy.value = false;
      _setStatus('拉取最新版本失败: $e', logLevel: PrivacyLogLevel.error);
      appendLog(
        '拉取最新 Winner 版本失败\n$e\n$st',
        level: PrivacyLogLevel.error,
      );
      SmartDialog.showToast('拉取最新版本失败');
      await showCopyableErrorDialog(
        title: '拉取最新 Winner 版本失败',
        error: e,
        stackTrace: st,
        context: 'detectLatest',
      );
      return;
    }
    busy.value = false;
    await detect(release, fromLatestShortcut: true);
  }

  /// 对指定 Winner 版本提交隐私检测（版本列表点「检测」）。
  Future<void> detect(
    ZealotRelease release, {
    bool fromLatestShortcut = false,
  }) async {
    if (busy.value) return;
    await saveSettings(toast: false);
    if (!config.hasVivoLogin) {
      SmartDialog.showToast('请先配置 vivo 账号密码');
      return;
    }

    latestRelease.value = release;
    final cachedPath = await _resolveUsableApkPath(release);
    final source = await Get.dialog<_DetectApkSource>(
      AlertDialog(
        title: Text(
          fromLatestShortcut ? '提交 vivo 隐私检测（最新包）' : '提交 vivo 隐私检测',
        ),
        content: Text(
          '将检测版本:\n'
          '版本: ${release.releaseVersion}\n'
          'Build: ${release.buildVersion}\n\n'
          'vivo 隐私测试每日约最多 5 次。\n\n'
          '${cachedPath == null ? '尚无本地 APK，可选手动选择或下载。' : '已找到本地包，可直接使用：\n$cachedPath'}\n\n'
          '「跳过上传」：不传 APK，直接选创建页已有历史版本并提交。',
        ),
        actions: [
          TextButton(
            onPressed: () => Get.back(result: _DetectApkSource.cancel),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Get.back(result: _DetectApkSource.skipUpload),
            child: const Text('跳过上传'),
          ),
          TextButton(
            onPressed: () => Get.back(result: _DetectApkSource.localPick),
            child: const Text('选本地 APK'),
          ),
          if (cachedPath != null)
            FilledButton.tonal(
              onPressed: () => Get.back(result: _DetectApkSource.cache),
              child: const Text('用本地包'),
            ),
          FilledButton(
            onPressed: () => Get.back(result: _DetectApkSource.download),
            child: Text(cachedPath == null ? '下载并检测' : '重新下载'),
          ),
        ],
      ),
    );
    if (source == null || source == _DetectApkSource.cancel) return;

    if (source == _DetectApkSource.download && !config.hasZealotConfig) {
      SmartDialog.showToast('下载需要先配置 Zealot channel_key');
      return;
    }

    busy.value = true;
    detectingKey.value = release.cacheKey;
    final skipUpload = source == _DetectApkSource.skipUpload;
    var task = PrivacyDetectTask(
      releaseKey: _kCurrentSlotKey,
      releaseVersion: release.releaseVersion,
      buildVersion: release.buildVersion,
      status: skipUpload
          ? PrivacyDetectStatus.submitting
          : PrivacyDetectStatus.downloading,
      message: skipUpload ? '跳过上传，准备提交' : '准备 APK',
      apkPath: currentTask.value?.apkPath ?? '',
    );
    await _persistCurrent(task);

    try {
      var apkPath = '';
      if (!skipUpload) {
        if (source == _DetectApkSource.localPick) {
          final picked = await _pickLocalApk();
          if (picked == null) {
            task.status = PrivacyDetectStatus.idle;
            task.message = '已取消选择 APK';
            await _persistCurrent(task);
            return;
          }
          apkPath = picked;
          task.message = '使用本地 APK: ${p.basename(apkPath)}';
          _setStatus(task.message);
        } else if (source == _DetectApkSource.cache) {
          if (cachedPath == null) {
            throw StateError('本地缓存 APK 已失效，请重新选择或下载');
          }
          apkPath = cachedPath;
          task.message = '使用本地包: ${p.basename(apkPath)}';
          _setStatus(task.message);
        } else {
          _setStatus('下载 APK…');
          apkPath = await _zealot.downloadApk(
            release,
            forceDownload: cachedPath != null,
            onProgress: (m) {
              task.message = m;
              _setStatus(m, throttle: true);
            },
          );
        }
        if (!ZealotClient.isLikelyApkFile(File(apkPath))) {
          throw StateError('所选文件不是有效 APK: $apkPath');
        }
        task.apkPath = apkPath;
      }
      task.status = PrivacyDetectStatus.submitting;
      task.message = skipUpload ? '跳过上传，准备提交' : '准备提交';
      await _persistCurrent(task);

      _setStatus(
        skipUpload ? '跳过上传，提交 vivo 隐私测试…' : '提交 vivo 隐私测试…',
      );
      final upload = await _uploader.submitPrivacyTest(
        apkPath: apkPath,
        skipUpload: skipUpload,
        preferVersionName: release.releaseVersion,
        taskName: '${release.releaseVersion}_${release.buildVersion}',
        onProgress: (m) {
          task.message = m;
          _setStatus(m, throttle: true);
        },
      );

      if (upload.needCaptcha || upload.needLogin) {
        task.status = PrivacyDetectStatus.needLogin;
        task.message = upload.message;
        await _persistCurrent(task);
        SmartDialog.showToast(upload.message);
        await _showDetectFailure(
          title: '需要登录 / 验证码',
          message: upload.message,
          raw: upload.raw,
          release: release,
        );
        return;
      }
      if (!upload.ok) {
        task.status = PrivacyDetectStatus.error;
        task.message = upload.message;
        await _persistCurrent(task);
        SmartDialog.showToast(upload.message);
        await _showDetectFailure(
          title: '隐私检测提交失败',
          message: upload.message,
          raw: upload.raw,
          release: release,
        );
        return;
      }

      task
        ..status = PrivacyDetectStatus.running
        ..message = upload.message
        ..submittedAt = DateTime.now();
      await _persistCurrent(task);
      await _zealot.trimCache();
      _setStatus('已提交，刷新报告状态…');
      await refreshCurrentReport(silent: true);
      SmartDialog.showToast('已提交检测');
    } catch (e, st) {
      task.status = PrivacyDetectStatus.error;
      task.message = '$e';
      await _persistCurrent(task);
      _setStatus('检测失败: $e', logLevel: PrivacyLogLevel.error);
      appendLog(
        '隐私检测失败 · ${release.displayLabel}\n$e\n$st',
        level: PrivacyLogLevel.error,
      );
      SmartDialog.showToast('检测失败');
      await showCopyableErrorDialog(
        title: '隐私检测失败',
        error: e,
        stackTrace: st,
        context: '版本: ${release.displayLabel}',
      );
    } finally {
      detectingKey.value = '';
      busy.value = false;
    }
  }

  Future<void> openVivoCreatePage() async {
    await _openVivoPageAfterSave(
      () => config.vivoCreateTestUrlWithPrivacy,
      label: '创建任务页',
    );
  }

  Future<void> openVivoResultPage() async {
    await _openVivoPageAfterSave(
      () => config.vivoPrivacyReportUrl,
      label: '提测结果页',
    );
  }

  Future<void> openVivoApkListPage() async {
    await _openVivoPageAfterSave(
      () => config.vivoApkListUrl,
      label: '任务列表页',
    );
  }

  Future<void> _openVivoPageAfterSave(
    String Function() urlOf, {
    required String label,
  }) async {
    if (busy.value) return;
    await saveSettings(toast: false);
    if (!config.hasVivoLogin) {
      SmartDialog.showToast('请先配置 vivo 账号密码');
      return;
    }
    final url = urlOf().trim();
    busy.value = true;
    _setStatus('正在自动登录 vivo…');
    try {
      final result = await VivoSession.openForLogin(
        url: url,
        config: config,
      );
      if (result.needCaptcha) {
        _setStatus(result.message, logLevel: PrivacyLogLevel.warn);
        SmartDialog.showToast('请在窗口完成验证码，完成后会停留在浏览器');
      } else if (result.ok) {
        _setStatus(result.message);
        SmartDialog.showToast('已登录并打开$label');
      } else {
        _setStatus(result.message, logLevel: PrivacyLogLevel.error);
        appendLog('打开$label失败\n${result.message}', level: PrivacyLogLevel.error);
        SmartDialog.showToast(result.message);
        await showCopyableErrorDialog(
          title: '打开$label失败',
          error: result.message,
          context: url,
        );
      }
    } catch (e, st) {
      _setStatus('打开失败: $e', logLevel: PrivacyLogLevel.error);
      appendLog('打开$label失败\n$e\n$st', level: PrivacyLogLevel.error);
      SmartDialog.showToast('打开失败: $e');
      await showCopyableErrorDialog(
        title: '打开$label失败',
        error: e,
        stackTrace: st,
        context: url,
      );
    } finally {
      busy.value = false;
    }
  }

  void appendLog(
    String message, {
    PrivacyLogLevel level = PrivacyLogLevel.info,
    bool coalesce = false,
  }) {
    if (isClosed) return;
    final trimmed = message.trim();
    if (trimmed.isEmpty) return;

    void write() {
      if (isClosed) return;
      if (coalesce &&
          logs.isNotEmpty &&
          logs.first.level == level &&
          logs.first.message == trimmed) {
        return;
      }
      // 进度类 info：同一秒内同级别只保留最新一条，避免刷屏
      if (level == PrivacyLogLevel.info && coalesce && logs.isNotEmpty) {
        final first = logs.first;
        final sameSecond = first.at.difference(DateTime.now()).abs() <
            const Duration(seconds: 1);
        if (sameSecond && first.level == PrivacyLogLevel.info) {
          logs[0] = PrivacyDetectLogEntry(
            at: DateTime.now(),
            level: level,
            message: trimmed,
          );
          logs.refresh();
          return;
        }
      }
      logs.insert(
        0,
        PrivacyDetectLogEntry(
          at: DateTime.now(),
          level: level,
          message: trimmed,
        ),
      );
      if (logs.length > _kMaxLogs) {
        logs.removeRange(_kMaxLogs, logs.length);
      }
    }

    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.idle ||
        phase == SchedulerPhase.postFrameCallbacks) {
      write();
    } else {
      SchedulerBinding.instance.addPostFrameCallback((_) => write());
    }
  }

  void clearLogs() {
    logs.clear();
    SmartDialog.showToast('已清空日志');
  }

  Future<void> copyAllLogs() async {
    if (logs.isEmpty) {
      SmartDialog.showToast('暂无日志');
      return;
    }
    final text = logs.map((e) => e.plainText).join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    SmartDialog.showToast('已复制 ${logs.length} 条日志');
  }

  Future<void> copyLog(PrivacyDetectLogEntry entry) async {
    await Clipboard.setData(ClipboardData(text: entry.plainText));
    SmartDialog.showToast('已复制');
  }

  void _setStatus(
    String message, {
    bool throttle = false,
    PrivacyLogLevel logLevel = PrivacyLogLevel.info,
    bool log = true,
  }) {
    if (isClosed) return;
    if (throttle) {
      final now = DateTime.now();
      final last = _lastStatusAt;
      if (last != null &&
          now.difference(last) < const Duration(milliseconds: 120)) {
        _pendingStatus = message;
        _scheduleStatusFlush();
        return;
      }
      _lastStatusAt = now;
    }
    _pendingStatus = null;
    _applyStatus(message, logLevel: logLevel, log: log, coalesce: throttle);
  }

  void _scheduleStatusFlush() {
    if (_statusFrameScheduled) return;
    _statusFrameScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _statusFrameScheduled = false;
      final pending = _pendingStatus;
      if (pending == null || isClosed) return;
      _pendingStatus = null;
      _lastStatusAt = DateTime.now();
      _applyStatus(pending, coalesce: true);
    });
  }

  void _applyStatus(
    String message, {
    PrivacyLogLevel logLevel = PrivacyLogLevel.info,
    bool log = true,
    bool coalesce = false,
  }) {
    void apply() {
      if (isClosed) return;
      statusText.value = message;
      if (!log) return;
      if (logLevel == PrivacyLogLevel.info) {
        final now = DateTime.now();
        final last = _lastInfoLogAt;
        // 普通进度：至少间隔 800ms 再记一条，错误/警告不受限
        if (coalesce &&
            last != null &&
            now.difference(last) < const Duration(milliseconds: 800)) {
          if (logs.isNotEmpty && logs.first.level == PrivacyLogLevel.info) {
            logs[0] = PrivacyDetectLogEntry(
              at: now,
              level: PrivacyLogLevel.info,
              message: message.trim(),
            );
            logs.refresh();
          }
          return;
        }
        _lastInfoLogAt = now;
      }
      appendLog(message, level: logLevel, coalesce: coalesce);
    }

    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.idle ||
        phase == SchedulerPhase.postFrameCallbacks) {
      apply();
      return;
    }
    _pendingStatus = message;
    _scheduleStatusFlush();
  }

  Future<void> _showDetectFailure({
    required String title,
    required String message,
    required ZealotRelease release,
    String raw = '',
  }) async {
    final detail = StringBuffer()
      ..writeln('版本: ${release.releaseVersion}')
      ..writeln('Build: ${release.buildVersion}')
      ..writeln()
      ..writeln(message);
    if (raw.trim().isNotEmpty) {
      detail
        ..writeln()
        ..writeln('--- raw ---')
        ..writeln(raw.trim());
    }
    final text = detail.toString();
    appendLog('$title\n$text', level: PrivacyLogLevel.error);
    await showCopyableErrorDialog(
      title: title,
      error: text,
      context: '安卓隐私检测',
    );
  }

  Future<void> showCurrentDetail() async {
    final task = currentTask.value;
    final msg = task?.message.trim() ?? '';
    if (task == null || msg.isEmpty) {
      SmartDialog.showToast('暂无详情');
      return;
    }
    await showCopyableErrorDialog(
      title: '检测详情 · ${task.status.label}',
      error: msg,
      context:
          '版本: ${task.releaseVersion}\nBuild: ${task.buildVersion}',
    );
  }

  Future<void> refreshCurrentReport({
    bool silent = false,
    bool fromEnter = false,
  }) async {
    if (!silent && busy.value) return;
    final existing = currentTask.value;
    // 进页查询：不带本地期望版本；提交后静默刷新仍用本地期望版本做对比
    final releaseVersion = fromEnter
        ? ''
        : (existing?.releaseVersion ??
            latestRelease.value?.releaseVersion ??
            '');
    final buildVersion = fromEnter
        ? ''
        : (existing?.buildVersion ?? latestRelease.value?.buildVersion ?? '');

    if (!silent) busy.value = true;
    if (!fromEnter) _setStatus('查询任务列表…');
    try {
      final result = await _apkList.fetchLatest();
      final wasInFlight = !fromEnter &&
          existing != null &&
          (existing.status == PrivacyDetectStatus.running ||
              existing.status == PrivacyDetectStatus.submitting);
      final closedOrAuthGap = result.status == PrivacyDetectStatus.needLogin &&
          (result.message.contains('窗口已关闭') ||
              result.message.contains('验证码') ||
              result.message.contains('未登录'));
      final preserveSubmitted = wasInFlight && closedOrAuthGap;

      if (!preserveSubmitted) {
        // 手动刷新 / 进页：界面跟随任务列表最新一条
        // 提交后静默刷新：若列表最新仍是别的版本，保持「检测中」
        final pageV = result.releaseVersion.trim();
        final pageB = result.buildVersion.trim();
        final expectV = releaseVersion.trim();
        final expectB = buildVersion.trim();
        final hasExpect = expectV.isNotEmpty || expectB.isNotEmpty;
        final hasPage = pageV.isNotEmpty || pageB.isNotEmpty;
        final matched = !hasExpect ||
            !hasPage ||
            (expectV.isNotEmpty &&
                pageV.isNotEmpty &&
                expectV.replaceFirst(RegExp(r'^[vV]'), '') ==
                    pageV.replaceFirst(RegExp(r'^[vV]'), '')) ||
            (expectB.isNotEmpty && pageB.isNotEmpty && expectB == pageB);
        final mismatch = hasExpect && hasPage && !matched;

        if (silent && !fromEnter && mismatch && wasInFlight) {
          final pageLabel = [
            if (pageV.isNotEmpty) pageV,
            if (pageB.isNotEmpty) '($pageB)',
          ].join(' ');
          final waiting = PrivacyDetectTask(
            releaseKey: _kCurrentSlotKey,
            releaseVersion: releaseVersion,
            buildVersion: buildVersion,
            status: PrivacyDetectStatus.running,
            message: pageLabel.isEmpty
                ? '已提交，等待本次版本出现在任务列表'
                : '已提交；列表最新仍是 $pageLabel，等待本次 $releaseVersion 出结果',
            apkPath: existing.apkPath,
            submittedAt: existing.submittedAt,
          );
          await _persistCurrent(waiting);
          _setStatus(waiting.message);
        } else {
          final adoptV = pageV.isNotEmpty ? pageV : releaseVersion;
          final adoptB = pageB.isNotEmpty ? pageB : buildVersion;
          final synced = PrivacyDetectTask(
            releaseKey: _kCurrentSlotKey,
            releaseVersion: adoptV,
            buildVersion: adoptB,
            status: result.status,
            message: result.message,
            apkPath: fromEnter ? '' : (existing?.apkPath ?? ''),
            submittedAt: fromEnter ? null : existing?.submittedAt,
          );
          await _persistCurrent(synced);
          final level = result.status == PrivacyDetectStatus.error ||
                  result.status == PrivacyDetectStatus.failed
              ? PrivacyLogLevel.error
              : result.status == PrivacyDetectStatus.needLogin
                  ? PrivacyLogLevel.warn
                  : PrivacyLogLevel.info;
          _setStatus(result.message, logLevel: level);
        }
      } else {
        _setStatus(
          existing.message.isNotEmpty ? existing.message : result.message,
          logLevel: PrivacyLogLevel.warn,
        );
      }
      if (!silent) SmartDialog.showToast(statusText.value);
    } catch (e, st) {
      _setStatus('查任务列表失败: $e', logLevel: PrivacyLogLevel.error);
      appendLog(
        '查询任务列表失败\n版本: $releaseVersion ($buildVersion)\n'
        '列表: ${config.vivoApkListUrl}\n$e\n$st',
        level: PrivacyLogLevel.error,
      );
      if (fromEnter) {
        currentTask.value = PrivacyDetectTask(
          releaseKey: _kCurrentSlotKey,
          releaseVersion: '',
          buildVersion: '',
          status: PrivacyDetectStatus.error,
          message: '进页查询失败: $e',
        );
      }
      // 静默刷新也弹窗，否则错误一闪而过无法复制
      SmartDialog.showToast('查任务列表失败');
      await showCopyableErrorDialog(
        title: '查询任务列表失败',
        error: e,
        stackTrace: st,
        context: '版本: $releaseVersion ($buildVersion)\n'
            '列表: ${config.vivoApkListUrl}',
      );
    } finally {
      if (!silent) busy.value = false;
    }
  }

  Future<void> _persistCurrent(PrivacyDetectTask task) async {
    // 统一写入当前槽位，便于界面只读一条
    final slot = PrivacyDetectTask(
      releaseKey: _kCurrentSlotKey,
      releaseVersion: task.releaseVersion,
      buildVersion: task.buildVersion,
      status: task.status,
      message: task.message,
      apkPath: task.apkPath,
      submittedAt: task.submittedAt,
      updatedAt: DateTime.now(),
    );
    await taskStore.upsert(slot);
    void apply() {
      if (isClosed) return;
      currentTask.value = slot;
    }

    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.idle ||
        phase == SchedulerPhase.postFrameCallbacks) {
      apply();
    } else {
      SchedulerBinding.instance.addPostFrameCallback((_) => apply());
    }
  }

  Future<String?> _resolveUsableApkPath(ZealotRelease release) async {
    final fromTask = currentTask.value?.apkPath.trim() ?? '';
    if (fromTask.isNotEmpty &&
        currentTask.value?.releaseVersion == release.releaseVersion &&
        currentTask.value?.buildVersion == release.buildVersion &&
        ZealotClient.isLikelyApkFile(File(fromTask))) {
      return fromTask;
    }
    return _zealot.findCachedApk(release);
  }

  Future<String?> _pickLocalApk() async {
    final file = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(
          label: 'APK',
          extensions: ['apk'],
        ),
      ],
    );
    if (file == null) return null;
    final path = file.path;
    if (!ZealotClient.isLikelyApkFile(File(path))) {
      SmartDialog.showToast('所选文件不是有效 APK');
      return null;
    }
    return path;
  }
}
