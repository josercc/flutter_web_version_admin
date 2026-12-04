import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'apkgo_cli.dart';
import 'asc_api.dart';
import 'oppo_app_info.dart';
import 'store_audit_models.dart';
import 'store_channel.dart';
import 'store_op_log.dart';
import 'store_release_config_store.dart';

typedef StoreOpLogSink = void Function(StoreOpLog log);

/// 安卓：从 Jenkins workspace / 本地目录取包后走 apkgo；iOS：ASC API。
class StoreSubmitService {
  StoreSubmitService({
    StoreReleaseConfigStore? config,
    ApkgoCli? apkgo,
    Dio? dio,
  })  : _config = config ?? StoreReleaseConfigStore.instance,
        _apkgo = apkgo ?? ApkgoCli(),
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 30),
                receiveTimeout: const Duration(minutes: 10),
              ),
            );

  final StoreReleaseConfigStore _config;
  final ApkgoCli _apkgo;
  final Dio _dio;

  void close() {
    _dio.close(force: true);
  }

  /// 从配置的 Jenkins 根地址列出 workspace，下载匹配 version+build 的渠道包。
  Future<Map<String, String>> downloadAndroidApks({
    required String version,
    required String build,
    required List<StoreChannel> channels,
    void Function(String message)? onProgress,
    StoreOpLogSink? onLog,
  }) async {
    final root = _normalizeJenkinsRoot(_config.jenkinsRoot);
    if (root.isEmpty) {
      throw StateError('请先在设置里填写 Jenkins 根地址（IP 常变）');
    }
    final jobName = _config.jenkinsJobName.trim().isEmpty
        ? 'build_winner_app_binary_2.0'
        : _config.jenkinsJobName.trim();

    void emit(
      String message, {
      StoreOpLogKind kind = StoreOpLogKind.info,
      String channelId = '',
      String channelName = '',
      String detail = '',
      double? progress,
      bool? success,
    }) {
      onProgress?.call(
        channelName.isEmpty ? message : '[$channelName] $message',
      );
      onLog?.call(
        StoreOpLog(
          kind: kind,
          message: message,
          channelId: channelId,
          channelName: channelName,
          detail: detail,
          progress: progress,
          success: success,
        ),
      );
    }

    final listUrl = '$root/job/${Uri.encodeComponent(jobName)}/ws/';
    emit('列出 Jenkins workspace', detail: listUrl, kind: StoreOpLogKind.request);
    final names = await _listWorkspaceApks(root: root, jobName: jobName);
    emit('workspace 共发现 ${names.length} 个 APK 文件');

    final wanted = <String, StoreChannel>{};
    for (final c in channels.where((e) => e.isAndroid)) {
      if (c.jenkinsChannel.isEmpty) continue;
      wanted[c.jenkinsChannel] = c;
    }

    final matched = <String, String>{}; // channelId -> file name
    for (final name in names) {
      if (!name.toLowerCase().endsWith('.apk')) continue;
      final base = name.substring(0, name.length - 4);
      final parts = base.split('_');
      if (parts.length != 3) continue;
      if (parts[1] != version || parts[2] != build) continue;
      final channel = wanted[parts[0]];
      if (channel == null) continue;
      matched[channel.id] = name;
      emit(
        '匹配到安装包 $name',
        kind: StoreOpLogKind.download,
        channelId: channel.id,
        channelName: channel.name,
      );
    }

    final missing = channels
        .where((c) => c.isAndroid && !matched.containsKey(c.id))
        .toList();
    for (final c in missing) {
      emit(
        '未找到匹配包（期望 ${c.jenkinsChannel}_${version}_$build.apk）',
        kind: StoreOpLogKind.error,
        channelId: c.id,
        channelName: c.name,
        success: false,
      );
    }

    if (matched.isEmpty) {
      throw StateError(
        'workspace 未找到匹配 APK（version=$version build=$build）。'
        '请确认 Jenkins 地址/Job/产物是否就绪。',
      );
    }

    final dir = await _downloadDir();
    emit('下载目录：${dir.path}');
    final result = <String, String>{};
    var index = 0;
    for (final entry in matched.entries) {
      index++;
      final channel = storeChannelById(entry.key);
      final channelName = channel?.name ?? entry.key;
      final fileName = entry.value;
      final url = _workspaceFileUrl(root, jobName, fileName);
      final savePath = p.join(dir.path, fileName);
      emit(
        '开始下载（$index/${matched.length}）$fileName',
        kind: StoreOpLogKind.download,
        channelId: entry.key,
        channelName: channelName,
        detail: url,
      );
      await _downloadFile(
        url: url,
        savePath: savePath,
        label: fileName,
        onProgress: (msg, progress) {
          onProgress?.call('[$channelName] $msg');
          // 中间进度只更新底部条；完成态由下方「下载完成」日志覆盖
          if (progress != null && progress < 1.0) {
            onLog?.call(
              StoreOpLog(
                kind: StoreOpLogKind.download,
                message: msg,
                channelId: entry.key,
                channelName: channelName,
                progress: progress,
              ),
            );
          }
        },
      );
      result[entry.key] = savePath;
      emit(
        '下载完成 → $savePath',
        kind: StoreOpLogKind.download,
        channelId: entry.key,
        channelName: channelName,
        progress: 1,
        success: true,
      );
    }
    emit(
      '全部下载完成：${result.length}/${channels.where((c) => c.isAndroid).length} 个渠道',
      kind: StoreOpLogKind.result,
      success: true,
    );
    return result;
  }

  /// 使用本地目录中已有 APK（命名 Channel_version_build.apk）。
  Future<Map<String, String>> resolveLocalApks({
    required String version,
    required String build,
    required List<StoreChannel> channels,
    String? directory,
    StoreOpLogSink? onLog,
  }) async {
    final dirPath = (directory ?? _config.localApkDir).trim();
    if (dirPath.isEmpty) {
      throw StateError('本地 APK 目录为空');
    }
    final dir = Directory(dirPath);
    if (!dir.existsSync()) {
      throw StateError('本地目录不存在: $dirPath');
    }

    onLog?.call(
      StoreOpLog(
        kind: StoreOpLogKind.info,
        message: '扫描本地目录 $dirPath',
        detail: '期望命名：渠道_${version}_$build.apk',
      ),
    );

    final byJenkins = {
      for (final c in channels.where((e) => e.isAndroid))
        if (c.jenkinsChannel.isNotEmpty) c.jenkinsChannel: c,
    };
    final result = <String, String>{};
    for (final f in dir.listSync().whereType<File>()) {
      final name = p.basename(f.path);
      if (!name.toLowerCase().endsWith('.apk')) continue;
      final base = name.substring(0, name.length - 4);
      final parts = base.split('_');
      if (parts.length != 3) continue;
      if (parts[1] != version || parts[2] != build) continue;
      final channel = byJenkins[parts[0]];
      if (channel == null) continue;
      result[channel.id] = f.path;
      onLog?.call(
        StoreOpLog(
          kind: StoreOpLogKind.download,
          message: '匹配到 $name',
          channelId: channel.id,
          channelName: channel.name,
          detail: f.path,
          success: true,
        ),
      );
    }
    for (final c in channels.where((e) => e.isAndroid)) {
      if (result.containsKey(c.id)) continue;
      onLog?.call(
        StoreOpLog(
          kind: StoreOpLogKind.error,
          message: '未找到 ${c.jenkinsChannel}_${version}_$build.apk',
          channelId: c.id,
          channelName: c.name,
          success: false,
        ),
      );
    }
    if (result.isEmpty) {
      throw StateError('本地目录未找到匹配 APK');
    }
    onLog?.call(
      StoreOpLog(
        kind: StoreOpLogKind.result,
        message: '本地匹配完成 ${result.length} 个包',
        success: true,
      ),
    );
    return result;
  }

  Future<List<StoreSubmitResult>> submitAndroid({
    required List<StoreChannel> channels,
    required Map<String, String> apkByChannelId,
    String updateDesc = '',
    /// 传给 apkgo `--release-time` 的 RFC3339 字符串；空则立即发布。
    String releaseTime = '',
    bool dryRun = false,
    ApkgoCancelToken? cancelToken,
    void Function(String message)? onProgress,
    StoreOpLogSink? onLog,
  }) async {
    void emitStatus(String message) => onProgress?.call(message);

    final available = await _apkgo.isAvailable();
    if (!available) {
      onLog?.call(
        StoreOpLog(
          kind: StoreOpLogKind.error,
          message: '未找到 apkgo，请先安装并配置商店 API',
          success: false,
        ),
      );
      return [
        for (final c in channels.where((e) => e.isAndroid))
          StoreSubmitResult(
            channelId: c.id,
            channelName: c.name,
            success: false,
            message: '未找到 apkgo，请先安装并配置商店 API',
          ),
      ];
    }

    final androidChannels = channels.where((e) => e.isAndroid).toList();
    onLog?.call(
      StoreOpLog(
        kind: StoreOpLogKind.info,
        message:
            '开始一键提审 ${androidChannels.length} 个渠道${dryRun ? '（dry-run）' : ''}',
        detail: releaseTime.trim().isEmpty
            ? '立即发布'
            : '定时发布 $releaseTime',
      ),
    );

    final resolvedUpdateDesc = await _resolveAndroidUpdateDesc(
      channels: androidChannels,
      updateDesc: updateDesc,
      onLog: onLog,
    );

    final results = <StoreSubmitResult>[];
    var cancelled = false;
    var index = 0;
    for (final channel in androidChannels) {
      index++;
      if (cancelToken?.isCancelled == true) {
        cancelled = true;
        _appendCancelledRemaining(
          results: results,
          onLog: onLog,
          remaining: androidChannels.sublist(index - 1),
        );
        break;
      }
      final apk = apkByChannelId[channel.id];
      if (apk == null || apk.isEmpty) {
        onLog?.call(
          StoreOpLog(
            kind: StoreOpLogKind.error,
            message: '缺少 APK，已跳过',
            channelId: channel.id,
            channelName: channel.name,
            success: false,
          ),
        );
        results.add(
          StoreSubmitResult(
            channelId: channel.id,
            channelName: channel.name,
            success: false,
            message: '缺少 APK',
          ),
        );
        continue;
      }
      final scheduleHint =
          releaseTime.trim().isEmpty ? '' : '（定时 $releaseTime）';
      emitStatus(
        '提审 ${channel.name}（$index/${androidChannels.length}）$scheduleHint …',
      );
      onLog?.call(
        StoreOpLog(
          kind: StoreOpLogKind.upload,
          message: '开始提审$scheduleHint',
          channelId: channel.id,
          channelName: channel.name,
          detail: apk,
        ),
      );

      // 节流上传字节日志，避免刷屏
      var lastBytesLog = DateTime.fromMillisecondsSinceEpoch(0);
      try {
        final out = await _apkgo.upload(
          store: channel.apkgoStore,
          apkPath: apk,
          updateDesc: resolvedUpdateDesc,
          releaseTime: releaseTime,
          dryRun: dryRun,
          cancelToken: cancelToken,
          onEvent: (event) {
            if (event.type == 'bytes') {
              final now = DateTime.now();
              final done = (event.progress ?? 0) >= 0.999;
              if (!done &&
                  now.difference(lastBytesLog) <
                      const Duration(milliseconds: 400)) {
                // 仅刷新底部状态/进度条，不写日志
                emitStatus('[${channel.name}] ${event.message}');
                return;
              }
              lastBytesLog = now;
              emitStatus('[${channel.name}] ${event.message}');
              // 仍回调一次带 progress 的 log，供控制器更新进度条（不会进列表）
              final log = _logFromApkgoEvent(
                channel: channel,
                event: event,
              );
              if (log != null) onLog?.call(log);
              return;
            }
            if (event.type == 'phase') {
              emitStatus('[${channel.name}] ${event.message}');
            }
            final log = _logFromApkgoEvent(
              channel: channel,
              event: event,
            );
            if (log == null) return;
            onLog?.call(log);
          },
        );

        final summary = _summarizeUpload(out, dryRun: dryRun);
        // 提审结果区只展示摘要；勿把 progress-stream 的 bytes NDJSON 整段塞进 UI
        final uiDetail = out.ok
            ? ''
            : (summary.isNotEmpty
                ? summary
                : _sanitizeUploadOutput(out.combined));
        results.add(
          StoreSubmitResult(
            channelId: channel.id,
            channelName: channel.name,
            success: out.ok,
            apkPath: apk,
            message: out.ok
                ? (dryRun
                    ? 'dry-run 通过$scheduleHint'
                    : '已提交$scheduleHint')
                : (summary.isEmpty ? '提交失败' : summary),
            detail: uiDetail,
          ),
        );
        onLog?.call(
          StoreOpLog(
            kind: out.ok ? StoreOpLogKind.result : StoreOpLogKind.error,
            message: out.ok
                ? (dryRun ? 'dry-run 通过' : '提审成功')
                : '提审失败',
            channelId: channel.id,
            channelName: channel.name,
            detail: summary.isNotEmpty
                ? summary
                : _sanitizeUploadOutput(out.combined),
            success: out.ok,
            progress: out.ok ? 1 : null,
          ),
        );
      } on ApkgoCancelledException catch (e) {
        cancelled = true;
        results.add(
          StoreSubmitResult(
            channelId: channel.id,
            channelName: channel.name,
            success: false,
            apkPath: apk,
            message: e.message,
          ),
        );
        onLog?.call(
          StoreOpLog(
            kind: StoreOpLogKind.error,
            message: e.message,
            channelId: channel.id,
            channelName: channel.name,
            success: false,
          ),
        );
        _appendCancelledRemaining(
          results: results,
          onLog: onLog,
          remaining: androidChannels.sublist(index),
        );
        break;
      } catch (e) {
        results.add(
          StoreSubmitResult(
            channelId: channel.id,
            channelName: channel.name,
            success: false,
            apkPath: apk,
            message: '$e',
          ),
        );
        onLog?.call(
          StoreOpLog(
            kind: StoreOpLogKind.error,
            message: '提审异常：$e',
            channelId: channel.id,
            channelName: channel.name,
            success: false,
          ),
        );
      }
    }

    final okCount = results.where((e) => e.success).length;
    onLog?.call(
      StoreOpLog(
        kind: StoreOpLogKind.result,
        message: cancelled
            ? '提审已取消：成功 $okCount/${results.length}'
            : '提审结束：成功 $okCount/${results.length}',
        success: !cancelled && okCount == results.length,
      ),
    );
    return results;
  }

  void _appendCancelledRemaining({
    required List<StoreSubmitResult> results,
    required StoreOpLogSink? onLog,
    required List<StoreChannel> remaining,
  }) {
    for (final channel in remaining) {
      results.add(
        StoreSubmitResult(
          channelId: channel.id,
          channelName: channel.name,
          success: false,
          message: '已取消，未开始',
        ),
      );
      onLog?.call(
        StoreOpLog(
          kind: StoreOpLogKind.info,
          message: '已取消，未开始',
          channelId: channel.id,
          channelName: channel.name,
          success: false,
        ),
      );
    }
  }

  /// 解析安卓更新说明：优先用表单；OPPO 为空时从上个线上版本回填 `update_desc`。
  Future<String> _resolveAndroidUpdateDesc({
    required List<StoreChannel> channels,
    required String updateDesc,
    StoreOpLogSink? onLog,
  }) async {
    final typed = updateDesc.trim();
    if (typed.isNotEmpty) return typed;

    final oppo = channels.cast<StoreChannel?>().firstWhere(
          (c) => c?.apkgoStore == 'oppo',
          orElse: () => null,
        );
    if (oppo == null) return '';

    final creds = _config.credentialsFor(oppo.id);
    final clientId = (creds['client_id'] ?? '').trim();
    final clientSecret = (creds['client_secret'] ?? '').trim();
    final packageName = _config.packageName.trim();
    if (clientId.isEmpty || clientSecret.isEmpty || packageName.isEmpty) {
      onLog?.call(
        StoreOpLog(
          kind: StoreOpLogKind.info,
          message: '更新说明为空，且无法查询 OPPO 上一版本（缺凭证或包名）',
          channelId: oppo.id,
          channelName: oppo.name,
        ),
      );
      return '';
    }

    onLog?.call(
      StoreOpLog(
        kind: StoreOpLogKind.info,
        message: '更新说明为空，正在从 OPPO 上一版本回填版本说明…',
        channelId: oppo.id,
        channelName: oppo.name,
      ),
    );
    try {
      final detail = await OppoAppInfo(dio: _dio).fetch(
        clientId: clientId,
        clientSecret: clientSecret,
        packageName: packageName,
      );
      final fromPrev = detail?.updateDesc.trim() ?? '';
      if (fromPrev.isEmpty) {
        onLog?.call(
          StoreOpLog(
            kind: StoreOpLogKind.info,
            message: 'OPPO 上一版本也没有版本说明，请手动填写「更新说明」',
            channelId: oppo.id,
            channelName: oppo.name,
            detail: detail?.versionName.isNotEmpty == true
                ? '线上 ${detail!.versionName}'
                : '',
          ),
        );
        return '';
      }
      onLog?.call(
        StoreOpLog(
          kind: StoreOpLogKind.info,
          message:
              '已沿用 OPPO 线上 ${detail!.versionName.isEmpty ? '版本' : detail.versionName} 的版本说明',
          channelId: oppo.id,
          channelName: oppo.name,
          detail: fromPrev,
          success: true,
        ),
      );
      return fromPrev;
    } catch (e) {
      onLog?.call(
        StoreOpLog(
          kind: StoreOpLogKind.error,
          message: '回填 OPPO 版本说明失败：$e',
          channelId: oppo.id,
          channelName: oppo.name,
          success: false,
        ),
      );
      return '';
    }
  }

  StoreOpLog? _logFromApkgoEvent({
    required StoreChannel channel,
    required ApkgoProgressEvent event,
  }) {
    switch (event.type) {
      case 'cli':
        return StoreOpLog(
          kind: StoreOpLogKind.request,
          message: '调用 apkgo',
          channelId: channel.id,
          channelName: channel.name,
          detail: event.message,
        );
      case 'http':
        return StoreOpLog(
          kind: StoreOpLogKind.request,
          message: event.message,
          channelId: channel.id,
          channelName: channel.name,
          detail: event.raw == null ? '' : const JsonEncoder.withIndent('  ').convert(event.raw),
          success: event.success,
        );
      case 'verbose':
        // 过滤过吵的进度条字符
        final msg = event.message.trim();
        if (msg.isEmpty) return null;
        if (RegExp(r'^[\s\W\d%]+$').hasMatch(msg) && msg.length < 8) {
          return null;
        }
        return StoreOpLog(
          kind: StoreOpLogKind.info,
          message: msg,
          channelId: channel.id,
          channelName: channel.name,
        );
      case 'phase':
      case 'start':
      case 'total':
        return StoreOpLog(
          kind: StoreOpLogKind.phase,
          message: event.message,
          channelId: channel.id,
          channelName: channel.name,
        );
      case 'bytes':
        return StoreOpLog(
          kind: StoreOpLogKind.upload,
          message: event.message,
          channelId: channel.id,
          channelName: channel.name,
          progress: event.progress,
        );
      case 'result':
        return StoreOpLog(
          kind: event.success == true
              ? StoreOpLogKind.result
              : StoreOpLogKind.error,
          message: event.message,
          channelId: channel.id,
          channelName: channel.name,
          success: event.success,
          progress: event.success == true ? 1 : null,
        );
      case 'done':
        return StoreOpLog(
          kind: StoreOpLogKind.phase,
          message: event.message,
          channelId: channel.id,
          channelName: channel.name,
        );
      case 'stdout':
      case 'json':
        return StoreOpLog(
          kind: StoreOpLogKind.info,
          message: event.message,
          channelId: channel.id,
          channelName: channel.name,
        );
      default:
        if (event.message.isEmpty) return null;
        return StoreOpLog(
          kind: StoreOpLogKind.info,
          message: event.message,
          channelId: channel.id,
          channelName: channel.name,
        );
    }
  }

  String _summarizeUpload(ApkgoRunOutput out, {required bool dryRun}) {
    final root = _tryParseUploadJson(out.stdout);
    if (root == null) {
      final cleaned = _sanitizeUploadOutput(out.combined);
      if (cleaned.isEmpty) return '';
      if (cleaned.length <= 240) return cleaned;
      return '${cleaned.substring(0, 240)}…';
    }
    final type = '${root['type'] ?? ''}'.trim();
    // --progress-stream 的 result 事件
    if (type == 'result') {
      final ok = root['success'] == true;
      final category = '${root['category'] ?? ''}'.trim();
      final err = '${root['error'] ?? ''}'.trim();
      final ms = root['duration_ms'];
      return [
        ok ? (dryRun ? 'dry-run 通过' : '成功') : '失败',
        if (category.isNotEmpty) category,
        if (ms != null) '${ms}ms',
        if (err.isNotEmpty) err,
      ].join(' · ');
    }
    final results = root['results'];
    if (results is List && results.isNotEmpty) {
      final first = results.first;
      if (first is Map) {
        final m = Map<String, dynamic>.from(first);
        final ok = m['success'] == true;
        final category = '${m['category'] ?? ''}'.trim();
        final err = '${m['error'] ?? ''}'.trim();
        final ms = m['duration_ms'];
        return [
          ok ? (dryRun ? 'dry-run 通过' : '成功') : '失败',
          if (category.isNotEmpty) category,
          if (ms != null) '${ms}ms',
          if (err.isNotEmpty) err,
        ].join(' · ');
      }
    }
    if (root['error'] != null) return '${root['error']}';
    return '';
  }

  /// 去掉 progress-stream 的高频 bytes 行，避免提审结果区刷屏。
  String _sanitizeUploadOutput(String raw) {
    final kept = <String>[];
    for (final line in raw.split('\n')) {
      final s = line.trim();
      if (s.isEmpty) continue;
      try {
        final v = jsonDecode(s);
        if (v is Map) {
          final type = '${v['type'] ?? ''}'.trim();
          // bytes 是逐块进度；start/total 也偏原始，过程日志里已有可读版
          if (type == 'bytes' ||
              type == 'start' ||
              type == 'total' ||
              type == 'done') {
            continue;
          }
          if (type == 'phase') {
            final phase = '${v['phase'] ?? ''}'.trim();
            if (phase.isNotEmpty) {
              kept.add(phase);
            }
            continue;
          }
          if (type == 'result') {
            final ok = v['success'] == true;
            final err = '${v['error'] ?? ''}'.trim();
            kept.add(ok ? '上传成功' : (err.isEmpty ? '上传失败' : err));
            continue;
          }
        }
      } catch (_) {
        // 非 JSON 行保留（stderr 等）
      }
      kept.add(s);
    }
    final text = kept.join('\n').trim();
    if (text.length <= 800) return text;
    return '${text.substring(0, 800)}…';
  }

  Map<String, dynamic>? _tryParseUploadJson(String stdout) {
    final t = stdout.trim();
    if (t.isEmpty) return null;
    // progress-stream：优先找 result；否则退回任意可解析对象（跳过 bytes）
    Map<String, dynamic>? fallback;
    for (final line in t.split('\n').reversed) {
      final s = line.trim();
      if (s.isEmpty) continue;
      try {
        final v = jsonDecode(s);
        final map = v is Map<String, dynamic>
            ? v
            : (v is Map ? Map<String, dynamic>.from(v) : null);
        if (map == null) continue;
        final type = '${map['type'] ?? ''}'.trim();
        if (type == 'bytes') continue;
        if (type == 'result' || map.containsKey('results')) return map;
        fallback ??= map;
      } catch (_) {}
    }
    return fallback;
  }

  /// [versionString] 来自 TestFlight Build 的 marketing version；
  /// 若 ASC 尚无同号可提审 Version，会自动创建后再绑包送审。
  /// [versionId] 可选，指定已有可编辑 Version 时优先使用。
  Future<StoreSubmitResult> submitIos({
    required String buildId,
    required String versionString,
    String versionId = '',
    required String whatsNew,
    StoreOpLogSink? onLog,
  }) async {
    final channel = storeChannelById('appstore')!;
    void log(
      StoreOpLogKind kind,
      String message, {
      String detail = '',
      bool? success,
    }) {
      onLog?.call(
        StoreOpLog(
          kind: kind,
          message: message,
          channelId: channel.id,
          channelName: channel.name,
          detail: detail,
          success: success,
        ),
      );
    }

    final api = AscApi(
      keyId: _config.ascKeyId,
      issuerId: _config.ascIssuerId,
      privateKeyPath: _config.ascPrivateKeyPath,
      appId: _config.ascAppId,
    );
    if (!api.isConfigured) {
      log(StoreOpLogKind.error, 'ASC 未配置', success: false);
      return StoreSubmitResult(
        channelId: channel.id,
        channelName: channel.name,
        success: false,
        message: 'ASC 未配置',
      );
    }
    try {
      log(
        StoreOpLogKind.phase,
        '解析/创建 Version $versionString',
        detail: versionId.isEmpty ? '将自动确保可编辑 Version' : '优先使用 $versionId',
      );
      final resolvedVersionId = await api.ensureEditableVersionId(
        versionString: versionString,
        preferredVersionId: versionId,
      );
      log(
        StoreOpLogKind.request,
        '绑定 Build 并提交审核',
        detail: 'versionId=$resolvedVersionId · buildId=$buildId',
      );
      await api.attachBuildAndSubmit(
        versionId: resolvedVersionId,
        buildId: buildId,
        whatsNew: whatsNew,
      );
      final createdHint = versionId.trim().isEmpty ||
              versionId.trim() != resolvedVersionId
          ? '（Version $versionString → $resolvedVersionId）'
          : '';
      log(
        StoreOpLogKind.result,
        '已提交审核$createdHint',
        success: true,
      );
      return StoreSubmitResult(
        channelId: channel.id,
        channelName: channel.name,
        success: true,
        message: '已提交审核$createdHint',
      );
    } catch (e) {
      final msg = AscApi.formatError(e);
      log(StoreOpLogKind.error, msg, success: false);
      return StoreSubmitResult(
        channelId: channel.id,
        channelName: channel.name,
        success: false,
        message: msg,
      );
    }
  }

  AscApi _ascOrThrow() {
    final api = AscApi(
      keyId: _config.ascKeyId,
      issuerId: _config.ascIssuerId,
      privateKeyPath: _config.ascPrivateKeyPath,
      appId: _config.ascAppId,
    );
    if (!api.isConfigured) {
      throw StateError('ASC 未配置');
    }
    return api;
  }

  Future<List<Map<String, dynamic>>> listIosBuilds({
    String? marketingVersion,
    List<String> processingStates = const ['VALID'],
    int limit = 200,
  }) async {
    return _ascOrThrow().listValidBuilds(
      marketingVersion: marketingVersion,
      processingStates: processingStates,
      limit: limit,
    );
  }

  /// 下拉用：默认拉全量（含已上架历史），可提审项会排在前面。
  /// [editableOnly] 为 true 时仍只返回可绑包/提审状态。
  Future<List<Map<String, dynamic>>> listIosVersions({
    bool editableOnly = false,
    int limit = 100,
  }) async {
    final body = await _ascOrThrow().getAppStoreVersions(
      editableOnly: editableOnly,
      limit: limit,
    );
    final data = body['data'];
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> createIosVersion(String versionString) {
    return _ascOrThrow().createAppStoreVersion(versionString);
  }

  Future<List<String>> _listWorkspaceApks({
    required String root,
    required String jobName,
  }) async {
    final encodedJob = Uri.encodeComponent(jobName);
    final url = '$root/job/$encodedJob/ws/';
    final resp = await _dio.get<List<int>>(
      url,
      options: Options(
        headers: _authHeaders(),
        responseType: ResponseType.bytes,
        validateStatus: (s) => s != null && s < 500,
      ),
    );
    if (resp.statusCode == 401 || resp.statusCode == 403) {
      throw StateError('Jenkins 鉴权失败，请检查用户名/密码');
    }
    if (resp.statusCode != null && resp.statusCode! >= 400) {
      throw StateError('列出 workspace 失败 HTTP ${resp.statusCode}');
    }
    final html = utf8.decode(resp.data ?? const [], allowMalformed: true);
    final names = <String>{};
    final hrefRe = RegExp(r'href="([^"]+\.apk)"', caseSensitive: false);
    for (final m in hrefRe.allMatches(html)) {
      final href = m.group(1)!;
      names.add(href.split('/').last.split('?').first);
    }
    // Agent / *plain* JSON 形态兜底
    if (names.isEmpty && html.trimLeft().startsWith('{')) {
      try {
        final map = jsonDecode(html) as Map<String, dynamic>;
        final files = map['files'];
        if (files is List) {
          for (final f in files) {
            final name = f is Map ? '${f['name'] ?? ''}' : '$f';
            if (name.toLowerCase().endsWith('.apk')) names.add(name);
          }
        }
      } catch (_) {}
    }
    return names.toList(growable: false);
  }

  Future<void> _downloadFile({
    required String url,
    required String savePath,
    String? label,
    void Function(String message, double? progress)? onProgress,
  }) async {
    final prefix = label == null || label.isEmpty ? '下载中' : '下载 $label';
    var lastEmit = DateTime.fromMillisecondsSinceEpoch(0);
    await _dio.download(
      url,
      savePath,
      options: Options(headers: _authHeaders()),
      onReceiveProgress: (received, total) {
        final now = DateTime.now();
        final done = total > 0 && received >= total;
        // 节流，避免 Obx 过频刷新；完成时强制刷一次
        if (!done &&
            now.difference(lastEmit) < const Duration(milliseconds: 200)) {
          return;
        }
        lastEmit = now;
        if (total > 0) {
          final pct = (received * 100 / total).clamp(0, 100).toStringAsFixed(0);
          final progress = (received / total).clamp(0.0, 1.0);
          onProgress?.call(
            '$prefix $pct% (${_fmtBytes(received)} / ${_fmtBytes(total)})',
            progress,
          );
        } else {
          onProgress?.call('$prefix ${_fmtBytes(received)}', null);
        }
      },
    );
  }

  static String _fmtBytes(int n) {
    if (n < 1024) return '$n B';
    if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
    return '${(n / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Map<String, String> _authHeaders() {
    final user = _config.jenkinsUser.trim();
    final pass = _config.jenkinsPassword;
    if (user.isEmpty) return const {};
    final token = base64Encode(utf8.encode('$user:$pass'));
    return {'Authorization': 'Basic $token'};
  }

  String _workspaceFileUrl(String root, String jobName, String fileName) {
    final encodedJob = Uri.encodeComponent(jobName);
    final encodedFile = fileName.split('/').map(Uri.encodeComponent).join('/');
    return '$root/job/$encodedJob/ws/$encodedFile';
  }

  String _normalizeJenkinsRoot(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return '';
    if (!s.startsWith('http://') && !s.startsWith('https://')) {
      s = 'http://$s';
    }
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  Future<Directory> _downloadDir() async {
    if (_config.localApkDir.trim().isNotEmpty) {
      final d = Directory(_config.localApkDir.trim());
      if (!d.existsSync()) d.createSync(recursive: true);
      return d;
    }
    final downloads = await getDownloadsDirectory();
    final base = downloads ?? await getApplicationSupportDirectory();
    final d = Directory(p.join(base.path, 'store_release'));
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }
}
