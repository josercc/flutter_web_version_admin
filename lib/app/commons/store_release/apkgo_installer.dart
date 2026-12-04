import 'dart:ffi';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 按当前 OS/CPU 从 GitHub Release 下载官方 apkgo 二进制并安装到本应用目录。
class ApkgoInstaller {
  ApkgoInstaller({Dio? dio}) : _dio = dio ?? Dio();

  final Dio _dio;

  static const _repo = 'KevinGong2013/apkgo';
  static const _latestBase =
      'https://github.com/KevinGong2013/apkgo/releases/latest/download';

  /// 安装成功后返回本机 apkgo 绝对路径。
  Future<ApkgoInstallResult> install({
    void Function(String message)? onProgress,
  }) async {
    final asset = resolveAssetName();
    final exeName = Platform.isWindows ? 'apkgo.exe' : 'apkgo';
    onProgress?.call('检测到 ${describeHost()}，准备下载 $asset');

    final support = await getApplicationSupportDirectory();
    final toolsDir = Directory(p.join(support.path, 'tools', 'apkgo'));
    if (!toolsDir.existsSync()) {
      toolsDir.createSync(recursive: true);
    }
    final targetPath = p.join(toolsDir.path, exeName);
    final tmpDir = await Directory.systemTemp.createTemp('apkgo_install_');

    try {
      final archivePath = p.join(tmpDir.path, asset);
      onProgress?.call('正在下载 apkgo…');
      await _dio.download(
        '$_latestBase/$asset',
        archivePath,
        options: Options(
          responseType: ResponseType.bytes,
          followRedirects: true,
          receiveTimeout: const Duration(minutes: 5),
        ),
      );

      onProgress?.call('正在解压…');
      final bytes = await File(archivePath).readAsBytes();
      final binary = _extractBinary(bytes, asset: asset, exeName: exeName);
      if (binary == null || binary.isEmpty) {
        throw StateError('压缩包内未找到 $exeName');
      }

      final out = File(targetPath);
      if (out.existsSync()) {
        out.deleteSync();
      }
      await out.writeAsBytes(binary, flush: true);
      if (!Platform.isWindows) {
        await Process.run('chmod', ['+x', targetPath]);
      }

      onProgress?.call('正在校验…');
      final check = await Process.run(targetPath, ['version']);
      final ok = check.exitCode == 0 ||
          '${check.stdout}${check.stderr}'.toLowerCase().contains('apkgo');
      if (!ok) {
        // 部分版本没有 version 子命令，再试 --help
        final help = await Process.run(targetPath, ['--help']);
        if (help.exitCode != 0 &&
            '${help.stdout}${help.stderr}'.trim().isEmpty) {
          throw StateError(
            '安装完成但无法运行：$targetPath\n${check.stderr}',
          );
        }
      }

      return ApkgoInstallResult(
        binPath: targetPath,
        assetName: asset,
        hostLabel: describeHost(),
        versionHint: '${check.stdout}'.trim(),
      );
    } finally {
      try {
        if (tmpDir.existsSync()) {
          tmpDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    }
  }

  /// 当前平台对应的 Release 资源名。
  static String resolveAssetName() {
    final abi = Abi.current();
    if (abi == Abi.macosArm64) return 'apkgo_Darwin_arm64.tar.gz';
    if (abi == Abi.macosX64) return 'apkgo_Darwin_x86_64.tar.gz';
    if (abi == Abi.windowsArm64) return 'apkgo_Windows_arm64.zip';
    if (abi == Abi.windowsX64) return 'apkgo_Windows_x86_64.zip';
    if (abi == Abi.linuxArm64) return 'apkgo_Linux_arm64.tar.gz';
    if (abi == Abi.linuxX64) return 'apkgo_Linux_x86_64.tar.gz';
    throw UnsupportedError(
      '当前平台暂不支持一键安装 apkgo（Abi=${Abi.current()}）。'
      '请到 https://github.com/$_repo/releases/latest 手动下载。',
    );
  }

  static String describeHost() {
    final os = Platform.isMacOS
        ? 'macOS'
        : Platform.isWindows
            ? 'Windows'
            : Platform.isLinux
                ? 'Linux'
                : Platform.operatingSystem;
    final abi = Abi.current().toString().split('.').last;
    return '$os · $abi';
  }

  static List<int>? _extractBinary(
    List<int> bytes, {
    required String asset,
    required String exeName,
  }) {
    final Archive archive;
    if (asset.endsWith('.zip')) {
      archive = ZipDecoder().decodeBytes(bytes);
    } else if (asset.endsWith('.tar.gz') || asset.endsWith('.tgz')) {
      final tarBytes = const GZipDecoder().decodeBytes(bytes);
      archive = TarDecoder().decodeBytes(tarBytes);
    } else {
      throw StateError('不支持的压缩格式: $asset');
    }

    ArchiveFile? matched;
    for (final file in archive.files) {
      if (!file.isFile) continue;
      final name = p.basename(file.name);
      if (name == exeName || name == 'apkgo') {
        matched = file;
        break;
      }
    }
    if (matched == null) {
      for (final file in archive.files) {
        if (file.isFile) {
          matched = file;
          break;
        }
      }
    }
    if (matched == null) return null;
    return matched.content;
  }
}

class ApkgoInstallResult {
  ApkgoInstallResult({
    required this.binPath,
    required this.assetName,
    required this.hostLabel,
    this.versionHint = '',
  });

  final String binPath;
  final String assetName;
  final String hostLabel;
  final String versionHint;
}
