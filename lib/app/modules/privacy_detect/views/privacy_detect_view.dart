import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:flutter_web_version_admin/app/commons/privacy_detect/privacy_detect_task_store.dart';
import 'package:flutter_web_version_admin/app/commons/privacy_detect/zealot_client.dart';
import 'package:flutter_web_version_admin/app/modules/privacy_detect/controllers/privacy_detect_controller.dart';

class PrivacyDetectView extends GetView<PrivacyDetectController> {
  const PrivacyDetectView({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('安卓隐私检测（Winner → vivo）'),
          centerTitle: true,
          bottom: const TabBar(
            tabs: [
              Tab(text: '检测'),
              Tab(text: '日志'),
              Tab(text: '设置'),
            ],
          ),
          actions: [
            PopupMenuButton<String>(
              tooltip: '登录后打开 vivo 页面',
              onSelected: (v) {
                switch (v) {
                  case 'create':
                    controller.openVivoCreatePage();
                  case 'result':
                    controller.openVivoResultPage();
                  case 'list':
                    controller.openVivoApkListPage();
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'create',
                  child: Text('登录 → 创建任务'),
                ),
                PopupMenuItem(
                  value: 'result',
                  child: Text('登录 → 提测结果'),
                ),
                PopupMenuItem(
                  value: 'list',
                  child: Text('登录 → 任务列表'),
                ),
              ],
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: Center(child: Text('登录并打开')),
              ),
            ),
            IconButton(
              tooltip: '刷新 Winner 列表',
              onPressed: controller.refreshReleases,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: Obx(() {
          if (!controller.isAdmin.value) {
            return const Center(child: Text('校验管理员权限中…'));
          }
          return Column(
            children: [
              Expanded(
                child: TabBarView(
                  children: [
                    _DetectTab(controller: controller),
                    _LogsTab(controller: controller),
                    _SettingsTab(controller: controller),
                  ],
                ),
              ),
              _StatusBar(controller: controller),
            ],
          );
        }),
      ),
    );
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar({required this.controller});
  final PrivacyDetectController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      elevation: 2,
      child: SafeArea(
        top: false,
        child: InkWell(
          onTap: () {
            final tab = DefaultTabController.of(context);
            tab.animateTo(1);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Obx(() {
              final busy = controller.busy.value;
              final count = controller.logs.length;
              return Row(
                children: [
                  if (busy)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    Icon(Icons.info_outline, size: 16, color: theme.hintColor),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      controller.statusText.value.isEmpty
                          ? '就绪 · 进页自动读任务列表最新版本与提审状态'
                          : controller.statusText.value,
                      style: theme.textTheme.bodySmall,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    count > 0 ? '日志 $count' : '日志',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  Icon(
                    Icons.chevron_right,
                    size: 16,
                    color: theme.colorScheme.primary,
                  ),
                ],
              );
            }),
          ),
        ),
      ),
    );
  }
}

class _LogsTab extends StatelessWidget {
  const _LogsTab({required this.controller});
  final PrivacyDetectController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '最近操作与错误（可复制，最多保留 $_kMaxLogsHint 条）',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              TextButton.icon(
                onPressed: controller.copyAllLogs,
                icon: const Icon(Icons.copy_all_outlined, size: 18),
                label: const Text('复制全部'),
              ),
              TextButton.icon(
                onPressed: controller.clearLogs,
                icon: const Icon(Icons.delete_outline, size: 18),
                label: const Text('清空'),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: Obx(() {
            final list = controller.logs;
            if (list.isEmpty) {
              return Center(
                child: Text(
                  '暂无日志。状态、警告与错误都会留在这里，便于复制排查。',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.hintColor,
                  ),
                  textAlign: TextAlign.center,
                ),
              );
            }
            return ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
              itemCount: list.length,
              separatorBuilder: (_, __) => const SizedBox(height: 6),
              itemBuilder: (context, index) {
                final entry = list[index];
                return _LogTile(
                  entry: entry,
                  onCopy: () => controller.copyLog(entry),
                );
              },
            );
          }),
        ),
      ],
    );
  }
}

const _kMaxLogsHint = 200;

class _LogTile extends StatelessWidget {
  const _LogTile({required this.entry, required this.onCopy});

  final PrivacyDetectLogEntry entry;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = _logColors(theme, entry.level);
    return Material(
      color: colors.bg,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onCopy,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 54,
                child: Text(
                  entry.timeLabel,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.hintColor,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: colors.badge,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  entry.levelLabel,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: colors.fg,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SelectableText(
                  entry.message,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                    height: 1.35,
                    color: colors.fg,
                  ),
                ),
              ),
              IconButton(
                tooltip: '复制本条',
                onPressed: onCopy,
                icon: Icon(Icons.copy, size: 16, color: theme.hintColor),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ),
      ),
    );
  }

  static ({Color bg, Color badge, Color fg}) _logColors(
    ThemeData theme,
    PrivacyLogLevel level,
  ) {
    switch (level) {
      case PrivacyLogLevel.error:
        return (
          bg: const Color(0x1AEF4444),
          badge: const Color(0x33EF4444),
          fg: theme.brightness == Brightness.dark
              ? const Color(0xFFFECACA)
              : const Color(0xFF991B1B),
        );
      case PrivacyLogLevel.warn:
        return (
          bg: const Color(0x1AF59E0B),
          badge: const Color(0x33F59E0B),
          fg: theme.brightness == Brightness.dark
              ? const Color(0xFFFDE68A)
              : const Color(0xFF92400E),
        );
      case PrivacyLogLevel.info:
        return (
          bg: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
          badge: theme.colorScheme.surfaceContainerHighest,
          fg: theme.colorScheme.onSurface,
        );
    }
  }
}

class _DetectTab extends StatelessWidget {
  const _DetectTab({required this.controller});
  final PrivacyDetectController controller;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: _CurrentDetectHeader(controller: controller),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Winner 版本列表 · 点「检测」可指定版本提测',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              FilledButton.tonalIcon(
                onPressed: controller.refreshReleases,
                icon: const Icon(Icons.cloud_download_outlined, size: 18),
                label: const Text('拉取列表'),
              ),
            ],
          ),
        ),
        Expanded(
          child: Obx(() {
            final list = controller.releases;
            if (list.isEmpty) {
              return const Center(
                child: Text('暂无版本。请先在设置中填写 channel_key / token，再点拉取列表。'),
              );
            }
            return ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              itemCount: list.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final release = list[index];
                return _ReleaseTile(
                  controller: controller,
                  release: release,
                );
              },
            );
          }),
        ),
      ],
    );
  }
}

class _CurrentDetectHeader extends StatelessWidget {
  const _CurrentDetectHeader({required this.controller});
  final PrivacyDetectController controller;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final busy = controller.busy.value;
      final task = controller.currentTask.value;
      final status = task?.status ?? PrivacyDetectStatus.idle;
      final version = task?.releaseVersion.trim() ?? '';
      final build = task?.buildVersion.trim() ?? '';
      final hasVersion = version.isNotEmpty || build.isNotEmpty;

      final actions = _ActionColumn(
        busy: busy,
        status: status,
        onDetect: controller.detectLatest,
        onRefresh: controller.refreshCurrentReport,
        onDetail: (task != null && task.message.isNotEmpty)
            ? controller.showCurrentDetail
            : null,
      );

      final result = _ResultPanel(
        status: status,
        version: version,
        buildNo: build,
        hasVersion: hasVersion,
        message: task?.message ?? '',
        onMessageTap: (task != null && task.message.isNotEmpty)
            ? controller.showCurrentDetail
            : null,
      );

      return LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 720;
          if (wide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 200, child: actions),
                const SizedBox(width: 24),
                Expanded(child: result),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              actions,
              const SizedBox(height: 16),
              result,
            ],
          );
        },
      );
    });
  }
}

class _ReleaseTile extends StatelessWidget {
  const _ReleaseTile({
    required this.controller,
    required this.release,
  });

  final PrivacyDetectController controller;
  final ZealotRelease release;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Obx(() {
      final current = controller.currentTask.value;
      final isCurrent = current != null &&
          current.releaseVersion == release.releaseVersion &&
          current.buildVersion == release.buildVersion;
      final detecting = controller.detectingKey.value == release.cacheKey;
      final busy = controller.busy.value;
      final status =
          isCurrent ? current.status : PrivacyDetectStatus.idle;

      return Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              if (isCurrent) ...[
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '当前',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      release.displayLabel,
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        if (release.bundleId.isNotEmpty) release.bundleId,
                        if (release.createdAt.isNotEmpty) release.createdAt,
                        if (release.size > 0)
                          '${(release.size / (1024 * 1024)).toStringAsFixed(1)} MB',
                      ].join(' · '),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.hintColor,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: busy ? null : () => controller.detect(release),
                child: detecting &&
                        (status == PrivacyDetectStatus.downloading ||
                            status == PrivacyDetectStatus.submitting)
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('检测'),
              ),
            ],
          ),
        ),
      );
    });
  }
}

class _ActionColumn extends StatelessWidget {
  const _ActionColumn({
    required this.busy,
    required this.status,
    required this.onDetect,
    required this.onRefresh,
    this.onDetail,
  });

  final bool busy;
  final PrivacyDetectStatus status;
  final VoidCallback onDetect;
  final VoidCallback onRefresh;
  final VoidCallback? onDetail;

  @override
  Widget build(BuildContext context) {
    final inFlight = status == PrivacyDetectStatus.downloading ||
        status == PrivacyDetectStatus.submitting ||
        status == PrivacyDetectStatus.running;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 52,
          child: FilledButton.icon(
            onPressed: busy ? null : onDetect,
            icon: busy && inFlight
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.privacy_tip_outlined),
            label: Text(
              busy && inFlight ? '检测进行中…' : '检测最新',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 44,
          child: OutlinedButton.icon(
            onPressed: busy ? null : onRefresh,
            icon: const Icon(Icons.fact_check_outlined, size: 18),
            label: const Text('刷新状态'),
          ),
        ),
        if (onDetail != null) ...[
          const SizedBox(height: 8),
          TextButton(
            onPressed: onDetail,
            child: const Text('看详情'),
          ),
        ],
        const SizedBox(height: 12),
        Text(
          '状态来自 vivo 任务列表最新一条；\n'
          '「检测最新」拉 Winner 包提测（日限约 5 次）',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).hintColor,
              ),
        ),
      ],
    );
  }
}

class _ResultPanel extends StatelessWidget {
  const _ResultPanel({
    required this.status,
    required this.version,
    required this.buildNo,
    required this.hasVersion,
    required this.message,
    this.onMessageTap,
  });

  final PrivacyDetectStatus status;
  final String version;
  final String buildNo;
  final bool hasVersion;
  final String message;
  final VoidCallback? onMessageTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _VerdictBanner(status: status),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            border: Border.all(color: theme.dividerColor),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '任务列表最新版本',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.hintColor,
                ),
              ),
              const SizedBox(height: 10),
              if (!hasVersion)
                Text(
                  '尚未从列表获取到版本',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.hintColor,
                  ),
                )
              else ...[
                _InfoRow(label: '版本', value: version.isEmpty ? '—' : version),
                const SizedBox(height: 8),
                _InfoRow(
                  label: 'Build',
                  value: buildNo.isEmpty ? '—' : buildNo,
                ),
              ],
              if (message.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Divider(height: 1),
                const SizedBox(height: 12),
                Text(
                  '提审状态 / 说明',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.hintColor,
                  ),
                ),
                const SizedBox(height: 6),
                InkWell(
                  onTap: onMessageTap,
                  child: Text(
                    message,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      decoration: onMessageTap != null
                          ? TextDecoration.underline
                          : null,
                      decorationColor: theme.hintColor,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        SizedBox(
          width: 56,
          child: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.hintColor),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: 0.2,
            ),
          ),
        ),
      ],
    );
  }
}

/// 通过 / 失败等结论的大块展示，放在检测按钮旁一眼可见。
class _VerdictBanner extends StatelessWidget {
  const _VerdictBanner({required this.status});
  final PrivacyDetectStatus status;

  @override
  Widget build(BuildContext context) {
    final style = _VerdictStyle.of(status);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
      decoration: BoxDecoration(
        color: style.bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: style.border, width: 2),
      ),
      child: Row(
        children: [
          Icon(style.icon, size: 40, color: style.fg),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  style.title,
                  style: TextStyle(
                    color: style.fg,
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    height: 1.1,
                    letterSpacing: 1,
                  ),
                ),
                if (style.subtitle.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    style.subtitle,
                    style: TextStyle(
                      color: style.fg.withValues(alpha: 0.85),
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _VerdictStyle {
  const _VerdictStyle({
    required this.bg,
    required this.fg,
    required this.border,
    required this.icon,
    required this.title,
    this.subtitle = '',
  });

  final Color bg;
  final Color fg;
  final Color border;
  final IconData icon;
  final String title;
  final String subtitle;

  static _VerdictStyle of(PrivacyDetectStatus status) {
    switch (status) {
      case PrivacyDetectStatus.passed:
        return const _VerdictStyle(
          bg: Color(0xFF14532D),
          fg: Color(0xFFBBF7D0),
          border: Color(0xFF22C55E),
          icon: Icons.check_circle_rounded,
          title: '检测通过',
          subtitle: 'vivo 隐私测试报告显示通过',
        );
      case PrivacyDetectStatus.failed:
        return const _VerdictStyle(
          bg: Color(0xFF7F1D1D),
          fg: Color(0xFFFECACA),
          border: Color(0xFFEF4444),
          icon: Icons.cancel_rounded,
          title: '检测失败',
          subtitle: '报告显示不通过，请查看详情',
        );
      case PrivacyDetectStatus.error:
        return const _VerdictStyle(
          bg: Color(0xFF7F1D1D),
          fg: Color(0xFFFECACA),
          border: Color(0xFFF87171),
          icon: Icons.error_rounded,
          title: '检测失败',
          subtitle: '提交流程异常，可点看详情',
        );
      case PrivacyDetectStatus.running:
        return const _VerdictStyle(
          bg: Color(0xFF78350F),
          fg: Color(0xFFFDE68A),
          border: Color(0xFFF59E0B),
          icon: Icons.hourglass_top_rounded,
          title: '检测中',
          subtitle: '已提交，可点「刷新状态」看任务列表',
        );
      case PrivacyDetectStatus.downloading:
        return const _VerdictStyle(
          bg: Color(0xFF1E3A5F),
          fg: Color(0xFFBFDBFE),
          border: Color(0xFF3B82F6),
          icon: Icons.download_rounded,
          title: '下载中',
          subtitle: '正在下载最新 APK',
        );
      case PrivacyDetectStatus.submitting:
        return const _VerdictStyle(
          bg: Color(0xFF1E3A5F),
          fg: Color(0xFFBFDBFE),
          border: Color(0xFF3B82F6),
          icon: Icons.upload_rounded,
          title: '提交中',
          subtitle: '正在提交 vivo 隐私测试',
        );
      case PrivacyDetectStatus.needLogin:
        return const _VerdictStyle(
          bg: Color(0xFF422006),
          fg: Color(0xFFFED7AA),
          border: Color(0xFFFB923C),
          icon: Icons.lock_outline_rounded,
          title: '需登录',
          subtitle: '请完成 vivo 登录 / 验证码后重试',
        );
      case PrivacyDetectStatus.idle:
        return const _VerdictStyle(
          bg: Color(0xFF1F2937),
          fg: Color(0xFFE5E7EB),
          border: Color(0xFF4B5563),
          icon: Icons.privacy_tip_outlined,
          title: '未检测',
          subtitle: '点「检测最新」或从下方列表选版本',
        );
    }
  }
}

class _SettingsTab extends StatelessWidget {
  const _SettingsTab({required this.controller});
  final PrivacyDetectController controller;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          '凭据仅存本机 SharedPreferences，不会上传 Appwrite。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: controller.zealotBaseUrlController,
          decoration: const InputDecoration(
            labelText: 'Zealot Base URL',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: controller.zealotTokenController,
          decoration: const InputDecoration(
            labelText: 'Zealot API token',
            border: OutlineInputBorder(),
          ),
          obscureText: true,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: controller.zealotChannelKeyController,
          decoration: const InputDecoration(
            labelText: 'Winner channel_key',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: controller.zealotChannelPasswordController,
          decoration: const InputDecoration(
            labelText: 'Winner 渠道访问密码',
            helperText: '渠道开启下载密码时必填；否则会下到 HTML 鉴权页而不是 APK',
            border: OutlineInputBorder(),
          ),
          obscureText: true,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: controller.packageNameController,
          decoration: const InputDecoration(
            labelText: '应用包名',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 20),
        Text('vivo 开放平台', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        TextField(
          controller: controller.vivoUserController,
          decoration: const InputDecoration(
            labelText: 'vivo 账号',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: controller.vivoPassController,
          decoration: const InputDecoration(
            labelText: 'vivo 密码',
            border: OutlineInputBorder(),
          ),
          obscureText: true,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: controller.createTestUrlController,
          decoration: const InputDecoration(
            labelText: '创建自动化任务页 URL',
            helperText:
                '默认 /vcl/#/auto-test/task/create；提交时自动追加 testModules=7',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: controller.privacyPolicyUrlController,
          decoration: const InputDecoration(
            labelText: '隐私政策链接',
            helperText: '勾选隐私测试后必填，需 http/https 开头',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: controller.firstTypeNameController,
          decoration: const InputDecoration(
            labelText: '应用一级分类',
            helperText: '如「医疗」；留空则选下拉第一项',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: controller.secondTypeNameController,
          decoration: const InputDecoration(
            labelText: '应用二级分类',
            helperText: '留空则选下拉第一项',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: controller.privacyReportUrlController,
          decoration: const InputDecoration(
            labelText: '最近提测结果页 URL',
            helperText: '默认 /vcl/#/auto-test/latest-result/result',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: controller.apkListUrlController,
          decoration: const InputDecoration(
            labelText: '测试任务列表页 URL（状态来源）',
            helperText: '默认 /vcl/#/auto-test/apk/list；进页/刷新从此取最新版本与提审状态',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton(
              onPressed: controller.openVivoCreatePage,
              child: const Text('登录 → 创建任务'),
            ),
            OutlinedButton(
              onPressed: controller.openVivoResultPage,
              child: const Text('登录 → 提测结果'),
            ),
            OutlinedButton(
              onPressed: controller.openVivoApkListPage,
              child: const Text('登录 → 任务列表'),
            ),
          ],
        ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: () => controller.saveSettings(),
          child: const Text('保存本机配置'),
        ),
      ],
    );
  }
}
