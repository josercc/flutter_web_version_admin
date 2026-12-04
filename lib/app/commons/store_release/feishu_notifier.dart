import 'package:dio/dio.dart';

import 'store_audit_models.dart';

class FeishuNotifier {
  FeishuNotifier({Dio? dio}) : _dio = dio ?? Dio();

  final Dio _dio;

  /// 飞书机器人「自定义关键词」安全设置要求消息命中该词。
  static const webhookKeyword = '棉宇宙';

  Future<void> sendAuditReport({
    required String webhookUrl,
    required String watchVersion,
    required List<StoreAuditResult> results,
  }) async {
    final url = webhookUrl.trim();
    if (url.isEmpty) {
      throw StateError('飞书 Webhook 未配置');
    }

    final rows = results.map(_auditRow).toList(growable: false);
    final noteLines = <String>[
      if (watchVersion.trim().isNotEmpty) '关注版本：`$watchVersion`',
      '时间：${DateTime.now().toLocal()}',
    ];

    final payload = {
      'msg_type': 'interactive',
      'card': {
        'schema': '2.0',
        'config': {'update_multi': true},
        'header': {
          'title': {
            'tag': 'plain_text',
            'content': _withKeyword(
              watchVersion.isEmpty
                  ? '多渠道审核汇总'
                  : '多渠道审核汇总 · $watchVersion',
            ),
          },
          'template': _headerColor(results),
        },
        'body': {
          'elements': [
            {
              'tag': 'markdown',
              'content': noteLines.join('\n'),
            },
            {
              'tag': 'table',
              'page_size': 10,
              'row_height': 'low',
              'header_style': {
                'text_align': 'left',
                'text_size': 'normal',
                'background_style': 'grey',
                'text_color': 'default',
                'bold': true,
                'lines': 1,
              },
              'columns': [
                {
                  'name': 'platform',
                  'display_name': '平台',
                  'data_type': 'text',
                  'width': 'auto',
                  'horizontal_align': 'left',
                },
                {
                  'name': 'version',
                  'display_name': '当前版本',
                  'data_type': 'text',
                  'width': 'auto',
                  'horizontal_align': 'left',
                },
                {
                  'name': 'status',
                  'display_name': '审核状态',
                  'data_type': 'text',
                  'width': 'auto',
                  'horizontal_align': 'left',
                },
                {
                  'name': 'note',
                  'display_name': '备注',
                  'data_type': 'lark_md',
                  'width': 'auto',
                  'horizontal_align': 'left',
                },
              ],
              'rows': rows,
            },
          ],
        },
      },
    };

    final resp = await _dio.post(url, data: payload);
    final data = resp.data;
    if (data is Map && data['code'] != null && data['code'] != 0) {
      throw StateError('飞书返回错误: $data');
    }
  }

  Future<void> sendText({
    required String webhookUrl,
    required String title,
    required String body,
  }) async {
    final url = webhookUrl.trim();
    if (url.isEmpty) {
      throw StateError('飞书 Webhook 未配置');
    }
    final payload = {
      'msg_type': 'interactive',
      'card': {
        'header': {
          'title': {
            'tag': 'plain_text',
            'content': _withKeyword(title),
          },
          'template': 'blue',
        },
        'elements': [
          {
            'tag': 'div',
            'text': {
              'tag': 'lark_md',
              'content': body.contains(webhookKeyword)
                  ? body
                  : '$webhookKeyword\n$body',
            },
          },
        ],
      },
    };
    final resp = await _dio.post(url, data: payload);
    final data = resp.data;
    if (data is Map && data['code'] != null && data['code'] != 0) {
      throw StateError('飞书返回错误: $data');
    }
  }

  Map<String, String> _auditRow(StoreAuditResult r) {
    final noteBits = <String>[];
    if (r.rejectReason.isNotEmpty) {
      noteBits.add(r.rejectReason);
    } else if (r.message.isNotEmpty) {
      noteBits.add(r.message);
    }
    if (r.consoleUrl.isNotEmpty) {
      noteBits.add('[控制台](${r.consoleUrl})');
    }
    return {
      'platform': r.channelName,
      'version': _currentVersion(r),
      'status': r.status.iconLabel,
      'note': noteBits.isEmpty ? '-' : noteBits.join(' · '),
    };
  }

  String _currentVersion(StoreAuditResult r) {
    if (r.reviewingVersion.isNotEmpty && r.onlineVersion.isNotEmpty) {
      if (r.reviewingVersion == r.onlineVersion) {
        return r.reviewingVersion;
      }
      // 被拒/撤回不是「在审」，避免误导。
      if (r.status == StoreAuditStatus.rejected ||
          r.status == StoreAuditStatus.withdrawn) {
        return '${r.reviewingVersion} / 线上 ${r.onlineVersion}';
      }
      return '在审 ${r.reviewingVersion} / 线上 ${r.onlineVersion}';
    }
    if (r.reviewingVersion.isNotEmpty) return r.reviewingVersion;
    if (r.onlineVersion.isNotEmpty) return r.onlineVersion;
    return '-';
  }

  String _withKeyword(String title) {
    final t = title.trim();
    if (t.contains(webhookKeyword)) return t;
    return '$webhookKeyword · $t';
  }

  String _headerColor(List<StoreAuditResult> results) {
    if (results.any((e) => e.status == StoreAuditStatus.rejected)) {
      return 'red';
    }
    if (results.any((e) =>
        e.status == StoreAuditStatus.error ||
        e.status == StoreAuditStatus.needLogin)) {
      return 'orange';
    }
    if (results.any((e) => e.status == StoreAuditStatus.withdrawn)) {
      return 'turquoise';
    }
    if (results.every((e) =>
        e.status == StoreAuditStatus.released ||
        e.status == StoreAuditStatus.approved)) {
      return 'green';
    }
    return 'blue';
  }
}
