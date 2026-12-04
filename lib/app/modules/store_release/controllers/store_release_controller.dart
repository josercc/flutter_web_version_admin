import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_web_version_admin/app/commons/auth_session.dart';
import 'package:flutter_web_version_admin/app/commons/store_release/apkgo_cli.dart';
import 'package:flutter_web_version_admin/app/commons/store_release/apkgo_config_writer.dart';
import 'package:flutter_web_version_admin/app/commons/store_release/apkgo_installer.dart';
import 'package:flutter_web_version_admin/app/commons/store_release/asc_api.dart';
import 'package:flutter_web_version_admin/app/commons/store_release/feishu_notifier.dart';
import 'package:flutter_web_version_admin/app/commons/store_release/store_audit_models.dart';
import 'package:flutter_web_version_admin/app/commons/store_release/store_audit_service.dart';
import 'package:flutter_web_version_admin/app/commons/store_release/store_channel.dart';
import 'package:flutter_web_version_admin/app/commons/store_release/store_cred_field.dart';
import 'package:flutter_web_version_admin/app/commons/store_release/store_op_log.dart';
import 'package:flutter_web_version_admin/app/commons/store_release/store_release_config_store.dart';
import 'package:flutter_web_version_admin/app/commons/store_release/store_status_scraper.dart';
import 'package:flutter_web_version_admin/app/commons/store_release/store_submit_service.dart';
import 'package:flutter_web_version_admin/app/routes/app_pages.dart';
import 'package:get/get.dart';

class StoreReleaseController extends GetxController {
  final config = StoreReleaseConfigStore.instance;
  final _audit = StoreAuditService();
  final _submit = StoreSubmitService();
  final _feishu = FeishuNotifier();

  final versionController = TextEditingController();
  final buildController = TextEditingController();
  final updateDescController = TextEditingController();
  final feishuController = TextEditingController();
  final watchVersionController = TextEditingController();
  final localApkDirController = TextEditingController();
  final apkgoBinController = TextEditingController(text: 'apkgo');
  final ascKeyIdController = TextEditingController();
  final ascIssuerIdController = TextEditingController();
  final ascKeyPathController = TextEditingController();
  final ascAppIdController = TextEditingController();
  final packageNameController = TextEditingController();
  final jenkinsJobController = TextEditingController();
  final jenkinsRootController = TextEditingController();
  final jenkinsUserController = TextEditingController();
  final jenkinsPasswordController = TextEditingController();
  final iosWhatsNewController = TextEditingController();
  final iosVersionInputController = TextEditingController();

  /// 审核查询页勾选，与 [androidSelectedIds] 独立。
  final auditSelectedIds = <String>{}.obs;

  /// 安卓提审页勾选，与 [auditSelectedIds] 独立。
  final androidSelectedIds = <String>{}.obs;
  final auditResults = <StoreAuditResult>[].obs;
  final submitResults = <StoreSubmitResult>[].obs;
  final busy = false.obs;
  final statusText = ''.obs;
  /// 下载进度 0~1；null 表示忙碌但未知总大小（不定进度条）。
  final downloadProgress = Rxn<double>();
  /// 一键下载 / 提审过程日志（按平台可筛选）。
  final opLogs = <StoreOpLog>[].obs;
  /// 空字符串 = 全部；否则按 channelId 过滤（含全局日志）。
  final opLogFilterChannelId = ''.obs;
  final isAdmin = false.obs;
  final apkPaths = <String, String>{}.obs;
  final iosBuilds = <Map<String, dynamic>>[].obs;
  final iosVersions = <Map<String, dynamic>>[].obs;
  final selectedIosBuildId = ''.obs;
  /// 当前选定的提审版本号（如 3.5.100）；ASC 上已有则可对应 version id。
  final iosTargetVersion = ''.obs;
  final selectedIosVersionId = ''.obs;
  final dryRun = true.obs;

  /// 安卓提审进行中时可点「取消上传」。
  final canCancelAndroidUpload = false.obs;
  ApkgoCancelToken? _androidUploadCancel;

  /// 是否启用 apkgo `--release-time` 定时发布。
  final scheduleRelease = false.obs;

  /// 用户选中的「东八区墙钟时间」（只取年月日时分，格式化为 `…+08:00`）。
  final scheduledReleaseCst = Rxn<DateTime>();

  /// 设置页当前选中的平台（channelId）。
  final settingsPlatformId = 'huawei'.obs;

  /// 设置页当前平台的凭证输入框：fieldKey → controller。
  final Map<String, TextEditingController> credControllers = {};

  /// 每个提审版本展示的最近 TestFlight 条数。
  static const iosRecentTfLimit = 8;

  /// Tab 索引：0 审核查询 / 1 安卓提审 / 2 iOS 提审 / 3 设置
  static const tabAudit = 0;
  static const tabAndroid = 1;
  static const tabIos = 2;
  static const tabSettings = 3;

  bool get _ascConfigured {
    final keyId = ascKeyIdController.text.trim().isNotEmpty
        ? ascKeyIdController.text.trim()
        : config.ascKeyId.trim();
    final issuer = ascIssuerIdController.text.trim().isNotEmpty
        ? ascIssuerIdController.text.trim()
        : config.ascIssuerId.trim();
    final path = ascKeyPathController.text.trim().isNotEmpty
        ? ascKeyPathController.text.trim()
        : config.ascPrivateKeyPath.trim();
    return keyId.isNotEmpty && issuer.isNotEmpty && path.isNotEmpty;
  }

  /// 与 [iosTargetVersion] 匹配的最近几条 TestFlight VALID 构建（按上传时间倒序）。
  List<Map<String, dynamic>> get filteredIosBuilds {
    final ver = iosTargetVersion.value.trim();
    if (ver.isEmpty) return const [];
    final matched = iosBuilds.where((b) {
      final attrs = b['attributes'] is Map
          ? Map<String, dynamic>.from(b['attributes'] as Map)
          : const <String, dynamic>{};
      return '${attrs['marketingVersion'] ?? ''}'.trim() == ver;
    }).toList();
    matched.sort((a, b) {
      final aa = a['attributes'] is Map
          ? Map<String, dynamic>.from(a['attributes'] as Map)
          : const <String, dynamic>{};
      final bb = b['attributes'] is Map
          ? Map<String, dynamic>.from(b['attributes'] as Map)
          : const <String, dynamic>{};
      final da = '${aa['uploadedDate'] ?? ''}';
      final db = '${bb['uploadedDate'] ?? ''}';
      return db.compareTo(da);
    });
    if (matched.length <= iosRecentTfLimit) return matched;
    return matched.take(iosRecentTfLimit).toList(growable: false);
  }

  /// 日志面板展示用：全局 + 当前筛选平台。
  List<StoreOpLog> get filteredOpLogs {
    final filter = opLogFilterChannelId.value;
    if (filter.isEmpty) return List<StoreOpLog>.from(opLogs);
    return opLogs
        .where((e) => e.isGlobal || e.channelId == filter)
        .toList(growable: false);
  }

  /// 日志里出现过的平台（用于筛选芯片）。
  List<StoreChannel> get opLogChannels {
    final ids = <String>{};
    for (final log in opLogs) {
      if (log.channelId.isNotEmpty) ids.add(log.channelId);
    }
    return [
      for (final id in ids)
        if (storeChannelById(id) != null) storeChannelById(id)!,
    ];
  }

  void clearOpLogs() {
    opLogs.clear();
    opLogFilterChannelId.value = '';
    submitResults.clear();
    downloadProgress.value = null;
    statusText.value = '';
  }

  void setOpLogFilter(String channelId) {
    opLogFilterChannelId.value = channelId;
  }

  void _appendOpLog(StoreOpLog log) {
    // 中间进度只驱动底部进度条，不写入日志列表（避免与进度条重复刷屏）
    final isProgressTick = log.progress != null &&
        (log.kind == StoreOpLogKind.download ||
            log.kind == StoreOpLogKind.upload);
    if (isProgressTick) {
      downloadProgress.value = log.progress;
      final incomplete = (log.progress ?? 0) < 1.0;
      // upload 的 bytes 全程都是进度 tick；download 完成态（progress==1）仍保留日志
      if (log.kind == StoreOpLogKind.upload || incomplete) {
        return;
      }
    }
    opLogs.add(log);
  }

  void _resetOpLogsForRun(String title) {
    opLogs.clear();
    opLogFilterChannelId.value = '';
    downloadProgress.value = null;
    _appendOpLog(
      StoreOpLog(kind: StoreOpLogKind.info, message: title),
    );
  }

  /// 当前有其它操作占用时拦截；给出 Toast，避免按钮「点了没反应」。
  bool _blockIfBusy([String message = '请等待当前操作完成后再试']) {
    if (!busy.value) return false;
    SmartDialog.showToast(message);
    return true;
  }

  /// 选定提审版本号；若 ASC 已有同号**可编辑** Version 则带上 id。
  /// 已上架历史版可选中看 TF，但不会写入 versionId，避免误绑已发布 Version。
  /// 选定后始终按该 marketing version 向 ASC 查询最近几条 TestFlight 构建。
  Future<void> selectIosTargetVersion(
    String version, {
    bool fetchTf = true,
  }) async {
    final ver = version.trim();
    final previousBuildId = selectedIosBuildId.value.trim();
    iosTargetVersion.value = ver;
    iosVersionInputController.text = ver;
    selectedIosVersionId.value = '';
    if (ver.isEmpty) {
      selectedIosBuildId.value = '';
      return;
    }
    for (final v in iosVersions) {
      if (iosVersionStringOf(v) != ver) continue;
      // 仅可提审状态才绑定 versionId；已发布等只用于展示/选 TF
      if (iosVersionEditable(v)) {
        selectedIosVersionId.value = '${v['id'] ?? ''}';
      }
      break;
    }
    if (fetchTf) {
      statusText.value = '拉取版本 $ver 的 TestFlight 构建…';
      final hint = await _mergeBuildsForMarketingVersion(ver);
      if (hint != null && hint.isNotEmpty) {
        statusText.value = hint;
      } else {
        statusText.value =
            '版本 $ver：最近 ${filteredIosBuilds.length} 条 TestFlight 构建';
      }
    }
    final matched = filteredIosBuilds;
    if (matched.isEmpty) {
      selectedIosBuildId.value = '';
      return;
    }
    // 尽量保留用户已选的 Build，避免拉 TF 期间点提审时选中被清空。
    final keep = matched.any((b) => '${b['id']}' == previousBuildId)
        ? previousBuildId
        : '${matched.first['id'] ?? ''}';
    selectedIosBuildId.value = keep;
  }

  /// 按 marketing version 向 ASC 精确查询最近构建，并合并进 [iosBuilds]。
  /// 若无 VALID 但有 Processing，返回提示文案。
  Future<String?> _mergeBuildsForMarketingVersion(String version) async {
    final ver = version.trim();
    if (ver.isEmpty) return null;
    try {
      // 只拉该版本最近若干条 VALID，避免全量挤占。
      final extra = await _submit.listIosBuilds(
        marketingVersion: ver,
        limit: iosRecentTfLimit,
      );
      if (extra.isEmpty) {
        // VALID 为空时再探一下其它常见状态，方便区分「真没有」还是「还在处理/失败」。
        final processing = await _submit.listIosBuilds(
          marketingVersion: ver,
          processingStates: const ['PROCESSING'],
        );
        if (processing.isNotEmpty) {
          return '版本 $ver 有 ${processing.length} 个构建仍在 Processing，等 VALID 后再刷新';
        }
        final failed = await _submit.listIosBuilds(
          marketingVersion: ver,
          processingStates: const ['FAILED', 'INVALID'],
          limit: 5,
        );
        if (failed.isNotEmpty) {
          return '版本 $ver 没有 VALID 构建，但有 ${failed.length} 个 FAILED/INVALID；'
              '请到 App Store Connect 查看处理结果';
        }
        return '版本 $ver 暂无 VALID 的 TestFlight 构建'
            '（ASC filter[preReleaseVersion.version]=$ver）。'
            '若 TF 控制台能看到，请核对 Bundle ID / ASC App ID 是否一致，'
            '以及构建 marketing version 是否恰好为 $ver';
      }
      // 确保带上 marketingVersion，避免 include 缺失时 filteredIosBuilds 全被滤掉。
      final stamped = extra.map((b) {
        final map = Map<String, dynamic>.from(b);
        final attrs = map['attributes'] is Map
            ? Map<String, dynamic>.from(map['attributes'] as Map)
            : <String, dynamic>{};
        if ('${attrs['marketingVersion'] ?? ''}'.trim().isEmpty) {
          attrs['marketingVersion'] = ver;
          map['attributes'] = attrs;
        }
        return map;
      }).toList(growable: false);
      // 先去掉同版本旧缓存，再写入最新查询结果，保证列表是「当前版本最近几条」。
      final others = iosBuilds.where((b) {
        final attrs = b['attributes'] is Map
            ? Map<String, dynamic>.from(b['attributes'] as Map)
            : const <String, dynamic>{};
        return '${attrs['marketingVersion'] ?? ''}'.trim() != ver;
      });
      final byId = <String, Map<String, dynamic>>{
        for (final b in others) '${b['id']}': b,
        for (final b in stamped) '${b['id']}': b,
      };
      iosBuilds.assignAll(byId.values.toList(growable: false));
      return null;
    } catch (e) {
      return '按版本拉取 TF 构建失败: ${AscApi.formatError(e)}';
    }
  }

  /// 确认输入框中的版本：ASC 没有则创建，有则直接选用。
  Future<void> confirmOrCreateIosVersion() async {
    if (_blockIfBusy()) return;
    final ver = iosVersionInputController.text.trim();
    if (ver.isEmpty) {
      SmartDialog.showToast('请输入版本号，如 3.5.100');
      return;
    }
    // 已在可提审列表中 → 直接选定
    for (final v in iosVersions) {
      final attrs = v['attributes'] is Map
          ? Map<String, dynamic>.from(v['attributes'] as Map)
          : const <String, dynamic>{};
      if ('${attrs['versionString'] ?? ''}'.trim() == ver) {
        await selectIosTargetVersion(ver);
        SmartDialog.showToast('已选用已有版本 $ver');
        return;
      }
    }
    busy.value = true;
    statusText.value = '创建 App Store Version $ver …';
    try {
      await saveSettings(toast: false);
      final created = await _submit.createIosVersion(ver);
      final id = '${created['id'] ?? ''}'.trim();
      final versions = await _submit.listIosVersions();
      iosVersions.assignAll(versions);
      await selectIosTargetVersion(ver);
      if (id.isNotEmpty) selectedIosVersionId.value = id;
      statusText.value = '已创建 App Store Version $ver';
      SmartDialog.showToast(statusText.value);
    } catch (e) {
      statusText.value = '创建版本失败: ${AscApi.formatError(e)}';
      SmartDialog.showToast(statusText.value);
    } finally {
      busy.value = false;
    }
  }

  String get jenkinsHint {
    final root = jenkinsRootController.text.trim().isEmpty
        ? config.jenkinsRoot.trim()
        : jenkinsRootController.text.trim();
    if (root.isEmpty) {
      return '未配置 Jenkins 根地址（请到「设置」填写，IP 常变）';
    }
    return root;
  }

  @override
  void onInit() {
    super.onInit();
    _bootstrap();
  }

  @override
  void onClose() {
    _androidUploadCancel?.cancel('页面已关闭');
    _androidUploadCancel = null;
    versionController.dispose();
    buildController.dispose();
    updateDescController.dispose();
    feishuController.dispose();
    watchVersionController.dispose();
    localApkDirController.dispose();
    apkgoBinController.dispose();
    ascKeyIdController.dispose();
    ascIssuerIdController.dispose();
    ascKeyPathController.dispose();
    ascAppIdController.dispose();
    packageNameController.dispose();
    jenkinsJobController.dispose();
    jenkinsRootController.dispose();
    jenkinsUserController.dispose();
    jenkinsPasswordController.dispose();
    iosWhatsNewController.dispose();
    iosVersionInputController.dispose();
    for (final c in credControllers.values) {
      c.dispose();
    }
    credControllers.clear();
    _submit.close();
    super.onClose();
  }

  Future<void> _bootstrap() async {
    final auth = Get.find<AuthSession>();
    isAdmin.value = auth.isAdmin.value;
    if (!auth.isAdmin.value) {
      SmartDialog.showToast('仅管理员可使用多渠道提审');
      Get.offNamed(Routes.HOME);
      return;
    }
    await config.load();
    auditSelectedIds
      ..clear()
      ..addAll(config.auditSelectedChannelIds);
    auditSelectedIds.refresh();
    androidSelectedIds
      ..clear()
      ..addAll(config.androidSelectedChannelIds);
    androidSelectedIds.refresh();
    feishuController.text = config.feishuWebhook;
    watchVersionController.text = config.watchVersion;
    versionController.text = config.watchVersion;
    localApkDirController.text = config.localApkDir;
    apkgoBinController.text = config.apkgoBin;
    ascKeyIdController.text = config.ascKeyId;
    ascIssuerIdController.text = config.ascIssuerId;
    ascKeyPathController.text = config.ascPrivateKeyPath;
    ascAppIdController.text = config.ascAppId;
    packageNameController.text = config.packageName;
    jenkinsJobController.text = config.jenkinsJobName;
    jenkinsRootController.text = config.jenkinsRoot;
    jenkinsUserController.text = config.jenkinsUser;
    jenkinsPasswordController.text = config.jenkinsPassword;

    // 设置页默认选中第一个有凭证字段的安卓渠道。
    final firstAndroid = kStoreChannels.firstWhere(
      (c) => c.isAndroid && c.apkgoStore.isNotEmpty,
      orElse: () => kStoreChannels.first,
    );
    selectSettingsPlatform(firstAndroid.id);
  }

  /// Tab 切换：进 iOS 页再刷新 ASC；安卓提审不再自动检测网页登录。
  void onMainTabChanged(int index) {
    if (index == tabIos) {
      if (_ascConfigured && iosVersions.isEmpty && !busy.value) {
        Future.microtask(refreshIosBuilds);
      }
    }
  }

  void selectSettingsPlatform(String channelId) {
    _flushCredControllersToConfig();
    // 先换好新 controller，再通知 Obx；旧的延后到下一帧 dispose，
    // 避免 TextField 仍挂着已 dispose 的 controller 报错。
    _rebuildCredControllers(channelId);
    settingsPlatformId.value = channelId;
  }

  void _rebuildCredControllers(String channelId) {
    final oldControllers = List<TextEditingController>.from(
      credControllers.values,
    );
    credControllers.clear();
    final channel = storeChannelById(channelId);
    if (channel != null) {
      final fields = settingsCredFieldsForChannel(channel);
      final saved = config.credentialsFor(channelId);
      for (final f in fields) {
        credControllers[f.key] =
            TextEditingController(text: saved[f.key] ?? '');
      }
    }
    if (oldControllers.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final c in oldControllers) {
        c.dispose();
      }
    });
  }

  void _flushCredControllersToConfig() {
    final channelId = settingsPlatformId.value;
    final channel = storeChannelById(channelId);
    if (channel == null) return;
    for (final e in credControllers.entries) {
      config.setCredential(channelId, e.key, e.value.text);
    }
  }

  StoreChannel? get currentSettingsChannel =>
      storeChannelById(settingsPlatformId.value);

  List<StoreCredField> get currentSettingsCredFields =>
      settingsCredFieldsForChannel(currentSettingsChannel);

  List<StoreCredField> get currentSettingsApiCredFields =>
      apiCredFieldsForChannel(currentSettingsChannel);

  List<StoreCredField> get currentSettingsWebLoginCredFields =>
      webLoginCredFieldsForChannel(currentSettingsChannel);

  /// 打开登录 / 控制台时带上本机预填的网页账号密码。
  ({String username, String password}) _webLoginCreds(StoreChannel channel) {
    final creds = config.credentialsFor(channel.id);
    return (
      username: webLoginUsernameOf(creds, channelId: channel.id),
      password: webLoginPasswordOf(creds),
    );
  }

  List<StoreChannel> get auditSelectedChannels => kStoreChannels
      .where((c) => auditSelectedIds.contains(c.id) && c.supportsAuditQuery)
      .toList(growable: false);

  List<StoreChannel> get androidSelectedChannels => kStoreChannels
      .where((c) => androidSelectedIds.contains(c.id) && c.isAndroid)
      .toList(growable: false);

  void toggleAuditChannel(String id, bool selected) {
    if (selected) {
      auditSelectedIds.add(id);
    } else {
      auditSelectedIds.remove(id);
    }
    auditSelectedIds.refresh();
  }

  void toggleAndroidChannel(String id, bool selected) {
    if (selected && id == 'meizu' && scheduleRelease.value) {
      SmartDialog.showToast('定时发布已开启：魅族请改用网页定时发布，已跳过勾选');
      _showMeizuScheduleUnsupportedDialog(restorable: false);
      return;
    }
    if (selected) {
      androidSelectedIds.add(id);
    } else {
      androidSelectedIds.remove(id);
    }
    androidSelectedIds.refresh();
  }

  Future<void> saveSettings({bool toast = true}) async {
    config.feishuWebhook = feishuController.text.trim();
    config.watchVersion = watchVersionController.text.trim();
    config.localApkDir = localApkDirController.text.trim();
    config.apkgoBin = apkgoBinController.text.trim().isEmpty
        ? 'apkgo'
        : apkgoBinController.text.trim();
    config.ascKeyId = ascKeyIdController.text.trim();
    config.ascIssuerId = ascIssuerIdController.text.trim();
    config.ascPrivateKeyPath = ascKeyPathController.text.trim();
    config.ascAppId = ascAppIdController.text.trim().isEmpty
        ? '6446107103'
        : ascAppIdController.text.trim();
    config.packageName = packageNameController.text.trim().isEmpty
        ? 'com.winner.metaapp'
        : packageNameController.text.trim();
    config.jenkinsJobName = jenkinsJobController.text.trim().isEmpty
        ? 'build_winner_app_binary_2.0'
        : jenkinsJobController.text.trim();
    config.jenkinsRoot = jenkinsRootController.text.trim();
    config.jenkinsUser = jenkinsUserController.text.trim();
    config.jenkinsPassword = jenkinsPasswordController.text;
    config.auditSelectedChannelIds = {...auditSelectedIds};
    config.androidSelectedChannelIds = {...androidSelectedIds};
    _flushCredControllersToConfig();
    try {
      await ApkgoConfigWriter.writeFromConfig(config);
    } catch (e) {
      if (toast) {
        SmartDialog.showToast('凭证已记入本机，但写入 apkgo.yaml 失败: $e');
      }
    }
    await config.save();
    if (toast) {
      SmartDialog.showToast('已保存本机配置（含 API 凭证与网页登录账号）');
    }
  }

  /// 识别当前 Windows / macOS / Linux 架构，下载官方二进制并写入本机路径。
  Future<void> installApkgoOneClick() async {
    if (_blockIfBusy()) return;
    busy.value = true;
    downloadProgress.value = null;
    statusText.value = '正在一键安装 apkgo（${ApkgoInstaller.describeHost()}）…';
    try {
      final result = await ApkgoInstaller().install(
        onProgress: (msg) => statusText.value = msg,
      );
      apkgoBinController.text = result.binPath;
      await saveSettings(toast: false);
      final ver = result.versionHint.isNotEmpty
          ? result.versionHint
          : result.assetName;
      statusText.value = 'apkgo 已安装：${result.binPath} · $ver';
      SmartDialog.showToast(
        '安装成功（${result.hostLabel}）。请到「设置」按平台填写 API 凭证后保存',
      );
    } catch (e) {
      statusText.value = 'apkgo 安装失败: $e';
      SmartDialog.showToast(statusText.value);
    } finally {
      busy.value = false;
      downloadProgress.value = null;
    }
  }

  Future<void> queryAndSendFeishu() async {
    if (_blockIfBusy()) return;
    busy.value = true;
    statusText.value = '正在查询各渠道审核状态…';
    auditResults.clear();
    try {
      await saveSettings(toast: false);
      final channels = auditSelectedChannels;
      if (channels.isEmpty) {
        throw StateError('请至少勾选一个可查询渠道（三星不支持审核查询）');
      }

      final results = await _audit.auditChannels(channels);
      auditResults.assignAll(results);

      final webhook = feishuController.text.trim();
      if (webhook.isNotEmpty) {
        statusText.value = '正在发送飞书…';
        try {
          await _feishu.sendAuditReport(
            webhookUrl: webhook,
            watchVersion: watchVersionController.text.trim().isEmpty
                ? versionController.text.trim()
                : watchVersionController.text.trim(),
            results: results,
          );
          statusText.value = '查询完成，已发送飞书';
          SmartDialog.showToast('已发送飞书汇总');
        } catch (e) {
          statusText.value = '查询完成（飞书通知失败: $e）';
          SmartDialog.showToast(statusText.value);
        }
      } else {
        statusText.value = '查询完成（未配置飞书 Webhook，仅本地展示）';
        SmartDialog.showToast('查询完成');
      }
    } catch (e) {
      statusText.value = '失败: $e';
      SmartDialog.showToast('查询失败: $e');
    } finally {
      busy.value = false;
    }
  }

  /// 打开登录前确认/补全网页账号密码（设置里藏得深，这里直接填）。
  ///
  /// 返回 `null` 表示取消；`autofill: false` 表示只开浏览器不填表。
  Future<({String username, String password, bool autofill})?>
      _promptWebLoginCreds(
    StoreChannel channel, {
    String title = '网页登录账号',
  }) async {
    final saved = _webLoginCreds(channel);
    final userCtrl = TextEditingController(text: saved.username);
    final passCtrl = TextEditingController(text: saved.password);
    var remember = true;
    var obscure = true;

    // fill = 自动填充；skip = 不填直接开；null/其它 = 取消
    final action = await Get.dialog<String>(
      StatefulBuilder(
        builder: (context, setState) {
          final theme = Theme.of(context);
          return AlertDialog(
            title: Text('$title · ${channel.name}'),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '打开浏览器时会自动填入登录表单。'
                    '账号密码可在此直接改，不必再钻进设置页。',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: userCtrl,
                    autofocus: saved.username.isEmpty,
                    decoration: const InputDecoration(
                      labelText: '网页登录账号',
                      hintText: '手机号 / 邮箱 / QQ / 账号',
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => FocusScope.of(context).nextFocus(),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: passCtrl,
                    obscureText: obscure,
                    decoration: InputDecoration(
                      labelText: '网页登录密码',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        tooltip: obscure ? '显示密码' : '隐藏密码',
                        onPressed: () => setState(() => obscure = !obscure),
                        icon: Icon(
                          obscure ? Icons.visibility : Icons.visibility_off,
                        ),
                      ),
                    ),
                    onSubmitted: (_) => Get.back(result: 'fill'),
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: remember,
                    onChanged: (v) => setState(() => remember = v ?? true),
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text('记住到本机（下次打开自动带出）'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Get.back(result: 'cancel'),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () => Get.back(result: 'skip'),
                child: const Text('不填，直接打开'),
              ),
              FilledButton(
                onPressed: () => Get.back(result: 'fill'),
                child: const Text('打开并自动填充'),
              ),
            ],
          );
        },
      ),
      barrierDismissible: true,
    );

    final username = userCtrl.text.trim();
    final password = passCtrl.text;
    userCtrl.dispose();
    passCtrl.dispose();

    if (action == null || action == 'cancel') return null;
    if (action == 'skip') {
      return (username: '', password: '', autofill: false);
    }

    if (remember) {
      config.setCredential(channel.id, kWebUsernameKey, username);
      config.setCredential(channel.id, kWebPasswordKey, password);
      // 若设置页正打开同一平台，同步输入框。
      if (settingsPlatformId.value == channel.id) {
        credControllers[kWebUsernameKey]?.text = username;
        credControllers[kWebPasswordKey]?.text = password;
      }
      await config.save();
    }

    return (username: username, password: password, autofill: true);
  }

  Future<void> openChannelLogin(StoreChannel channel) async {
    try {
      final web = await _promptWebLoginCreds(channel);
      if (web == null) return;
      final willFill = web.autofill &&
          web.username.isNotEmpty &&
          web.password.isNotEmpty;
      SmartDialog.showToast(
        willFill ? '已打开，正在自动填入账号密码…' : '已打开登录页，请手动输入',
      );
      await StoreStatusScraper.openForLogin(
        channel,
        webUsername: willFill ? web.username : '',
        webPassword: willFill ? web.password : '',
      );
    } catch (e) {
      SmartDialog.showToast('打开失败: $e');
    }
  }

  /// 打开单个渠道控制台（statusUrl 优先），便于人工点「撤销审核」。
  Future<void> openChannelConsole(StoreChannel channel) async {
    try {
      final saved = _webLoginCreds(channel);
      late final String username;
      late final String password;
      if (saved.username.isNotEmpty && saved.password.isNotEmpty) {
        username = saved.username;
        password = saved.password;
      } else {
        // 控制台若未登录也需要账号：没有存则弹窗补一次。
        final web = await _promptWebLoginCreds(
          channel,
          title: '控制台登录账号',
        );
        if (web == null) return;
        final willFill = web.autofill &&
            web.username.isNotEmpty &&
            web.password.isNotEmpty;
        username = willFill ? web.username : '';
        password = willFill ? web.password : '';
      }
      await StoreStatusScraper.openForLogin(
        channel,
        windowTitle: '${channel.name} · 控制台撤销审核',
        webUsername: username,
        webPassword: password,
      );
    } catch (e) {
      SmartDialog.showToast('打开控制台失败: $e');
    }
  }

  /// 按勾选渠道依次打开控制台（间隔错开，避免同时弹太多窗）。
  Future<void> openConsolesForSelected({bool androidOnly = false}) async {
    final channels = androidOnly
        ? androidSelectedChannels
        : auditSelectedChannels;
    if (channels.isEmpty) {
      SmartDialog.showToast(
        androidOnly ? '请至少勾选一个安卓渠道' : '请至少勾选一个渠道',
      );
      return;
    }
    SmartDialog.showToast('将打开 ${channels.length} 个渠道控制台，请在后台点撤销审核');
    for (var i = 0; i < channels.length; i++) {
      try {
        await openChannelConsole(channels[i]);
      } catch (e) {
        SmartDialog.showToast('${channels[i].name} 打开失败: $e');
      }
      if (i < channels.length - 1) {
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
    }
  }

  Future<void> openConsolesForSelectedAndroid() =>
      openConsolesForSelected(androidOnly: true);

  StoreChannel? channelForAuditResult(StoreAuditResult result) {
    return storeChannelById(result.channelId);
  }

  Future<void> downloadFromJenkins() async {
    if (_blockIfBusy()) return;
    final version = versionController.text.trim();
    final build = buildController.text.trim();
    if (version.isEmpty || build.isEmpty) {
      SmartDialog.showToast('请填写版本号与 build 号');
      return;
    }
    busy.value = true;
    _resetOpLogsForRun('从 Jenkins 下载 APK · $version ($build)');
    statusText.value = '准备从 Jenkins 下载…';
    try {
      await saveSettings(toast: false);
      final androidChannels = androidSelectedChannels;
      if (androidChannels.isEmpty) {
        throw StateError('请勾选至少一个安卓渠道');
      }
      final paths = await _submit.downloadAndroidApks(
        version: version,
        build: build,
        channels: androidChannels,
        onProgress: _onDownloadProgress,
        onLog: _appendOpLog,
      );
      apkPaths
        ..clear()
        ..addAll(paths);
      apkPaths.refresh();
      downloadProgress.value = 1;
      statusText.value = '下载完成 ${paths.length} 个包';
      SmartDialog.showToast(statusText.value);
    } catch (e) {
      _appendOpLog(
        StoreOpLog(
          kind: StoreOpLogKind.error,
          message: '下载失败：$e',
          success: false,
        ),
      );
      statusText.value = '下载失败: $e';
      SmartDialog.showToast(statusText.value);
    } finally {
      busy.value = false;
      downloadProgress.value = null;
    }
  }

  void _onDownloadProgress(String message) {
    statusText.value = message;
    // 从「xx%」解析确定进度；无百分比则保持不定进度条。
    final match = RegExp(r'(\d+(?:\.\d+)?)%').firstMatch(message);
    if (match != null) {
      final pct = double.tryParse(match.group(1)!);
      if (pct != null) {
        downloadProgress.value = (pct / 100).clamp(0.0, 1.0);
        return;
      }
    }
    downloadProgress.value = null;
  }

  Future<void> loadLocalApks() async {
    if (_blockIfBusy()) return;
    final version = versionController.text.trim();
    final build = buildController.text.trim();
    if (version.isEmpty || build.isEmpty) {
      SmartDialog.showToast('请填写版本号与 build 号');
      return;
    }
    busy.value = true;
    _resetOpLogsForRun('匹配本地 APK · $version ($build)');
    try {
      await saveSettings(toast: false);
      final androidChannels = androidSelectedChannels;
      if (androidChannels.isEmpty) {
        throw StateError('请勾选至少一个安卓渠道');
      }
      final paths = await _submit.resolveLocalApks(
        version: version,
        build: build,
        channels: androidChannels,
        directory: localApkDirController.text.trim(),
        onLog: _appendOpLog,
      );
      apkPaths
        ..clear()
        ..addAll(paths);
      apkPaths.refresh();
      statusText.value = '已匹配本地 ${paths.length} 个包';
      SmartDialog.showToast(statusText.value);
    } catch (e) {
      _appendOpLog(
        StoreOpLog(
          kind: StoreOpLogKind.error,
          message: '本地匹配失败：$e',
          success: false,
        ),
      );
      statusText.value = '本地匹配失败: $e';
      SmartDialog.showToast(statusText.value);
    } finally {
      busy.value = false;
    }
  }

  /// 将东八区墙钟时间格式化为 apkgo 所需的 RFC3339（固定 `+08:00`）。
  static String formatCstToRfc3339(DateTime cstWallClock) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${cstWallClock.year}-'
        '${two(cstWallClock.month)}-'
        '${two(cstWallClock.day)}T'
        '${two(cstWallClock.hour)}:'
        '${two(cstWallClock.minute)}:'
        '${two(cstWallClock.second)}+08:00';
  }

  /// 界面展示用：`2026-06-20 10:00（东八区）`。
  String? get scheduledReleaseCstLabel {
    final t = scheduledReleaseCst.value;
    if (t == null) return null;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}（东八区）';
  }

  String? get releaseTimeRfc3339 {
    if (!scheduleRelease.value) return null;
    final t = scheduledReleaseCst.value;
    if (t == null) return null;
    return formatCstToRfc3339(t);
  }

  bool get _meizuSelected => androidSelectedIds.contains('meizu');

  void _unselectMeizu() {
    if (!androidSelectedIds.remove('meizu')) return;
    androidSelectedIds.refresh();
  }

  /// 开启定时发布：勾选了魅族则自动取消勾选并提示改走网页，再选东八区时间。
  /// 关闭定时时魅族仍可一键 API 发布。
  Future<bool> enableScheduledRelease(BuildContext context) async {
    final hadMeizu = _meizuSelected;
    if (hadMeizu) {
      _unselectMeizu();
      final proceed = await _showMeizuScheduleUnsupportedDialog();
      if (!proceed) {
        androidSelectedIds.add('meizu');
        androidSelectedIds.refresh();
        return false;
      }
    }
    if (scheduledReleaseCst.value != null) {
      scheduleRelease.value = true;
      return true;
    }
    if (!context.mounted) return false;
    return pickScheduledReleaseTime(context);
  }

  /// 说明魅族需网页定时发布；[restorable] 为 true 时「取消」可恢复勾选。
  Future<bool> _showMeizuScheduleUnsupportedDialog({
    bool restorable = true,
  }) async {
    const tag = 'meizu_schedule_unsupported_dialog';
    final meizu = storeChannelById('meizu');
    final result = await SmartDialog.show<bool>(
      tag: tag,
      clickMaskDismiss: false,
      backType: SmartBackType.normal,
      builder: (_) {
        return AlertDialog(
          title: const Text('魅族请改用网页定时发布'),
          content: Text(
            restorable
                ? '定时发布已自动取消勾选「魅族」。\n\n'
                    '魅族开放 API 不支持定时上架，请打开网页自行设置定时；'
                    '其他已勾选渠道仍可继续一键定时发布。\n\n'
                    '关闭定时后，魅族可再勾选并一键 API 发布。'
                : '定时发布开启期间不能勾选魅族。\n\n'
                    '请打开魅族网页自行定时发布；'
                    '关闭定时后，魅族可再勾选并一键 API 发布。',
          ),
          actions: [
            if (restorable)
              TextButton(
                onPressed: () => SmartDialog.dismiss(tag: tag, result: false),
                child: const Text('取消'),
              ),
            if (meizu != null)
              TextButton(
                onPressed: () async {
                  await openChannelConsole(meizu);
                },
                child: const Text('打开魅族网页'),
              ),
            ElevatedButton(
              onPressed: () => SmartDialog.dismiss(tag: tag, result: true),
              child: Text(restorable ? '知道了，继续' : '知道了'),
            ),
          ],
        );
      },
    );
    return result == true;
  }

  /// 返回是否已选定时间。
  Future<bool> pickScheduledReleaseTime(BuildContext context) async {
    final now = DateTime.now();
    final initial = scheduledReleaseCst.value ??
        now.add(const Duration(hours: 1));
    final date = await showDatePicker(
      context: context,
      initialDate: DateTime(initial.year, initial.month, initial.day),
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 2),
      helpText: '选择定时上架日期（东八区）',
    );
    if (date == null || !context.mounted) return false;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: initial.hour, minute: initial.minute),
      helpText: '选择定时上架时间（东八区）',
    );
    if (time == null) return false;
    scheduledReleaseCst.value = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    scheduleRelease.value = true;
    return true;
  }

  void clearScheduledRelease() {
    scheduleRelease.value = false;
    scheduledReleaseCst.value = null;
  }

  /// 用户点击取消：杀掉当前 apkgo 上传进程，后续渠道不再开始。
  void cancelAndroidUpload() {
    final token = _androidUploadCancel;
    if (token == null || token.isCancelled) return;
    statusText.value = '正在取消上传…';
    token.cancel();
    SmartDialog.showToast('正在取消上传…');
  }

  /// 真上传前确认；dry-run 不弹。
  Future<bool> _confirmRealAndroidUpload({
    required List<StoreChannel> channels,
    required String version,
    required String build,
  }) async {
    const tag = 'android_real_upload_confirm';
    final names = channels.map((c) => c.name).join('、');
    final schedule = scheduledReleaseCstLabel;
    final result = await SmartDialog.show<bool>(
      tag: tag,
      clickMaskDismiss: false,
      backType: SmartBackType.normal,
      builder: (_) {
        return AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.orange),
              SizedBox(width: 8),
              Expanded(child: Text('确认真实提审？')),
            ],
          ),
          content: SelectableText(
            [
              '即将真实提交到应用商店（非 dry-run）。',
              if (version.isNotEmpty || build.isNotEmpty)
                '版本：${version.isEmpty ? '-' : version}'
                    '${build.isEmpty ? '' : ' ($build)'}',
              '渠道（${channels.length}）：$names',
              if (schedule != null) '定时上架：$schedule',
              '',
              '请确认 APK 与更新说明无误后再继续。',
            ].join('\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => SmartDialog.dismiss(tag: tag, result: false),
              child: const Text('取消'),
            ),
            ElevatedButton(
              onPressed: () => SmartDialog.dismiss(tag: tag, result: true),
              child: const Text('确认上传'),
            ),
          ],
        );
      },
    );
    return result == true;
  }

  Future<void> submitAndroid() async {
    if (_blockIfBusy()) return;
    if (apkPaths.isEmpty) {
      SmartDialog.showToast('请先下载或匹配 APK');
      return;
    }
    if (scheduleRelease.value && scheduledReleaseCst.value == null) {
      SmartDialog.showToast('已开启定时发布，请先选择东八区上架时间');
      return;
    }
    final androidChannels = androidSelectedChannels;
    if (androidChannels.isEmpty) {
      SmartDialog.showToast('请勾选至少一个安卓渠道');
      return;
    }
    final ver = versionController.text.trim();
    final build = buildController.text.trim();
    if (!dryRun.value) {
      final ok = await _confirmRealAndroidUpload(
        channels: androidChannels,
        version: ver,
        build: build,
      );
      if (!ok) return;
    }

    final cancelToken = ApkgoCancelToken();
    _androidUploadCancel = cancelToken;
    canCancelAndroidUpload.value = true;
    busy.value = true;
    submitResults.clear();
    _resetOpLogsForRun(
      '一键提审安卓${dryRun.value ? ' · dry-run' : ''}'
      '${ver.isEmpty ? '' : ' · $ver'}'
      '${build.isEmpty ? '' : ' ($build)'}',
    );
    try {
      await saveSettings(toast: false);
      statusText.value = '开始提审 ${androidChannels.length} 个渠道…';
      final results = await _submit.submitAndroid(
        channels: androidChannels,
        apkByChannelId: Map<String, String>.from(apkPaths),
        updateDesc: updateDescController.text.trim(),
        releaseTime: releaseTimeRfc3339 ?? '',
        dryRun: dryRun.value,
        cancelToken: cancelToken,
        onProgress: _onDownloadProgress,
        onLog: _appendOpLog,
      );
      submitResults.assignAll(results);
      final okCount = results.where((e) => e.success).length;
      statusText.value = cancelToken.isCancelled
          ? '提审已取消：成功 $okCount/${results.length}'
          : '提审结束：成功 $okCount/${results.length}';

      final webhook = feishuController.text.trim();
      if (webhook.isNotEmpty && !cancelToken.isCancelled) {
        try {
          final body = results
              .map((e) =>
                  '- **${e.channelName}**：${e.success ? '成功' : '失败'} · ${e.message}')
              .join('\n');
          await _feishu.sendText(
            webhookUrl: webhook,
            title: dryRun.value ? '安卓提审 dry-run' : '安卓提审结果',
            body: body,
          );
        } catch (e) {
          _appendOpLog(
            StoreOpLog(
              kind: StoreOpLogKind.error,
              message: '飞书通知失败：$e',
              success: false,
            ),
          );
          statusText.value = '${statusText.value}（飞书通知失败: $e）';
        }
      }
      SmartDialog.showToast(statusText.value);
    } catch (e) {
      _appendOpLog(
        StoreOpLog(
          kind: StoreOpLogKind.error,
          message: '提审失败：$e',
          success: false,
        ),
      );
      statusText.value = '提审失败: $e';
      SmartDialog.showToast(statusText.value);
    } finally {
      _androidUploadCancel = null;
      canCancelAndroidUpload.value = false;
      busy.value = false;
      downloadProgress.value = null;
    }
  }

  /// 拉取 ASC 已创建版本（含历史已上架）；选定后再查对应 TestFlight。
  Future<void> refreshIosBuilds() async {
    if (_blockIfBusy()) return;
    if (!_ascConfigured) {
      statusText.value = '请先在「设置」填写 ASC Key / Issuer / .p8 路径';
      SmartDialog.showToast(statusText.value);
      return;
    }
    busy.value = true;
    statusText.value = '拉取 ASC 版本列表…';
    String fallbackKeep = '';
    var versionCount = 0;
    try {
      await saveSettings(toast: false);
      // 下拉要看历史已发布，故拉全量；排序仍是可提审优先。
      final versions = await _submit.listIosVersions(editableOnly: false);
      iosVersions.assignAll(versions);
      versionCount = versions.length;
      // 版本列表变了，先清空构建缓存；选中版本后再按需拉 TF。
      iosBuilds.clear();

      // 优先保留当前选择；否则取 ASC 最新可提审版本（列表已按可提审优先排）。
      final current = iosTargetVersion.value.trim();
      if (current.isNotEmpty) {
        fallbackKeep = current;
      } else {
        for (final v in versions) {
          if (!iosVersionEditable(v)) continue;
          fallbackKeep = iosVersionStringOf(v);
          if (fallbackKeep.isNotEmpty) break;
        }
        if (fallbackKeep.isEmpty && versions.isNotEmpty) {
          fallbackKeep = iosVersionStringOf(versions.first);
        }
      }

      if (fallbackKeep.isEmpty) {
        selectedIosBuildId.value = '';
        selectedIosVersionId.value = '';
        statusText.value = versions.isEmpty
            ? 'ASC 暂无版本，请手动输入版本号后点「确认/创建」'
            : '已拉取 ${versions.length} 个版本';
      }
    } catch (e) {
      statusText.value = '拉取 ASC 失败: ${AscApi.formatError(e)}';
      SmartDialog.showToast(statusText.value);
      return;
    } finally {
      // 列表已可交互后再按版本细拉 TF，避免进页刷新期间点「一键提审」被静默吞掉。
      busy.value = false;
    }

    if (fallbackKeep.isEmpty) return;
    // select 内部会按版本精确拉最近几条 TF，并写 statusText
    await selectIosTargetVersion(fallbackKeep, fetchTf: true);
    final tfCount = filteredIosBuilds.length;
    final detail = statusText.value;
    final editableCount =
        iosVersions.where(iosVersionEditable).length;
    statusText.value = tfCount > 0
        ? '已拉取 $versionCount 个版本（可提审 $editableCount）· 当前 $fallbackKeep（最近 $tfCount 条 TF）'
        : '已拉取 $versionCount 个版本（可提审 $editableCount）· $detail';
  }

  Future<void> submitIos() async {
    if (_blockIfBusy()) return;
    final ver = iosTargetVersion.value.trim().isNotEmpty
        ? iosTargetVersion.value.trim()
        : iosVersionInputController.text.trim();
    if (ver.isEmpty) {
      SmartDialog.showToast('请先选择或输入提审版本号');
      return;
    }
    // 已上架/审核中等历史版不能再绑包提审
    Map<String, dynamic>? hit;
    for (final v in iosVersions) {
      if (iosVersionStringOf(v) == ver) {
        hit = v;
        break;
      }
    }
    if (hit != null && !iosVersionEditable(hit)) {
      SmartDialog.showToast(
        '版本 $ver 当前为 ${iosVersionStateOf(hit)}，不可再提审；请新建更高版本号',
      );
      return;
    }
    final buildId = selectedIosBuildId.value.trim();
    if (buildId.isEmpty) {
      SmartDialog.showToast('请从下方列表选择对应的 TestFlight Build');
      return;
    }
    // 校验所选 Build 属于该版本
    final matched = filteredIosBuilds.any((b) => '${b['id']}' == buildId);
    if (!matched) {
      SmartDialog.showToast('所选 Build 与版本 $ver 不匹配，请重新选择');
      return;
    }
    final versionId = selectedIosVersionId.value.trim();
    busy.value = true;
    _resetOpLogsForRun('一键提审 iOS · $ver');
    statusText.value = versionId.isEmpty
        ? '确保 App Store Version $ver 并提审…'
        : '绑定 Build 并提审 $ver …';
    SmartDialog.showToast(statusText.value);
    try {
      await saveSettings(toast: false);
      final result = await _submit.submitIos(
        buildId: buildId,
        versionString: ver,
        versionId: versionId,
        whatsNew: iosWhatsNewController.text.trim().isEmpty
            ? 'bug fixes'
            : iosWhatsNewController.text.trim(),
        onLog: _appendOpLog,
      );
      submitResults.assignAll([result]);
      statusText.value =
          result.success ? 'iOS 已提审' : 'iOS 提审失败: ${result.message}';
      if (result.success) {
        try {
          final versions = await _submit.listIosVersions();
          iosVersions.assignAll(versions);
          await selectIosTargetVersion(ver, fetchTf: false);
        } catch (_) {}
      }
      final webhook = feishuController.text.trim();
      if (webhook.isNotEmpty) {
        try {
          await _feishu.sendText(
            webhookUrl: webhook,
            title: 'iOS 提审',
            body: result.success
                ? '已提交审核（$ver / build=$buildId）\n${result.message}'
                : '失败：${result.message}',
          );
        } catch (e) {
          _appendOpLog(
            StoreOpLog(
              kind: StoreOpLogKind.error,
              message: '飞书通知失败：$e',
              success: false,
            ),
          );
          // 飞书失败不能盖住 ASC 提审结果
          statusText.value = '${statusText.value}（飞书通知失败: $e）';
        }
      }
      if (result.success) {
        busy.value = false;
        // 成功用模态弹框，避免用户没盯着页面时 toast 一闪就过
        await _showIosSubmitSuccessDialog(
          version: ver,
          buildId: buildId,
          detail: result.message,
        );
      } else {
        SmartDialog.showToast(statusText.value);
      }
    } catch (e) {
      _appendOpLog(
        StoreOpLog(
          kind: StoreOpLogKind.error,
          message: 'iOS 提审失败：${AscApi.formatError(e)}',
          channelId: 'appstore',
          channelName: 'App Store',
          success: false,
        ),
      );
      statusText.value = 'iOS 提审失败: ${AscApi.formatError(e)}';
      SmartDialog.showToast(statusText.value);
    } finally {
      busy.value = false;
    }
  }

  /// 提审成功后强制弹框，需用户点确认才关闭（toast 易被忽略）。
  Future<void> _showIosSubmitSuccessDialog({
    required String version,
    required String buildId,
    required String detail,
  }) async {
    const tag = 'ios_submit_success_dialog';
    final detailText = detail.trim();
    await SmartDialog.show(
      tag: tag,
      clickMaskDismiss: false,
      backType: SmartBackType.normal,
      builder: (_) {
        return AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.check_circle_outline, color: Colors.green),
              SizedBox(width: 8),
              Expanded(child: Text('iOS 提审成功')),
            ],
          ),
          content: SelectableText(
            [
              '版本 $version 已提交 App Store 审核。',
              'Build：$buildId',
              if (detailText.isNotEmpty) detailText,
            ].join('\n'),
          ),
          actions: [
            ElevatedButton(
              onPressed: () => SmartDialog.dismiss(tag: tag),
              child: const Text('知道了'),
            ),
          ],
        );
      },
    );
  }

  String iosBuildTitle(Map<String, dynamic> build) {
    final attrs = build['attributes'] is Map
        ? Map<String, dynamic>.from(build['attributes'] as Map)
        : <String, dynamic>{};
    final marketing = '${attrs['marketingVersion'] ?? ''}'.trim();
    final buildNo = '${attrs['version'] ?? ''}'.trim();
    final uploaded = '${attrs['uploadedDate'] ?? ''}';
    final ver = marketing.isEmpty
        ? buildNo
        : (buildNo.isEmpty ? marketing : '$marketing ($buildNo)');
    return '$ver · $uploaded';
  }

  String iosBuildNotes(Map<String, dynamic> build) {
    final attrs = build['attributes'] is Map
        ? Map<String, dynamic>.from(build['attributes'] as Map)
        : <String, dynamic>{};
    final notes = '${attrs['testNotes'] ?? ''}'.trim();
    return notes.isEmpty ? '（无 TestFlight 测试备注）' : notes;
  }

  String iosVersionStringOf(Map<String, dynamic> version) {
    final attrs = version['attributes'] is Map
        ? Map<String, dynamic>.from(version['attributes'] as Map)
        : <String, dynamic>{};
    return '${attrs['versionString'] ?? ''}'.trim();
  }

  String iosVersionStateOf(Map<String, dynamic> version) {
    final attrs = version['attributes'] is Map
        ? Map<String, dynamic>.from(version['attributes'] as Map)
        : <String, dynamic>{};
    return '${attrs['appStoreState'] ?? attrs['appVersionState'] ?? attrs['state'] ?? ''}'
        .trim()
        .toUpperCase();
  }

  bool iosVersionEditable(Map<String, dynamic> version) =>
      AscApi.editableAppStoreStates.contains(iosVersionStateOf(version));

  String iosVersionLabel(Map<String, dynamic> version) {
    final ver = iosVersionStringOf(version);
    final state = iosVersionStateOf(version);
    if (state.isEmpty) return ver;
    final tag = iosVersionEditable(version) ? '可提审' : '历史';
    return '$ver · $state（$tag）';
  }

}
