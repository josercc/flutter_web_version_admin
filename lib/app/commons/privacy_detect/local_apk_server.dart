import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

/// 本机临时 HTTP，把 APK 暴露给 WebView fetch（带 CORS）。
class LocalApkServer {
  HttpServer? _server;
  int? _port;

  int? get port => _port;

  String urlFor(String fileName) =>
      'http://127.0.0.1:${_port ?? 0}/${Uri.encodeComponent(fileName)}';

  Future<int> start(File apkFile) async {
    await stop();
    if (!apkFile.existsSync()) {
      throw StateError('APK 不存在: ${apkFile.path}');
    }
    final name = p.basename(apkFile.path);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    _port = server.port;

    server.listen((req) async {
      try {
        req.response.headers
          ..set('Access-Control-Allow-Origin', '*')
          ..set('Access-Control-Allow-Methods', 'GET, HEAD, OPTIONS')
          ..set('Access-Control-Allow-Headers', '*')
          ..set('Access-Control-Expose-Headers', '*');

        if (req.method == 'OPTIONS') {
          req.response.statusCode = 204;
          await req.response.close();
          return;
        }

        final path = req.uri.pathSegments.isEmpty
            ? ''
            : Uri.decodeComponent(req.uri.pathSegments.last);
        if (path != name && req.uri.path != '/$name' && req.uri.path != '/') {
          req.response.statusCode = 404;
          await req.response.close();
          return;
        }

        final len = apkFile.lengthSync();
        req.response.headers
          ..contentType = ContentType(
            'application',
            'vnd.android.package-archive',
          )
          ..contentLength = len;
        if (req.method == 'HEAD') {
          await req.response.close();
          return;
        }
        await req.response.addStream(apkFile.openRead());
        await req.response.close();
      } catch (_) {
        try {
          req.response.statusCode = 500;
          await req.response.close();
        } catch (_) {}
      }
    });

    return server.port;
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    _port = null;
    if (s != null) {
      await s.close(force: true);
    }
  }
}
