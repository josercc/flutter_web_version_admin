// Standalone verifier (no Flutter imports): dart run tool/verify_apkgo_audit.dart
import 'dart:convert';
import 'dart:io';

void main() async {
  final bin =
      '/Users/king/Library/Application Support/com.winner.flutterWebVersionAdmin/tools/apkgo/apkgo';
  final cfg =
      '/Users/king/Library/Application Support/com.winner.flutterWebVersionAdmin/store_release/apkgo.yaml';
  final stores = [
    'huawei',
    'honor',
    'oppo',
    'vivo',
    'xiaomi',
    'tencent',
    'meizu',
  ];

  final lines = <String>[
    '**棉宇宙 · 多渠道审核汇总**',
    '关注版本：`3.5.2`',
    '',
  ];

  for (final store in stores) {
    final r = await Process.run(bin, [
      '-c',
      cfg,
      '-o',
      'json',
      'audit',
      '-s',
      store,
      '--package',
      'com.winner.metaapp',
    ]);
    final raw = '${r.stdout}'.trim().isNotEmpty
        ? '${r.stdout}'.trim()
        : '${r.stderr}'.trim();
    final mapped = _map(store, raw, r.exitCode);
    print(
      '${mapped.name}: ${mapped.label} '
      'online=${mapped.online} reviewing=${mapped.reviewing} '
      'msg=${mapped.message}',
    );
    final verBits = <String>[];
    if (mapped.online.isNotEmpty) verBits.add('线上 ${mapped.online}');
    if (mapped.reviewing.isNotEmpty) verBits.add('在审 ${mapped.reviewing}');
    final ver = verBits.isEmpty ? '' : ' · ${verBits.join(' / ')}';
    final msg = mapped.message.isEmpty ? '' : '\n  备注：${mapped.message}';
    lines.add('- **${mapped.name}**：${mapped.label}$ver（apkgo）$msg');
  }

  print('--- feishu body ---');
  print(lines.join('\n'));
}

({
  String name,
  String label,
  String online,
  String reviewing,
  String message,
}) _map(String store, String raw, int exitCode) {
  final names = {
    'huawei': '华为',
    'honor': '荣耀',
    'oppo': 'OPPO',
    'vivo': 'vivo',
    'xiaomi': '小米',
    'tencent': '应用宝',
    'meizu': '魅族',
  };
  final name = names[store] ?? store;

  Map<String, dynamic>? root;
  try {
    final v = jsonDecode(raw);
    if (v is Map) root = Map<String, dynamic>.from(v);
  } catch (_) {}

  Map<String, dynamic>? entry;
  final stores = root?['stores'];
  if (stores is List) {
    for (final item in stores) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      if ('${m['store'] ?? ''}' == store) {
        entry = m;
        break;
      }
    }
  }

  if (entry == null) {
    return (
      name: name,
      label: '查询失败',
      online: '',
      reviewing: '',
      message: raw.isEmpty ? 'exit=$exitCode' : raw,
    );
  }

  final state = '${entry['state'] ?? ''}'.trim().toLowerCase();
  final detail = '${entry['detail'] ?? ''}'.trim();
  final err = '${entry['error'] ?? ''}'.trim();
  final versionName = '${entry['version_name'] ?? ''}'.trim();
  var online = '${entry['live_version_name'] ?? ''}'.trim();

  String label;
  switch (state) {
    case 'reviewing':
    case 'under_review':
      label = '审核中';
    case 'approved':
      final d = detail.toLowerCase();
      if (d.contains('待上架') ||
          d.contains('待发布') ||
          d.contains('待上线') ||
          (d.contains('pending') && d.contains('release'))) {
        label = '已通过待上架';
      } else {
        label = '已上架';
      }
    case 'rejected':
      label = (detail.contains('撤销') || detail.contains('撤回'))
          ? '已撤回'
          : '被拒';
    case 'withdrawn':
      label = '已撤回';
    case 'released':
    case 'online':
      label = '已上架';
    default:
      label = '未知';
  }

  var reviewing = '';
  if (label == '已上架') {
    if (online.isEmpty) online = versionName;
  } else if (label == '已通过待上架' || label == '审核中') {
    reviewing = versionName;
  }

  final ok = exitCode == 0 && err.isEmpty;
  if (!ok) {
    return (
      name: name,
      label: '查询失败',
      online: online,
      reviewing: reviewing,
      message: err.isNotEmpty ? err : raw,
    );
  }

  var message = '';
  if (label == '未知') {
    message = detail.isNotEmpty
        ? detail
        : (state.isNotEmpty ? 'state=$state' : 'apkgo 未返回可识别状态');
  } else if (detail.isNotEmpty && label != '已上架' && label != '审核中') {
    message = detail;
  }

  return (
    name: name,
    label: label,
    online: online,
    reviewing: reviewing,
    message: message,
  );
}
