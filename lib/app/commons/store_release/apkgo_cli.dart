import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'store_release_config_store.dart';

/// 用户取消 apkgo 上传时抛出。
class ApkgoCancelledException implements Exception {
  ApkgoCancelledException([this.message = '已取消上传']);

  final String message;

  @override
  String toString() => message;
}

/// 可取消的 apkgo 进程令牌；[cancel] 会杀掉当前绑定的子进程。
class ApkgoCancelToken {
  bool _cancelled = false;
  void Function()? _onCancel;

  bool get isCancelled => _cancelled;

  void cancel([String reason = '已取消上传']) {
    if (_cancelled) return;
    _cancelled = true;
    final cb = _onCancel;
    _onCancel = null;
    cb?.call();
  }

  /// 绑定当前可杀进程；若已取消则立即触发。
  void bind(void Function() onCancel) {
    if (_cancelled) {
      onCancel();
      return;
    }
    _onCancel = onCancel;
  }

  void unbind() {
    _onCancel = null;
  }

  void throwIfCancelled() {
    if (_cancelled) throw ApkgoCancelledException();
  }
}

/// 封装 apkgo CLI（需本机已安装；商店凭证由设置页写入 apkgo.yaml）。
class ApkgoCli {
  ApkgoCli({String? bin, String? configPath})
      : _binOverride = bin,
        _configPathOverride = configPath;

  /// apkgo 默认 `-t 10m`，大包/慢网（vivo、魅族等）易触发 context deadline。
  /// 与进程超时对齐，统一给足上传时间。
  static const Duration uploadTimeout = Duration(minutes: 60);

  final String? _binOverride;
  final String? _configPathOverride;

  String get bin {
    final o = _binOverride?.trim();
    if (o != null && o.isNotEmpty) return o;
    final fromConfig = StoreReleaseConfigStore.instance.apkgoBin.trim();
    return fromConfig.isEmpty ? 'apkgo' : fromConfig;
  }

  String? get configPath {
    final o = _configPathOverride?.trim();
    if (o != null && o.isNotEmpty) return o;
    final fromConfig = StoreReleaseConfigStore.instance.apkgoConfigPath.trim();
    return fromConfig.isEmpty ? null : fromConfig;
  }

  Future<bool> isAvailable() async {
    try {
      final r = await Process.run(bin, ['version']);
      if (r.exitCode == 0) return true;
    } catch (_) {}
    try {
      final r = await Process.run(bin, ['--help']);
      return r.exitCode == 0 || '${r.stdout}${r.stderr}'.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// 查询单个商店审核状态。
  ///
  /// apkgo ≥4.x 默认 `-o json`，结构为：
  /// `{ "package": "...", "stores": [ { "store", "state", "detail",
  ///   "version_name", "live_version_name", "error", ... } ] }`
  /// 旧参数 `--json` 已失效（会返回 unknown flag），不可再使用。
  Future<ApkgoAuditOutput> audit({
    required String store,
    String? packageName,
  }) async {
    final args = <String>[
      ..._configArgs(),
      '-o',
      'json',
      'audit',
      '-s',
      store,
    ];
    if (packageName != null && packageName.isNotEmpty) {
      args.addAll(['--package', packageName]);
    }

    final r = await _run(args);
    final raw = '${r.stdout}'.trim().isNotEmpty
        ? '${r.stdout}'.trim()
        : '${r.stderr}'.trim();
    final root = _tryParseJson(raw);
    final entry = _extractStoreEntry(root, store);

    // 顶层 CLI 错误（如参数错误）
    if (entry == null && root != null && root['error'] != null) {
      return ApkgoAuditOutput(
        ok: false,
        raw: raw,
        parsed: Map<String, dynamic>.from(root),
        exitCode: r.exitCode,
      );
    }

    return ApkgoAuditOutput(
      ok: r.exitCode == 0 &&
          entry != null &&
          '${entry['error'] ?? ''}'.trim().isEmpty,
      raw: raw,
      parsed: entry,
      exitCode: r.exitCode,
    );
  }

  /// 上传到指定商店；优先走 `--progress-stream` 实时进度，并写 http-trace。
  ///
  /// [cancelToken] 可在上传中途杀掉 apkgo 子进程；取消后抛 [ApkgoCancelledException]。
  Future<ApkgoRunOutput> upload({
    required String store,
    required String apkPath,
    String? updateDesc,
    /// RFC3339（须带时区），如 `2026-06-20T10:00:00+08:00`。
    String? releaseTime,
    bool dryRun = false,
    ApkgoCancelToken? cancelToken,
    void Function(ApkgoProgressEvent event)? onEvent,
  }) async {
    cancelToken?.throwIfCancelled();
    final tracePath = await _newTracePath(store);
    final args = _uploadArgs(
      store: store,
      apkPath: apkPath,
      updateDesc: updateDesc,
      releaseTime: releaseTime,
      dryRun: dryRun,
      progressStream: true,
      httpTracePath: tracePath,
    );

    onEvent?.call(
      ApkgoProgressEvent(
        type: 'cli',
        store: store,
        message: '执行: $bin ${args.join(' ')}',
      ),
    );

    try {
      final out = await _runStreaming(
        args,
        timeout: uploadTimeout,
        cancelToken: cancelToken,
        onStdoutLine: (line) => _handleProgressLine(line, store, onEvent),
        onStderrLine: (line) {
          final t = line.trim();
          if (t.isEmpty) return;
          onEvent?.call(
            ApkgoProgressEvent(
              type: 'verbose',
              store: store,
              message: t,
            ),
          );
        },
      );

      // 若 CLI 不认识 --progress-stream，回退到普通 upload。
      if (_looksLikeUnknownFlag(out.combined, 'progress-stream') ||
          _looksLikeUnknownFlag(out.combined, 'http-trace')) {
        onEvent?.call(
          ApkgoProgressEvent(
            type: 'phase',
            store: store,
            phase: 'fallback',
            message: '当前 apkgo 不支持进度流，改用普通上传',
          ),
        );
        return _uploadLegacy(
          store: store,
          apkPath: apkPath,
          updateDesc: updateDesc,
          releaseTime: releaseTime,
          dryRun: dryRun,
          cancelToken: cancelToken,
          onEvent: onEvent,
        );
      }

      final traces = await _readHttpTrace(tracePath);
      for (final t in traces) {
        onEvent?.call(t);
      }

      return out.copyWith(httpTracePath: tracePath);
    } on ApkgoCancelledException {
      rethrow;
    } catch (e) {
      // 启动失败等：再试一次无进度流参数
      if ('$e'.contains('progress-stream') || '$e'.contains('http-trace')) {
        return _uploadLegacy(
          store: store,
          apkPath: apkPath,
          updateDesc: updateDesc,
          releaseTime: releaseTime,
          dryRun: dryRun,
          cancelToken: cancelToken,
          onEvent: onEvent,
        );
      }
      rethrow;
    }
  }

  Future<ApkgoRunOutput> _uploadLegacy({
    required String store,
    required String apkPath,
    String? updateDesc,
    String? releaseTime,
    bool dryRun = false,
    ApkgoCancelToken? cancelToken,
    void Function(ApkgoProgressEvent event)? onEvent,
  }) async {
    final args = _uploadArgs(
      store: store,
      apkPath: apkPath,
      updateDesc: updateDesc,
      releaseTime: releaseTime,
      dryRun: dryRun,
      progressStream: false,
      httpTracePath: null,
    );
    onEvent?.call(
      ApkgoProgressEvent(
        type: 'cli',
        store: store,
        message: '执行: $bin ${args.join(' ')}',
      ),
    );
    final r = await _run(args, timeout: uploadTimeout, cancelToken: cancelToken);
    return ApkgoRunOutput(
      ok: r.exitCode == 0,
      exitCode: r.exitCode,
      stdout: '${r.stdout}'.trim(),
      stderr: '${r.stderr}'.trim(),
    );
  }

  List<String> _uploadArgs({
    required String store,
    required String apkPath,
    String? updateDesc,
    String? releaseTime,
    required bool dryRun,
    required bool progressStream,
    String? httpTracePath,
  }) {
    final args = <String>[
      ..._configArgs(),
      // 全局旗标须在子命令前；覆盖 apkgo 默认 10m。
      '-t',
      '${uploadTimeout.inMinutes}m',
      if (progressStream) ...['-v'],
      if (httpTracePath != null && httpTracePath.isNotEmpty)
        ...['--http-trace', httpTracePath],
      'upload',
      '-s',
      store,
      '-f',
      apkPath,
    ];
    if (updateDesc != null && updateDesc.trim().isNotEmpty) {
      // apkgo ≥4.x 用 --notes 作为各店 release notes（OPPO 对应 update_desc）。
      args.addAll(['--notes', updateDesc.trim()]);
    }
    final rt = releaseTime?.trim() ?? '';
    if (rt.isNotEmpty) {
      args.addAll(['--release-time', rt]);
    }
    if (dryRun) args.add('--dry-run');
    if (progressStream) args.add('--progress-stream');
    return args;
  }

  void _handleProgressLine(
    String line,
    String store,
    void Function(ApkgoProgressEvent event)? onEvent,
  ) {
    final t = line.trim();
    if (t.isEmpty) return;
    final map = _tryParseJson(t);
    if (map == null) {
      onEvent?.call(
        ApkgoProgressEvent(type: 'stdout', store: store, message: t),
      );
      return;
    }
    final type = '${map['type'] ?? ''}'.trim();
    final eventStore = '${map['store'] ?? store}'.trim();
    switch (type) {
      case 'start':
        final apk = map['apk'];
        var apkHint = '';
        if (apk is Map) {
          final ver = '${apk['version_name'] ?? ''}'.trim();
          final code = '${apk['version_code'] ?? ''}'.trim();
          final pkg = '${apk['package'] ?? ''}'.trim();
          apkHint = [
            if (pkg.isNotEmpty) pkg,
            if (ver.isNotEmpty) 'v$ver',
            if (code.isNotEmpty) '($code)',
          ].join(' ');
        }
        onEvent?.call(
          ApkgoProgressEvent(
            type: type,
            store: eventStore,
            message: apkHint.isEmpty ? '开始上传' : '开始上传 $apkHint',
            raw: map,
          ),
        );
      case 'phase':
        final phase = '${map['phase'] ?? ''}'.trim();
        onEvent?.call(
          ApkgoProgressEvent(
            type: type,
            store: eventStore,
            phase: phase,
            message: _phaseLabel(phase),
            raw: map,
          ),
        );
      case 'total':
        final total = _asInt(map['total_bytes'] ?? map['total']);
        onEvent?.call(
          ApkgoProgressEvent(
            type: type,
            store: eventStore,
            total: total,
            message: total != null ? '待上传 ${_fmtBytes(total)}' : '已确定上传大小',
            raw: map,
          ),
        );
      case 'bytes':
        final sent = _asInt(map['sent']);
        final total = _asInt(map['total']);
        double? progress;
        String msg;
        if (sent != null && total != null && total > 0) {
          progress = (sent / total).clamp(0.0, 1.0);
          final pct = (progress * 100).toStringAsFixed(0);
          msg =
              '上传中 $pct%（${_fmtBytes(sent)} / ${_fmtBytes(total)}）';
        } else if (sent != null) {
          msg = '上传中 ${_fmtBytes(sent)}';
        } else {
          msg = '上传中…';
        }
        onEvent?.call(
          ApkgoProgressEvent(
            type: type,
            store: eventStore,
            sent: sent,
            total: total,
            progress: progress,
            message: msg,
            raw: map,
          ),
        );
      case 'result':
        final success = map['success'] == true;
        final err = '${map['error'] ?? ''}'.trim();
        final category = '${map['category'] ?? ''}'.trim();
        final ms = _asInt(map['duration_ms']);
        final parts = <String>[
          success ? '上传成功' : '上传失败',
          if (category.isNotEmpty) '[$category]',
          if (ms != null) '${(ms / 1000).toStringAsFixed(1)}s',
          if (err.isNotEmpty) err,
        ];
        onEvent?.call(
          ApkgoProgressEvent(
            type: type,
            store: eventStore,
            success: success,
            category: category,
            error: err,
            message: parts.join(' · '),
            raw: map,
          ),
        );
      case 'done':
        onEvent?.call(
          ApkgoProgressEvent(
            type: type,
            store: eventStore,
            message: 'apkgo 流程结束',
            raw: map,
          ),
        );
      default:
        onEvent?.call(
          ApkgoProgressEvent(
            type: type.isEmpty ? 'json' : type,
            store: eventStore,
            message: t,
            raw: map,
          ),
        );
    }
  }

  static String _phaseLabel(String phase) {
    switch (phase) {
      case 'auth':
        return '鉴权中';
      case 'uploading':
        return '正在上传安装包';
      case 'submitting':
        return '正在提交审核';
      case 'validating':
      case 'validate':
        return '校验安装包';
      case 'preparing':
        return '准备上传';
      case 'fallback':
        return '兼容模式上传';
      default:
        return phase.isEmpty ? '处理中' : '阶段：$phase';
    }
  }

  static int? _asInt(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse('$v');
  }

  static String _fmtBytes(int n) {
    if (n < 1024) return '$n B';
    if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
    return '${(n / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  static bool _looksLikeUnknownFlag(String text, String flag) {
    final lower = text.toLowerCase();
    return lower.contains(flag.toLowerCase()) &&
        (lower.contains('unknown') ||
            lower.contains('flag') ||
            lower.contains('unrecognized') ||
            lower.contains('invalid'));
  }

  Future<String> _newTracePath(String store) async {
    final dir = await getTemporaryDirectory();
    final safe = store.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return p.join(
      dir.path,
      'apkgo_http_trace_${safe}_${DateTime.now().millisecondsSinceEpoch}.jsonl',
    );
  }

  Future<List<ApkgoProgressEvent>> _readHttpTrace(String path) async {
    final file = File(path);
    if (!file.existsSync()) return const [];
    final events = <ApkgoProgressEvent>[];
    try {
      final lines = await file.readAsLines();
      for (final line in lines) {
        final t = line.trim();
        if (t.isEmpty) continue;
        final map = _tryParseJson(t);
        if (map == null) {
          events.add(
            ApkgoProgressEvent(type: 'http', message: t),
          );
          continue;
        }
        final method = '${map['method'] ?? map['Method'] ?? ''}'.trim();
        final url = '${map['url'] ?? map['URL'] ?? map['path'] ?? ''}'.trim();
        final status = '${map['status'] ?? map['status_code'] ?? map['code'] ?? ''}'
            .trim();
        final err =
            '${map['error'] ?? map['network_error'] ?? map['err'] ?? ''}'.trim();
        final ms = _asInt(
          map['duration_ms'] ?? map['duration'] ?? map['elapsed_ms'],
        );
        final store = '${map['store'] ?? ''}'.trim();
        final parts = <String>[
          if (method.isNotEmpty || url.isNotEmpty)
            '${method.isEmpty ? 'REQ' : method} ${url.isEmpty ? '' : url}'.trim(),
          if (status.isNotEmpty) '→ $status',
          if (ms != null) '${ms}ms',
          if (err.isNotEmpty) err,
        ];
        events.add(
          ApkgoProgressEvent(
            type: 'http',
            store: store,
            success: err.isEmpty &&
                (status.isEmpty || status.startsWith('2') || status == '200'),
            message: parts.isEmpty ? t : parts.join(' '),
            raw: map,
          ),
        );
      }
    } catch (_) {}
    return events;
  }

  List<String> _configArgs() {
    final path = configPath;
    if (path == null || path.isEmpty) return const [];
    if (!File(path).existsSync()) return const [];
    return ['-c', path];
  }

  Future<ProcessResult> _run(
    List<String> args, {
    Duration timeout = const Duration(minutes: 3),
    ApkgoCancelToken? cancelToken,
  }) async {
    cancelToken?.throwIfCancelled();
    if (cancelToken == null) {
      return Process.run(bin, args).timeout(timeout);
    }

    final process = await Process.start(bin, args);
    cancelToken.bind(() {
      try {
        process.kill(ProcessSignal.sigkill);
      } catch (_) {}
    });
    try {
      final stdoutFut = process.stdout
          .transform(utf8.decoder)
          .join();
      final stderrFut = process.stderr
          .transform(utf8.decoder)
          .join();
      late int exitCode;
      try {
        exitCode = await process.exitCode.timeout(timeout);
      } on TimeoutException {
        process.kill(ProcessSignal.sigkill);
        await Future.wait([stdoutFut, stderrFut]);
        throw TimeoutException('apkgo 超时（${timeout.inMinutes} 分钟）');
      }
      final stdout = await stdoutFut;
      final stderr = await stderrFut;
      cancelToken.throwIfCancelled();
      return ProcessResult(process.pid, exitCode, stdout, stderr);
    } finally {
      cancelToken.unbind();
    }
  }

  Future<ApkgoRunOutput> _runStreaming(
    List<String> args, {
    required Duration timeout,
    ApkgoCancelToken? cancelToken,
    required void Function(String line) onStdoutLine,
    required void Function(String line) onStderrLine,
  }) async {
    cancelToken?.throwIfCancelled();
    final process = await Process.start(bin, args);
    cancelToken?.bind(() {
      try {
        process.kill(ProcessSignal.sigkill);
      } catch (_) {}
    });
    final stdoutBuf = StringBuffer();
    final stderrBuf = StringBuffer();

    Future<void> pump(Stream<List<int>> stream, StringBuffer buf,
        void Function(String line) onLine) async {
      var pending = '';
      await for (final chunk in stream) {
        final text = utf8.decode(chunk, allowMalformed: true);
        buf.write(text);
        pending += text;
        final parts = pending.split('\n');
        pending = parts.removeLast();
        for (final line in parts) {
          onLine(line);
        }
      }
      if (pending.trim().isNotEmpty) onLine(pending);
    }

    final stdoutDone =
        pump(process.stdout, stdoutBuf, onStdoutLine);
    final stderrDone =
        pump(process.stderr, stderrBuf, onStderrLine);

    try {
      late int exitCode;
      try {
        exitCode = await process.exitCode.timeout(timeout);
      } on TimeoutException {
        process.kill(ProcessSignal.sigkill);
        await Future.wait([stdoutDone, stderrDone]);
        throw TimeoutException('apkgo 超时（${timeout.inMinutes} 分钟）');
      }
      await Future.wait([stdoutDone, stderrDone]);
      cancelToken?.throwIfCancelled();

      return ApkgoRunOutput(
        ok: exitCode == 0,
        exitCode: exitCode,
        stdout: stdoutBuf.toString().trim(),
        stderr: stderrBuf.toString().trim(),
      );
    } finally {
      cancelToken?.unbind();
    }
  }

  Map<String, dynamic>? _tryParseJson(Object? stdout) {
    try {
      final v = jsonDecode('$stdout');
      if (v is Map<String, dynamic>) return v;
      if (v is Map) return Map<String, dynamic>.from(v);
    } catch (_) {}
    return null;
  }

  /// 从 apkgo audit JSON 里取出目标商店条目，并归一化字段供上层映射。
  Map<String, dynamic>? _extractStoreEntry(
    Map<String, dynamic>? root,
    String store,
  ) {
    if (root == null) return null;

    Map<String, dynamic>? rawEntry;
    final stores = root['stores'];
    if (stores is List) {
      for (final item in stores) {
        if (item is! Map) continue;
        final m = Map<String, dynamic>.from(item);
        if ('${m['store'] ?? ''}'.trim() == store) {
          rawEntry = m;
          break;
        }
      }
      if (rawEntry == null && stores.length == 1 && stores.first is Map) {
        rawEntry = Map<String, dynamic>.from(stores.first as Map);
      }
    } else if ('${root['store'] ?? ''}'.trim() == store ||
        root.containsKey('state') ||
        root.containsKey('error')) {
      // 兼容偶发的单店扁平结构
      rawEntry = root;
    }
    if (rawEntry == null) return null;

    final state = '${rawEntry['state'] ?? rawEntry['status'] ?? ''}'.trim();
    final detail = '${rawEntry['detail'] ?? rawEntry['message'] ?? ''}'.trim();
    final err = '${rawEntry['error'] ?? ''}'.trim();
    final versionName =
        '${rawEntry['version_name'] ?? rawEntry['versionName'] ?? ''}'.trim();
    final liveVersion =
        '${rawEntry['live_version_name'] ?? rawEntry['liveVersionName'] ?? rawEntry['onlineVersion'] ?? rawEntry['online'] ?? ''}'
            .trim();

    // 只归一化原始字段；online / reviewing 由 StoreAuditService 按最终 status 决定，
    // 避免「approved 但已上架」时误把 version_name 当成在审版本。
    return <String, dynamic>{
      ...rawEntry,
      'status': state,
      'state': state,
      'detail': detail,
      'message': err.isNotEmpty ? err : detail,
      'error': err,
      'onlineVersion': liveVersion,
      'online': liveVersion,
      'version_name': versionName,
    };
  }
}

class ApkgoAuditOutput {
  ApkgoAuditOutput({
    required this.ok,
    required this.raw,
    this.parsed,
    this.exitCode = 0,
  });

  final bool ok;
  final String raw;
  final Map<String, dynamic>? parsed;
  final int exitCode;
}

class ApkgoRunOutput {
  ApkgoRunOutput({
    required this.ok,
    required this.exitCode,
    required this.stdout,
    required this.stderr,
    this.httpTracePath = '',
  });

  final bool ok;
  final int exitCode;
  final String stdout;
  final String stderr;
  final String httpTracePath;

  String get combined =>
      [stdout, stderr].where((e) => e.isNotEmpty).join('\n');

  ApkgoRunOutput copyWith({String? httpTracePath}) {
    return ApkgoRunOutput(
      ok: ok,
      exitCode: exitCode,
      stdout: stdout,
      stderr: stderr,
      httpTracePath: httpTracePath ?? this.httpTracePath,
    );
  }
}

/// apkgo `--progress-stream` / http-trace / verbose 事件。
class ApkgoProgressEvent {
  ApkgoProgressEvent({
    required this.type,
    this.store = '',
    this.phase = '',
    this.message = '',
    this.sent,
    this.total,
    this.progress,
    this.success,
    this.category = '',
    this.error = '',
    this.raw,
  });

  final String type;
  final String store;
  final String phase;
  final String message;
  final int? sent;
  final int? total;
  final double? progress;
  final bool? success;
  final String category;
  final String error;
  final Map<String, dynamic>? raw;
}
