import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_web_version_admin/app/commons/store_release/store_audit_models.dart';
import 'package:flutter_web_version_admin/app/commons/store_release/store_channel.dart';
import 'package:flutter_web_version_admin/app/commons/store_release/store_cred_field.dart';
import 'package:flutter_web_version_admin/app/commons/store_release/store_op_log.dart';
import 'package:flutter_web_version_admin/app/modules/store_release/controllers/store_release_controller.dart';
import 'package:get/get.dart';

const _kApkgoInstallCmd =
    'curl -fsSL https://apkgo.com.cn/install.sh | sh';

/// 给非开发同学看的 apkgo 安装与凭证配置说明。
Future<void> showApkgoInstallGuide(
  BuildContext context, {
  VoidCallback? onOneClickInstall,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) {
      return AlertDialog(
        title: const Text('如何安装并配置 apkgo'),
        content: const SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: SelectableText(
              '安卓各商店「API 提审 / 审核查询」依赖本机已安装的 apkgo。\n'
              '推荐：点「一键安装」，应用会自动识别 Windows / macOS / Linux '
              '并下载对应二进制，路径会写入设置。\n'
              '三星仅支持 API 提审，审核查询已下线。\n\n'
              '安装后请到本应用「设置」按平台填写 API 密钥或用户名/密码，'
              '保存后会自动生成 apkgo.yaml。\n'
              '也可手动：apkgo init → 编辑 yaml → apkgo doctor。\n\n'
              '手动安装（可选）：\n'
              'macOS/Linux：$_kApkgoInstallCmd\n'
              'Windows：从 GitHub Releases 下载对应 zip，解压后把 apkgo.exe '
              '路径填到设置。\n\n'
              '文档：https://github.com/KevinGong2013/apkgo',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(
                const ClipboardData(text: _kApkgoInstallCmd),
              );
              SmartDialog.showToast('已复制 macOS/Linux 安装命令');
            },
            child: const Text('复制命令'),
          ),
          if (onOneClickInstall != null)
            FilledButton.tonal(
              onPressed: () {
                Navigator.of(ctx).pop();
                onOneClickInstall();
              },
              child: const Text('一键安装'),
            ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('知道了'),
          ),
        ],
      );
    },
  );
}

class StoreReleaseView extends StatefulWidget {
  const StoreReleaseView({super.key});

  @override
  State<StoreReleaseView> createState() => _StoreReleaseViewState();
}

class _StoreReleaseViewState extends State<StoreReleaseView>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  late final StoreReleaseController controller;

  @override
  void initState() {
    super.initState();
    controller = Get.find<StoreReleaseController>();
    _tabs = TabController(length: 4, vsync: this);
    _tabs.addListener(_onTabChanged);
  }

  void _onTabChanged() {
    if (_tabs.indexIsChanging) return;
    controller.onMainTabChanged(_tabs.index);
  }

  @override
  void dispose() {
    _tabs.removeListener(_onTabChanged);
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('多渠道提审（管理员）'),
        centerTitle: true,
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabs: const [
            Tab(text: '审核查询'),
            Tab(text: '安卓提审'),
            Tab(text: 'iOS 提审'),
            Tab(text: '设置'),
          ],
        ),
      ),
      body: Obx(() {
        if (!controller.isAdmin.value) {
          return const Center(child: Text('校验管理员权限中…'));
        }
        return Column(
          children: [
            _JenkinsBanner(controller: controller),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  _AuditTab(controller: controller),
                  _AndroidSubmitTab(controller: controller),
                  _IosSubmitTab(controller: controller),
                  _SettingsTab(controller: controller),
                ],
              ),
            ),
            _StatusBar(controller: controller),
          ],
        );
      }),
    );
  }
}

class _JenkinsBanner extends StatelessWidget {
  const _JenkinsBanner({required this.controller});
  final StoreReleaseController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            const Icon(Icons.dns_outlined, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Jenkins：${controller.jenkinsHint}',
                style: theme.textTheme.bodySmall,
              ),
            ),
            Text(
              '仅手动触发',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.hintColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar({required this.controller});
  final StoreReleaseController controller;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final busy = controller.busy.value;
      final text = controller.statusText.value;
      final progress = controller.downloadProgress.value;
      if (!busy && text.isEmpty) return const SizedBox.shrink();
      return SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy)
              LinearProgressIndicator(
                value: progress,
                minHeight: 3,
              ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              color: Theme.of(context)
                  .colorScheme
                  .surfaceContainerHighest
                  .withValues(alpha: 0.7),
              child: Row(
                children: [
                  if (busy) ...[
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        value: progress,
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(child: Text(text.isEmpty ? '处理中…' : text)),
                  if (controller.canCancelAndroidUpload.value) ...[
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: controller.cancelAndroidUpload,
                      child: const Text('取消上传'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    });
  }
}

class _ChannelPicker extends StatelessWidget {
  const _ChannelPicker({
    required this.controller,
    this.androidOnly = false,
    this.auditQueryableOnly = false,
  });
  final StoreReleaseController controller;
  /// 安卓提审页只展示安卓渠道，不出现 App Store。
  final bool androidOnly;
  /// 审核查询页隐藏不支持查状态的渠道（如三星）。
  final bool auditQueryableOnly;

  @override
  Widget build(BuildContext context) {
    final channels = kStoreChannels.where((c) {
      if (androidOnly && !c.isAndroid) return false;
      if (auditQueryableOnly && !c.supportsAuditQuery) return false;
      return true;
    });
    return Obx(() {
      final selected = androidOnly
          ? controller.androidSelectedIds
          : controller.auditSelectedIds;
      return Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final c in channels)
            FilterChip(
              label: Text(c.name),
              selected: selected.contains(c.id),
              onSelected: (v) {
                if (androidOnly) {
                  controller.toggleAndroidChannel(c.id, v);
                } else {
                  controller.toggleAuditChannel(c.id, v);
                }
              },
            ),
        ],
      );
    });
  }
}

/// 一键下载 / 提审过程日志：按平台筛选，展示下载/上传/请求/结果。
class _OpLogPanel extends StatelessWidget {
  const _OpLogPanel({required this.controller});
  final StoreReleaseController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Obx(() {
      // 触发依赖收集
      final total = controller.opLogs.length;
      final filter = controller.opLogFilterChannelId.value;
      final logs = controller.filteredOpLogs;
      final channels = controller.opLogChannels;
      if (total == 0) return const SizedBox.shrink();

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('过程日志', style: theme.textTheme.titleMedium),
              const SizedBox(width: 8),
              Text(
                '$total 条',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.hintColor,
                ),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: controller.clearOpLogs,
                icon: const Icon(Icons.delete_outline, size: 18),
                label: const Text('清空'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              FilterChip(
                label: const Text('全部'),
                selected: filter.isEmpty,
                onSelected: (_) => controller.setOpLogFilter(''),
              ),
              for (final c in channels)
                FilterChip(
                  label: Text(c.name),
                  selected: filter == c.id,
                  onSelected: (_) => controller.setOpLogFilter(
                    filter == c.id ? '' : c.id,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            constraints: const BoxConstraints(maxHeight: 360),
            decoration: BoxDecoration(
              border: Border.all(color: theme.dividerColor),
              borderRadius: BorderRadius.circular(8),
              color: theme.colorScheme.surfaceContainerLowest,
            ),
            child: logs.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      '当前筛选下暂无日志',
                      style: TextStyle(color: theme.hintColor),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    shrinkWrap: true,
                    itemCount: logs.length,
                    separatorBuilder: (_, __) => Divider(
                      height: 1,
                      color: theme.dividerColor.withValues(alpha: 0.5),
                    ),
                    itemBuilder: (context, index) {
                      final log = logs[index];
                      return _OpLogTile(log: log);
                    },
                  ),
          ),
        ],
      );
    });
  }
}

class _OpLogTile extends StatelessWidget {
  const _OpLogTile({required this.log});
  final StoreOpLog log;

  Color _kindColor(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    switch (log.kind) {
      case StoreOpLogKind.download:
        return Colors.blue.shade700;
      case StoreOpLogKind.upload:
        return Colors.deepOrange.shade700;
      case StoreOpLogKind.phase:
        return Colors.teal.shade700;
      case StoreOpLogKind.request:
        return Colors.indigo.shade700;
      case StoreOpLogKind.result:
        return log.success == false ? scheme.error : Colors.green.shade700;
      case StoreOpLogKind.error:
        return scheme.error;
      case StoreOpLogKind.info:
        return scheme.onSurfaceVariant;
    }
  }

  IconData get _kindIcon {
    switch (log.kind) {
      case StoreOpLogKind.download:
        return Icons.cloud_download_outlined;
      case StoreOpLogKind.upload:
        return Icons.upload_outlined;
      case StoreOpLogKind.phase:
        return Icons.timelapse;
      case StoreOpLogKind.request:
        return Icons.http;
      case StoreOpLogKind.result:
        return log.success == false ? Icons.cancel_outlined : Icons.check_circle_outline;
      case StoreOpLogKind.error:
        return Icons.error_outline;
      case StoreOpLogKind.info:
        return Icons.info_outline;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = _kindColor(context);
    final hasDetail = log.detail.trim().isNotEmpty;
    final progress = log.progress;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(_kindIcon, size: 16, color: color),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  log.kind.label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                log.timeLabel,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.hintColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (!log.isGlobal) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    log.platformLabel,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 4),
          Text(
            log.message,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: log.kind == StoreOpLogKind.error ? color : null,
              fontWeight: log.kind == StoreOpLogKind.result
                  ? FontWeight.w600
                  : null,
            ),
          ),
          if (progress != null) ...[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: progress.clamp(0.0, 1.0),
                minHeight: 4,
              ),
            ),
          ],
          if (hasDetail) ...[
            const SizedBox(height: 4),
            Theme(
              data: theme.copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 4),
                dense: true,
                visualDensity: VisualDensity.compact,
                title: Text(
                  '详情',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.hintColor,
                  ),
                ),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: SelectableText(
                      log.detail,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        color: theme.hintColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _AuditTab extends StatelessWidget {
  const _AuditTab({required this.controller});
  final StoreReleaseController controller;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          '勾选渠道后，点「查询状态并发送飞书」。各渠道走 API（apkgo / ASC）。\n'
          '三星不支持审核查询（仍可在「安卓提审」页提审）。\n'
          '撤回请用「打开选中渠道控制台」。',
        ),
        const SizedBox(height: 12),
        _ChannelPicker(controller: controller, auditQueryableOnly: true),
        const SizedBox(height: 12),
        TextField(
          controller: controller.watchVersionController,
          decoration: const InputDecoration(
            labelText: '关注版本（匹配 iOS 状态 + 飞书标题）',
            hintText: '例如 3.5.2；留空则按审核中/被拒/已上架优先级汇总',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: controller.queryAndSendFeishu,
              icon: const Icon(Icons.search),
              label: const Text('查询状态并发送飞书'),
            ),
            OutlinedButton.icon(
              onPressed: controller.openConsolesForSelected,
              icon: const Icon(Icons.open_in_browser),
              label: const Text('打开选中渠道控制台'),
            ),
            for (final c in kStoreChannels.where((e) => e.needsBrowserLogin))
              OutlinedButton.icon(
                onPressed: () => controller.openChannelLogin(c),
                icon: const Icon(Icons.login, size: 18),
                label: Text('打开登录 · ${c.name}'),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Obx(() {
          final results = controller.auditResults;
          if (results.isEmpty) {
            return Text(
              '暂无结果',
              style: TextStyle(color: Theme.of(context).hintColor),
            );
          }
          return Column(
            children: [
              for (final r in results)
                _AuditTile(controller: controller, result: r),
            ],
          );
        }),
      ],
    );
  }
}

class _AuditTile extends StatelessWidget {
  const _AuditTile({required this.controller, required this.result});
  final StoreReleaseController controller;
  final StoreAuditResult result;

  @override
  Widget build(BuildContext context) {
    final color = switch (result.status) {
      StoreAuditStatus.released || StoreAuditStatus.approved => Colors.green,
      StoreAuditStatus.rejected => Colors.red,
      StoreAuditStatus.withdrawn => Colors.blueGrey,
      StoreAuditStatus.reviewing => Colors.orange,
      StoreAuditStatus.needLogin || StoreAuditStatus.error => Colors.deepOrange,
      _ => Theme.of(context).hintColor,
    };
    final channel = controller.channelForAuditResult(result);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        title: Text(result.channelName),
        subtitle: Text(
          [
            result.status.label,
            if (result.onlineVersion.isNotEmpty) '线上 ${result.onlineVersion}',
            if (result.reviewingVersion.isNotEmpty)
              result.status == StoreAuditStatus.rejected ||
                      result.status == StoreAuditStatus.withdrawn
                  ? result.reviewingVersion
                  : '在审 ${result.reviewingVersion}',
            if (result.message.isNotEmpty) result.message,
            if (result.rejectReason.isNotEmpty) '原因: ${result.rejectReason}',
          ].join(' · '),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (channel != null && channel.needsBrowserLogin)
              TextButton(
                onPressed: () => controller.openChannelLogin(channel),
                child: const Text('打开登录'),
              ),
            if (channel != null)
              TextButton(
                onPressed: () => controller.openChannelConsole(channel),
                child: const Text('控制台撤销'),
              ),
            Text(
              result.source,
              style: TextStyle(color: color, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}

class _AndroidSubmitTab extends StatelessWidget {
  const _AndroidSubmitTab({required this.controller});
  final StoreReleaseController controller;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          '从设置中的 Jenkins 根地址下载渠道包（文件名 Channel_版本_build.apk），'
          '或从本地目录匹配后提审。\n'
          '关 dry-run = 真实提审。撤回无法在本工具内完成，请点「打开控制台撤销」'
          '到各店后台点撤销后再重新提审。\n'
          '定时发布按东八区选择时间，提交时自动转为 RFC3339（+08:00）；'
          '开启定时会自动取消勾选魅族（请自行网页定时），关闭定时后魅族可再一键发布。',
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              FilledButton.tonalIcon(
                onPressed: controller.installApkgoOneClick,
                icon: const Icon(Icons.download_outlined),
                label: const Text('一键安装 apkgo'),
              ),
              TextButton.icon(
                onPressed: () => showApkgoInstallGuide(
                  context,
                  onOneClickInstall: controller.installApkgoOneClick,
                ),
                icon: const Icon(Icons.help_outline),
                label: const Text('安装说明'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _ChannelPicker(controller: controller, androidOnly: true),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller.versionController,
                decoration: const InputDecoration(
                  labelText: '版本号',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: controller.buildController,
                decoration: const InputDecoration(
                  labelText: 'build 号',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: controller.updateDescController,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: '更新说明',
            hintText: 'OPPO 必填；留空则尝试沿用线上版本说明',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        Obx(
          () => SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('dry-run（只校验不真正提审）'),
            subtitle: Text(
              controller.dryRun.value
                  ? '当前仅校验，不会提交到商店'
                  : '已关闭：一键提审将真实提交',
            ),
            value: controller.dryRun.value,
            onChanged: (v) => controller.dryRun.value = v,
          ),
        ),
        Obx(() {
          final enabled = controller.scheduleRelease.value;
          final label = controller.scheduledReleaseCstLabel;
          final rfc = controller.releaseTimeRfc3339;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('定时发布（--release-time）'),
                subtitle: Text(
                  enabled
                      ? (label == null
                          ? '已开启：请选择东八区上架时间'
                          : '审核通过后于 $label 上架'
                              '${rfc == null ? '' : '\n提交参数：$rfc'}')
                      : '关闭时立即发布（含魅族）；开启后按东八区预约，并自动取消魅族勾选',
                ),
                value: enabled,
                onChanged: (v) async {
                  if (!v) {
                    controller.clearScheduledRelease();
                    return;
                  }
                  final ok = await controller.enableScheduledRelease(context);
                  if (!ok) {
                    controller.clearScheduledRelease();
                  }
                },
              ),
              if (enabled)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: () =>
                            controller.pickScheduledReleaseTime(context),
                        icon: const Icon(Icons.schedule),
                        label: Text(label == null ? '选择东八区时间' : '修改时间'),
                      ),
                      if (label != null)
                        TextButton.icon(
                          onPressed: controller.clearScheduledRelease,
                          icon: const Icon(Icons.clear),
                          label: const Text('清除'),
                        ),
                    ],
                  ),
                ),
            ],
          );
        }),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: controller.downloadFromJenkins,
              icon: const Icon(Icons.cloud_download_outlined),
              label: const Text('从 Jenkins 下载 APK'),
            ),
            OutlinedButton.icon(
              onPressed: controller.loadLocalApks,
              icon: const Icon(Icons.folder_open),
              label: const Text('匹配本地 APK'),
            ),
            FilledButton.tonalIcon(
              onPressed: controller.submitAndroid,
              icon: const Icon(Icons.upload),
              label: const Text('一键提审安卓'),
            ),
            OutlinedButton.icon(
              onPressed: controller.openConsolesForSelectedAndroid,
              icon: const Icon(Icons.undo),
              label: const Text('打开控制台撤销'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Obx(() {
          if (controller.apkPaths.isEmpty) {
            return Text(
              '尚未准备 APK',
              style: TextStyle(color: Theme.of(context).hintColor),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('已准备包：', style: TextStyle(fontWeight: FontWeight.w600)),
              for (final e in controller.apkPaths.entries)
                Text('· ${storeChannelById(e.key)?.name ?? e.key}: ${e.value}'),
            ],
          );
        }),
        const SizedBox(height: 16),
        _OpLogPanel(controller: controller),
        const SizedBox(height: 12),
        Obx(() {
          final results = controller.submitResults
              .where((e) => e.channelId != 'appstore')
              .toList();
          if (results.isEmpty) return const SizedBox.shrink();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('提审结果', style: Theme.of(context).textTheme.titleMedium),
              for (final r in results)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(r.channelName),
                  subtitle: Text(
                    r.detail.isEmpty || r.detail == r.message
                        ? r.message
                        : '${r.message}\n${r.detail}',
                  ),
                  trailing: Icon(
                    r.success ? Icons.check_circle : Icons.error,
                    color: r.success ? Colors.green : Colors.red,
                  ),
                ),
            ],
          );
        }),
      ],
    );
  }
}

class _IosSubmitTab extends StatelessWidget {
  const _IosSubmitTab({required this.controller});
  final StoreReleaseController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          '进入本页（或点刷新）会拉取 App Store 已创建版本（含历史已上架）。\n'
          '① 先从下拉选择；可提审项优先，已发布仅供参考/看 TF，提审请新建更高版本号\n'
          '② 再从该版本最近几条 TestFlight 中选包（核对备注后再一键提审）',
        ),
        const SizedBox(height: 12),
        Obx(() {
          final busy = controller.busy.value;
          final canSubmit = !busy &&
              controller.iosTargetVersion.value.trim().isNotEmpty &&
              controller.selectedIosBuildId.value.trim().isNotEmpty;
          return Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: busy ? null : controller.refreshIosBuilds,
                icon: busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
                label: Text(busy ? '处理中…' : '刷新最新版本'),
              ),
              FilledButton.tonalIcon(
                onPressed: canSubmit ? controller.submitIos : null,
                icon: const Icon(Icons.ios_share),
                label: const Text('一键提审 iOS'),
              ),
            ],
          );
        }),
        const SizedBox(height: 16),
        _OpLogPanel(controller: controller),
        const SizedBox(height: 16),
        Text('① 提审版本', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Obx(() {
          final asc = controller.iosVersions.toList(growable: false);
          final target = controller.iosTargetVersion.value.trim();
          final busy = controller.busy.value;
          // 按版本号去重，避免 Dropdown 因重复 value 断言失败
          final seen = <String>{};
          final items = <DropdownMenuItem<String>>[];
          for (final v in asc) {
            final ver = controller.iosVersionStringOf(v);
            if (ver.isEmpty || !seen.add(ver)) continue;
            items.add(
              DropdownMenuItem<String>(
                value: ver,
                child: Text(controller.iosVersionLabel(v)),
              ),
            );
          }
          // 当前选定不在列表里时仍展示，避免下拉空白
          if (target.isNotEmpty && !seen.contains(target)) {
            items.insert(
              0,
              DropdownMenuItem<String>(
                value: target,
                child: Text('$target（当前）'),
              ),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InputDecorator(
                decoration: InputDecoration(
                  labelText: '已创建版本（ASC，含历史）',
                  border: const OutlineInputBorder(),
                  helperText: asc.isEmpty
                      ? '暂无列表：点「刷新最新版本」，或下方输入新版本号创建'
                      : '共 ${asc.length} 个（可提审优先）；历史已发布也可点选看 TF',
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    isExpanded: true,
                    value: target.isEmpty ? null : target,
                    hint: Text(
                      asc.isEmpty ? '暂无可选版本' : '请选择版本',
                      style: TextStyle(color: theme.hintColor),
                    ),
                    items: items.isEmpty ? null : items,
                    onChanged: busy || items.isEmpty
                        ? null
                        : (v) {
                            if (v == null || v.trim().isEmpty) return;
                            controller.selectIosTargetVersion(v);
                          },
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: controller.iosVersionInputController,
                      decoration: const InputDecoration(
                        labelText: '新建版本号（如 3.5.100）',
                        border: OutlineInputBorder(),
                        helperText: '仅在 ASC 还没有该版本时使用',
                      ),
                      onSubmitted: (_) =>
                          controller.confirmOrCreateIosVersion(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: FilledButton(
                      onPressed: busy
                          ? null
                          : controller.confirmOrCreateIosVersion,
                      child: const Text('确认/创建'),
                    ),
                  ),
                ],
              ),
            ],
          );
        }),
        const SizedBox(height: 16),
        TextField(
          controller: controller.iosWhatsNewController,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'App Store「此版本的新功能」（whatsNew）',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 20),
        Obx(() {
          final ver = controller.iosTargetVersion.value.trim();
          // 依赖 builds 列表更新
          final _ = controller.iosBuilds.length;
          final builds = controller.filteredIosBuilds;
          final selected = controller.selectedIosBuildId.value;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                ver.isEmpty
                    ? '② TestFlight 构建'
                    : '② TestFlight 最近构建 · $ver（${builds.length}）',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              if (ver.isEmpty)
                Text(
                  '请先在上方选定或创建提审版本',
                  style: TextStyle(color: theme.hintColor),
                )
              else if (builds.isEmpty)
                Text(
                  '没有 marketing version = $ver 的 VALID 构建。'
                  '请确认包已上传且处理完成，或换一个版本号。',
                  style: TextStyle(color: theme.colorScheme.error),
                )
              else ...[
                Text(
                  '请选择要提审的 TestFlight 包（含测试备注，便于区分分支/环境）',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.hintColor,
                  ),
                ),
                const SizedBox(height: 8),
                for (final b in builds)
                  Builder(
                    builder: (_) {
                      final id = '${b['id']}';
                      final isSelected = selected == id;
                      final notes = controller.iosBuildNotes(b);
                      // 打包备注常见 Tag：生产包 / 市场包
                      final isProdPackage = notes.contains('生产包') ||
                          notes.contains('市场包');
                      const prodGreen = Color(0xFF1B8A4A);
                      final prodBg = isSelected
                          ? const Color(0xFFC8F0D4)
                          : const Color(0xFFE6F7EC);
                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        elevation: isProdPackage ? (isSelected ? 2 : 1) : 0,
                        color: isProdPackage
                            ? prodBg
                            : isSelected
                                ? theme.colorScheme.primaryContainer
                                    .withValues(alpha: 0.35)
                                : null,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(
                            color: isProdPackage
                                ? (isSelected
                                    ? prodGreen
                                    : prodGreen.withValues(alpha: 0.45))
                                : isSelected
                                    ? theme.colorScheme.primary
                                        .withValues(alpha: 0.35)
                                    : theme.dividerColor
                                        .withValues(alpha: 0.4),
                            width: isProdPackage && isSelected ? 1.6 : 1,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () =>
                              controller.selectedIosBuildId.value = id,
                          child: IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (isProdPackage)
                                  Container(
                                    width: 5,
                                    color: prodGreen,
                                  ),
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Icon(
                                          isSelected
                                              ? Icons.radio_button_checked
                                              : Icons.radio_button_off,
                                          color: isProdPackage
                                              ? prodGreen
                                              : isSelected
                                                  ? theme.colorScheme.primary
                                                  : theme.hintColor,
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  Expanded(
                                                    child: Text(
                                                      controller
                                                          .iosBuildTitle(b),
                                                      style: theme
                                                          .textTheme.titleSmall
                                                          ?.copyWith(
                                                        fontWeight:
                                                            isProdPackage
                                                                ? FontWeight
                                                                    .w600
                                                                : null,
                                                        color: isProdPackage
                                                            ? const Color(
                                                                0xFF0F5C32,
                                                              )
                                                            : null,
                                                      ),
                                                    ),
                                                  ),
                                                  if (isProdPackage) ...[
                                                    const SizedBox(width: 8),
                                                    Container(
                                                      padding:
                                                          const EdgeInsets
                                                              .symmetric(
                                                        horizontal: 8,
                                                        vertical: 3,
                                                      ),
                                                      decoration:
                                                          BoxDecoration(
                                                        color: prodGreen,
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(6),
                                                      ),
                                                      child: Text(
                                                        notes.contains(
                                                                '市场包')
                                                            ? '市场包'
                                                            : '生产包',
                                                        style: theme
                                                            .textTheme
                                                            .labelSmall
                                                            ?.copyWith(
                                                          color: Colors.white,
                                                          fontWeight:
                                                              FontWeight
                                                                  .w600,
                                                          letterSpacing: 0.2,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                              const SizedBox(height: 6),
                                              Text(
                                                '测试备注（What to Test）',
                                                style: theme
                                                    .textTheme.labelSmall
                                                    ?.copyWith(
                                                  color: isProdPackage
                                                      ? prodGreen
                                                          .withValues(
                                                          alpha: 0.75,
                                                        )
                                                      : theme.hintColor,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              SelectableText(
                                                notes,
                                                style: theme
                                                    .textTheme.bodySmall
                                                    ?.copyWith(
                                                  color: isProdPackage
                                                      ? const Color(
                                                          0xFF1A3D28,
                                                        )
                                                      : null,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ],
          );
        }),
      ],
    );
  }
}

class _SettingsTab extends StatelessWidget {
  const _SettingsTab({required this.controller});
  final StoreReleaseController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final androidStores = kStoreChannels
        .where((c) => c.isAndroid && c.apkgoStore.isNotEmpty)
        .toList(growable: false);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          '管理员权限：Appwrite Labels 含 admin。密钥仅存本机，保存时同步写入 apkgo.yaml。',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: controller.feishuController,
          decoration: const InputDecoration(
            labelText: '飞书机器人 Webhook',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: controller.jenkinsRootController,
          decoration: const InputDecoration(
            labelText: 'Jenkins 根地址（如 http://10.x.x.x:8080）',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller.jenkinsUserController,
                decoration: const InputDecoration(
                  labelText: 'Jenkins 用户名',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: controller.jenkinsPasswordController,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Jenkins 密码/Token',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: controller.jenkinsJobController,
          decoration: const InputDecoration(
            labelText: 'Jenkins Job 名',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: controller.localApkDirController,
          decoration: const InputDecoration(
            labelText: '本地 APK 目录（可选）',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        Text('apkgo 与包名', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          '先一键安装 apkgo，再在下方按平台填写 API 密钥或用户名/密码。',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: controller.installApkgoOneClick,
                icon: const Icon(Icons.download_outlined),
                label: const Text('一键安装 apkgo'),
              ),
              OutlinedButton.icon(
                onPressed: () => showApkgoInstallGuide(
                  context,
                  onOneClickInstall: controller.installApkgoOneClick,
                ),
                icon: const Icon(Icons.help_outline),
                label: const Text('安装说明'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: controller.apkgoBinController,
          decoration: const InputDecoration(
            labelText: 'apkgo 可执行文件',
            hintText: '默认 apkgo；也可填绝对路径',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: controller.packageNameController,
          decoration: const InputDecoration(
            labelText: 'Android 包名',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 20),
        Text('按平台配置商店凭证', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          '选择当前平台后填写 API 凭证。'
          '不知道 API 字段从哪来：点「如何获取」展开步骤。',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Obx(() {
          final selected = controller.settingsPlatformId.value;
          final value = androidStores.any((c) => c.id == selected)
              ? selected
              : (androidStores.isEmpty ? null : androidStores.first.id);
          return InputDecorator(
            decoration: const InputDecoration(
              labelText: '当前平台',
              border: OutlineInputBorder(),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                isExpanded: true,
                value: value,
                hint: const Text('选择平台'),
                items: [
                  for (final c in androidStores)
                    DropdownMenuItem(
                      value: c.id,
                      child: Text(
                        '${c.name}'
                        '${c.needsBrowserLogin ? '（API + 可网页登录）' : '（API）'}',
                      ),
                    ),
                ],
                onChanged: (id) {
                  if (id == null) return;
                  controller.selectSettingsPlatform(id);
                },
              ),
            ),
          );
        }),
        const SizedBox(height: 8),
        Obx(() {
          final channel = storeChannelById(controller.settingsPlatformId.value);
          final store = channel?.apkgoStore ?? '';
          final guide = credentialGuideForStore(store);
          final name = channel?.name ?? '当前平台';
          if (guide.isEmpty) return const SizedBox.shrink();
          return _CredentialHowToTile(
            title: '如何获取「$name」API 凭证？',
            body: guide,
          );
        }),
        const SizedBox(height: 12),
        Obx(() {
          // 依赖平台切换重建输入框
          final _ = controller.settingsPlatformId.value;
          final apiFields = controller.currentSettingsApiCredFields;
          final webFields = controller.currentSettingsWebLoginCredFields;
          final platformId = controller.settingsPlatformId.value;
          if (apiFields.isEmpty && webFields.isEmpty) {
            return Text(
              '该平台暂无内置凭证字段',
              style: TextStyle(color: theme.hintColor),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (apiFields.isNotEmpty) ...[
                Text('API 提审凭证', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                for (final f in apiFields) ...[
                  TextField(
                    key: ValueKey('cred_${platformId}_${f.key}'),
                    controller: controller.credControllers[f.key],
                    obscureText: f.secret && !f.multiline,
                    maxLines: f.multiline ? 5 : 1,
                    decoration: InputDecoration(
                      labelText: f.optional ? '${f.label}（可选）' : f.label,
                      helperText: f.hint.isEmpty ? null : f.hint,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
              ],
              if (webFields.isNotEmpty) ...[
                Text('网页登录（可选）', style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(
                  '用于打开控制台时自动填入网页账号；与上方 API 密钥不是同一套。'
                  '有二次验证时需人工完成。',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                for (final f in webFields) ...[
                  TextField(
                    key: ValueKey('cred_${platformId}_${f.key}'),
                    controller: controller.credControllers[f.key],
                    obscureText: f.secret && !f.multiline,
                    maxLines: f.multiline ? 5 : 1,
                    decoration: InputDecoration(
                      labelText: f.label,
                      helperText: f.hint.isEmpty ? null : f.hint,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
              ],
            ],
          );
        }),
        const SizedBox(height: 8),
        Text('App Store Connect', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        const _CredentialHowToTile(
          title: '如何获取 ASC API 密钥？',
          body: kAscCredentialGuide,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: controller.ascKeyIdController,
          decoration: const InputDecoration(
            labelText: 'ASC Key ID',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: controller.ascIssuerIdController,
          decoration: const InputDecoration(
            labelText: 'ASC Issuer ID',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: controller.ascKeyPathController,
          decoration: const InputDecoration(
            labelText: 'ASC .p8 私钥绝对路径',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: controller.ascAppIdController,
          decoration: const InputDecoration(
            labelText: 'ASC App ID',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: controller.saveSettings,
          icon: const Icon(Icons.save_outlined),
          label: const Text('保存设置'),
        ),
      ],
    );
  }
}

/// 设置页「如何获取凭证」可展开说明。
class _CredentialHowToTile extends StatelessWidget {
  const _CredentialHowToTile({
    required this.title,
    required this.body,
  });

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          leading: Icon(
            Icons.help_outline,
            color: theme.colorScheme.primary,
          ),
          title: Text(title, style: theme.textTheme.titleSmall),
          subtitle: Text(
            '点此展开：后台入口与生成步骤',
            style: theme.textTheme.bodySmall,
          ),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: SelectableText(
                body.trim(),
                style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
