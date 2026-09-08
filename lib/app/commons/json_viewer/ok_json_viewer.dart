import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// OK JSON–inspired two-pane JSON viewer (Navigator + Editor).
class OkJsonViewer {
  OkJsonViewer._();

  static Future<void> show(
    BuildContext context, {
    required String title,
    required String content,
  }) {
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close JSON Viewer',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (ctx, animation, secondaryAnimation) {
        return _OkJsonViewerPage(title: title, rawContent: content);
      },
      transitionBuilder: (ctx, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.98, end: 1).animate(curved),
            child: child,
          ),
        );
      },
    );
  }
}

class _OkJsonViewerPage extends StatefulWidget {
  const _OkJsonViewerPage({
    required this.title,
    required this.rawContent,
  });

  final String title;
  final String rawContent;

  @override
  State<_OkJsonViewerPage> createState() => _OkJsonViewerPageState();
}

class _OkJsonViewerPageState extends State<_OkJsonViewerPage> {
  late final _JsonDocument _doc;
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _treeScroll = ScrollController();
  final ScrollController _editorScroll = ScrollController();

  String? _selectedPath;
  String _searchQuery = '';
  bool _pretty = true;
  String? _status;

  @override
  void initState() {
    super.initState();
    _doc = _JsonDocument.parse(widget.rawContent);
    _selectedPath = _doc.root?.path;
  }

  @override
  void dispose() {
    _searchController.dispose();
    _treeScroll.dispose();
    _editorScroll.dispose();
    super.dispose();
  }

  _JsonNode? get _selectedNode {
    final path = _selectedPath;
    if (path == null || _doc.root == null) return null;
    return _doc.root!.findByPath(path);
  }

  /// Right pane always mirrors the left selection:
  /// object/array → that subtree; scalar → that value.
  Object? get _editorValue => _selectedNode?.value ?? _doc.decoded;

  String get _editorText {
    if (!_doc.isJson) return _doc.raw;
    final node = _selectedNode;
    final value = _editorValue;
    if (node == null && value == null) return _doc.raw;
    if (value == null) return 'null';

    // Scalars: show the literal value (strings unquoted for readability).
    if (node != null && !node.isContainer) {
      return switch (node.type) {
        _JsonType.string => value as String,
        _JsonType.nil => 'null',
        _ => '$value',
      };
    }

    try {
      const encoder = JsonEncoder.withIndent('  ');
      return _pretty ? encoder.convert(value) : jsonEncode(value);
    } catch (_) {
      return value.toString();
    }
  }

  List<_JsonNode> get _visibleNodes {
    final root = _doc.root;
    if (root == null) return const [];
    final out = <_JsonNode>[];
    void walk(_JsonNode node, {required bool ancestorsMatch}) {
      final selfMatch = _searchQuery.isEmpty || node.matches(_searchQuery);
      final show = _searchQuery.isEmpty || selfMatch || ancestorsMatch;
      if (show || node.hasMatchingDescendant(_searchQuery)) {
        out.add(node);
      }
      if (!node.expanded && _searchQuery.isEmpty) return;
      // While searching, auto-reveal matching branches.
      if (_searchQuery.isNotEmpty || node.expanded) {
        for (final child in node.children) {
          walk(child, ancestorsMatch: selfMatch || ancestorsMatch);
        }
      }
    }

    walk(root, ancestorsMatch: false);
    return out;
  }

  Future<void> _copy(String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    setState(() => _status = '已复制$label');
  }

  void _select(_JsonNode node) {
    setState(() {
      _selectedPath = node.path;
      _status = node.path;
    });
    if (_editorScroll.hasClients) {
      _editorScroll.jumpTo(0);
    }
  }

  void _expandAll(bool expand) {
    _doc.root?.setExpandedRecursive(expand);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.sizeOf(context);
    final width = (media.width * 0.92).clamp(720.0, 1280.0);
    final height = (media.height * 0.9).clamp(520.0, 900.0);

    return Center(
      child: Material(
        elevation: 24,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        color: const Color(0xFFF7F7F8),
        child: SizedBox(
          width: width,
          height: height,
          child: Column(
            children: [
              _buildTitleBar(context),
              _buildToolbar(),
              _buildPathBar(),
              Expanded(
                child: Row(
                  children: [
                    SizedBox(
                      width: width * 0.38,
                      child: _buildNavigator(),
                    ),
                    Container(width: 1, color: Colors.grey.shade300),
                    Expanded(child: _buildEditor()),
                  ],
                ),
              ),
              _buildStatusBar(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTitleBar(BuildContext context) {
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Colors.grey.shade300)),
      ),
      child: Row(
        children: [
          Icon(Icons.data_object, size: 18, color: Colors.blueGrey.shade700),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (!_doc.isJson)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(
                '非 JSON，按纯文本展示',
                style: TextStyle(fontSize: 12, color: Colors.orange.shade800),
              ),
            ),
          IconButton(
            tooltip: '关闭',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar() {
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      color: Colors.white,
      child: Row(
        children: [
          SizedBox(
            width: 220,
            child: TextField(
              controller: _searchController,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                hintText: '查找 key / value',
                prefixIcon: const Icon(Icons.search, size: 18),
                prefixIconConstraints:
                    const BoxConstraints(minWidth: 36, minHeight: 32),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: Colors.grey.shade300),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: Colors.grey.shade300),
                ),
              ),
              onChanged: (v) {
                setState(() {
                  _searchQuery = v.trim();
                  if (_searchQuery.isNotEmpty) {
                    _doc.root?.expandMatchingBranches(_searchQuery);
                  }
                });
              },
            ),
          ),
          const SizedBox(width: 8),
          _ToolIcon(
            tooltip: '全部展开',
            icon: Icons.unfold_more,
            onPressed: _doc.isJson ? () => _expandAll(true) : null,
          ),
          _ToolIcon(
            tooltip: '全部折叠',
            icon: Icons.unfold_less,
            onPressed: _doc.isJson ? () => _expandAll(false) : null,
          ),
          const SizedBox(width: 4),
          Container(width: 1, height: 22, color: Colors.grey.shade300),
          const SizedBox(width: 4),
          FilterChip(
            label: const Text('Pretty'),
            selected: _pretty,
            onSelected: (_) => setState(() => _pretty = true),
            visualDensity: VisualDensity.compact,
          ),
          const SizedBox(width: 6),
          FilterChip(
            label: const Text('Compact'),
            selected: !_pretty,
            onSelected: (_) => setState(() => _pretty = false),
            visualDensity: VisualDensity.compact,
          ),
          const Spacer(),
          TextButton.icon(
            onPressed: () {
              final node = _selectedNode;
              if (node == null) return;
              _copy(node.path, '路径');
            },
            icon: const Icon(Icons.account_tree_outlined, size: 16),
            label: const Text('复制路径'),
          ),
          TextButton.icon(
            onPressed: () {
              final node = _selectedNode;
              if (node == null) {
                _copy(_editorText, '内容');
                return;
              }
              final text = node.isContainer
                  ? (_pretty
                      ? const JsonEncoder.withIndent('  ').convert(node.value)
                      : jsonEncode(node.value))
                  : '${node.value}';
              _copy(text, '值');
            },
            icon: const Icon(Icons.copy_all_outlined, size: 16),
            label: const Text('复制值'),
          ),
          TextButton.icon(
            onPressed: () => _copy(_editorText, 'JSON'),
            icon: const Icon(Icons.copy, size: 16),
            label: const Text('复制全文'),
          ),
        ],
      ),
    );
  }

  Widget _buildPathBar() {
    final path = _selectedPath ?? '\$';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFEEF2F6),
        border: Border(
          top: BorderSide(color: Colors.grey.shade300),
          bottom: BorderSide(color: Colors.grey.shade300),
        ),
      ),
      child: SelectableText(
        path,
        style: TextStyle(
          fontSize: 12,
          fontFamily: 'monospace',
          color: Colors.blueGrey.shade800,
        ),
      ),
    );
  }

  Widget _buildNavigator() {
    if (!_doc.isJson || _doc.root == null) {
      return Container(
        color: Colors.white,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(24),
        child: Text(
          '无法构建树视图\n${_doc.parseError ?? '内容不是合法 JSON'}',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.grey.shade700, height: 1.4),
        ),
      );
    }

    final nodes = _visibleNodes;
    return ColoredBox(
      color: Colors.white,
      child: ListView.builder(
        controller: _treeScroll,
        padding: const EdgeInsets.symmetric(vertical: 6),
        itemCount: nodes.length,
        itemBuilder: (context, index) {
          final node = nodes[index];
          final selected = node.path == _selectedPath;
          final matched =
              _searchQuery.isNotEmpty && node.matches(_searchQuery);
          return _TreeRow(
            node: node,
            selected: selected,
            matched: matched,
            onToggle: () {
              setState(() => node.expanded = !node.expanded);
            },
            onSelect: () => _select(node),
          );
        },
      ),
    );
  }

  Widget _buildEditor() {
    return ColoredBox(
      color: const Color(0xFF1E1F22),
      child: Scrollbar(
        controller: _editorScroll,
        child: SingleChildScrollView(
          controller: _editorScroll,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
          child: SelectableText.rich(
            TextSpan(children: _highlightJson(_editorText)),
            style: const TextStyle(
              fontSize: 12.5,
              height: 1.5,
              fontFamily: 'monospace',
              color: Color(0xFFE8EAED),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStatusBar() {
    final type = _selectedNode?.typeLabel ?? (_doc.isJson ? 'json' : 'text');
    final count = _doc.root?.descendantCount ?? 0;
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Colors.grey.shade300)),
      ),
      child: Row(
        children: [
          Text(
            type,
            style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
          ),
          if (_doc.isJson) ...[
            const SizedBox(width: 12),
            Text(
              '$count nodes',
              style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
            ),
          ],
          const Spacer(),
          if (_status != null)
            Text(
              _status!,
              style: TextStyle(fontSize: 11, color: Colors.blueGrey.shade700),
            ),
        ],
      ),
    );
  }
}

class _ToolIcon extends StatelessWidget {
  const _ToolIcon({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      icon: Icon(icon, size: 18),
      onPressed: onPressed,
    );
  }
}

class _TreeRow extends StatelessWidget {
  const _TreeRow({
    required this.node,
    required this.selected,
    required this.matched,
    required this.onToggle,
    required this.onSelect,
  });

  final _JsonNode node;
  final bool selected;
  final bool matched;
  final VoidCallback onToggle;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final indent = 10.0 + node.depth * 14.0;
    return Material(
      color: selected
          ? const Color(0xFFDCEBFF)
          : matched
              ? const Color(0xFFFFF6D8)
              : Colors.transparent,
      child: InkWell(
        onTap: onSelect,
        child: Padding(
          padding: EdgeInsets.only(left: indent, right: 10, top: 3, bottom: 3),
          child: Row(
            children: [
              SizedBox(
                width: 22,
                height: 22,
                child: node.isContainer
                    ? IconButton(
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        iconSize: 16,
                        onPressed: onToggle,
                        icon: Icon(
                          node.expanded
                              ? Icons.keyboard_arrow_down
                              : Icons.keyboard_arrow_right,
                          color: Colors.grey.shade700,
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              _TypeDot(type: node.type),
              const SizedBox(width: 6),
              Flexible(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: node.label,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.blueGrey.shade900,
                          fontFamily: 'monospace',
                        ),
                      ),
                      if (!node.isContainer) ...[
                        TextSpan(
                          text: ' : ',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: Colors.grey.shade600,
                            fontFamily: 'monospace',
                          ),
                        ),
                        TextSpan(
                          text: node.preview,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: _valueColor(node.type),
                            fontFamily: 'monospace',
                          ),
                        ),
                      ] else
                        TextSpan(
                          text: ' ${node.preview}',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.grey.shade600,
                            fontFamily: 'monospace',
                          ),
                        ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TypeDot extends StatelessWidget {
  const _TypeDot({required this.type});

  final _JsonType type;

  @override
  Widget build(BuildContext context) {
    final color = switch (type) {
      _JsonType.object => const Color(0xFF5B8DEF),
      _JsonType.array => const Color(0xFF7AA2F7),
      _JsonType.string => const Color(0xFF3D9A6A),
      _JsonType.number => const Color(0xFFC17A3A),
      _JsonType.boolean => const Color(0xFFB07A2A),
      _JsonType.nil => Colors.grey,
    };

    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

Color _valueColor(_JsonType type) {
  return switch (type) {
    _JsonType.string => const Color(0xFF2F7D57),
    _JsonType.number => const Color(0xFFA85B24),
    _JsonType.boolean => const Color(0xFF8A5A12),
    _JsonType.nil => Colors.grey.shade600,
    _JsonType.object || _JsonType.array => Colors.blueGrey.shade700,
  };
}

List<InlineSpan> _highlightJson(String source) {
  if (source.isEmpty) return [const TextSpan(text: '')];

  const keyColor = Color(0xFF9CDCFE);
  const stringColor = Color(0xFFCE9178);
  const numberColor = Color(0xFFB5CEA8);
  const keywordColor = Color(0xFF569CD6);
  const punctColor = Color(0xFFD4D4D4);

  final spans = <InlineSpan>[];
  final buffer = StringBuffer();
  var i = 0;

  void flush(Color color) {
    if (buffer.isEmpty) return;
    spans.add(TextSpan(text: buffer.toString(), style: TextStyle(color: color)));
    buffer.clear();
  }

  while (i < source.length) {
    final ch = source[i];

    if (ch == '"' ) {
      flush(punctColor);
      buffer.write(ch);
      i++;
      while (i < source.length) {
        buffer.write(source[i]);
        if (source[i] == '\\' && i + 1 < source.length) {
          buffer.write(source[i + 1]);
          i += 2;
          continue;
        }
        if (source[i] == '"') {
          i++;
          break;
        }
        i++;
      }
      // Lookahead: key if next non-space is ':'
      var j = i;
      while (j < source.length &&
          (source[j] == ' ' || source[j] == '\n' || source[j] == '\t')) {
        j++;
      }
      final isKey = j < source.length && source[j] == ':';
      flush(isKey ? keyColor : stringColor);
      continue;
    }

    final isDigit = ch.compareTo('0') >= 0 && ch.compareTo('9') <= 0;
    final isSignedNumber = ch == '-' &&
        i + 1 < source.length &&
        source[i + 1].compareTo('0') >= 0 &&
        source[i + 1].compareTo('9') <= 0;
    if (isDigit || isSignedNumber) {
      flush(punctColor);
      while (i < source.length && RegExp(r'[0-9.eE+\-]').hasMatch(source[i])) {
        buffer.write(source[i]);
        i++;
      }
      flush(numberColor);
      continue;
    }

    if (_matchKeyword(source, i, 'true') ||
        _matchKeyword(source, i, 'false') ||
        _matchKeyword(source, i, 'null')) {
      flush(punctColor);
      final word = source.startsWith('true', i)
          ? 'true'
          : source.startsWith('false', i)
              ? 'false'
              : 'null';
      buffer.write(word);
      i += word.length;
      flush(keywordColor);
      continue;
    }

    buffer.write(ch);
    i++;
  }
  flush(punctColor);
  return spans;
}

bool _matchKeyword(String source, int i, String word) {
  if (!source.startsWith(word, i)) return false;
  final end = i + word.length;
  if (end < source.length) {
    final next = source.codeUnitAt(end);
    final isIdent = (next >= 48 && next <= 57) ||
        (next >= 65 && next <= 90) ||
        (next >= 97 && next <= 122) ||
        next == 95;
    if (isIdent) return false;
  }
  return true;
}

enum _JsonType { object, array, string, number, boolean, nil }

class _JsonDocument {
  _JsonDocument._({
    required this.raw,
    required this.isJson,
    this.decoded,
    this.root,
    this.parseError,
  });

  final String raw;
  final bool isJson;
  final Object? decoded;
  final _JsonNode? root;
  final String? parseError;

  factory _JsonDocument.parse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed == '(empty)') {
      return _JsonDocument._(
        raw: raw,
        isJson: false,
        parseError: '内容为空',
      );
    }

    try {
      final decoded = jsonDecode(trimmed);
      final root = _JsonNode.fromValue(
        key: '\$',
        value: decoded,
        path: '\$',
        depth: 0,
      )..expanded = true;
      return _JsonDocument._(
        raw: raw,
        isJson: true,
        decoded: decoded,
        root: root,
      );
    } catch (e) {
      // Soft repair: trailing commas
      try {
        final repaired = trimmed
            .replaceAll(RegExp(r',\s*}'), '}')
            .replaceAll(RegExp(r',\s*]'), ']');
        final decoded = jsonDecode(repaired);
        final root = _JsonNode.fromValue(
          key: '\$',
          value: decoded,
          path: '\$',
          depth: 0,
        )..expanded = true;
        return _JsonDocument._(
          raw: raw,
          isJson: true,
          decoded: decoded,
          root: root,
        );
      } catch (_) {
        return _JsonDocument._(
          raw: raw,
          isJson: false,
          parseError: e.toString(),
        );
      }
    }
  }
}

class _JsonNode {
  _JsonNode({
    required this.key,
    required this.value,
    required this.path,
    required this.depth,
    required this.type,
    required this.children,
  });

  final String key;
  final Object? value;
  final String path;
  final int depth;
  final _JsonType type;
  final List<_JsonNode> children;
  bool expanded = false;

  bool get isContainer =>
      type == _JsonType.object || type == _JsonType.array;

  String get label => key;

  String get typeLabel => type.name;

  String get preview {
    switch (type) {
      case _JsonType.object:
        return '{${children.length}}';
      case _JsonType.array:
        return '[${children.length}]';
      case _JsonType.string:
        final s = value as String? ?? '';
        final clipped = s.length > 48 ? '${s.substring(0, 48)}…' : s;
        return '"$clipped"';
      case _JsonType.nil:
        return 'null';
      default:
        return '$value';
    }
  }

  int get descendantCount {
    var n = children.length;
    for (final c in children) {
      n += c.descendantCount;
    }
    return n;
  }

  bool matches(String query) {
    final q = query.toLowerCase();
    if (key.toLowerCase().contains(q)) return true;
    if (!isContainer && '$value'.toLowerCase().contains(q)) return true;
    return false;
  }

  bool hasMatchingDescendant(String query) {
    for (final c in children) {
      if (c.matches(query) || c.hasMatchingDescendant(query)) return true;
    }
    return false;
  }

  void expandMatchingBranches(String query) {
    var childMatched = false;
    for (final c in children) {
      c.expandMatchingBranches(query);
      if (c.matches(query) || c.hasMatchingDescendant(query)) {
        childMatched = true;
      }
    }
    if (childMatched || matches(query)) {
      expanded = true;
    }
  }

  void setExpandedRecursive(bool value) {
    expanded = value;
    for (final c in children) {
      c.setExpandedRecursive(value);
    }
  }

  _JsonNode? findByPath(String target) {
    if (path == target) return this;
    for (final c in children) {
      final found = c.findByPath(target);
      if (found != null) return found;
    }
    return null;
  }

  factory _JsonNode.fromValue({
    required String key,
    required Object? value,
    required String path,
    required int depth,
  }) {
    if (value is Map) {
      final map = Map<String, dynamic>.from(value);
      final children = <_JsonNode>[];
      for (final entry in map.entries) {
        final childPath = '$path.${entry.key}';
        children.add(
          _JsonNode.fromValue(
            key: entry.key,
            value: entry.value,
            path: childPath,
            depth: depth + 1,
          ),
        );
      }
      return _JsonNode(
        key: key,
        value: map,
        path: path,
        depth: depth,
        type: _JsonType.object,
        children: children,
      )..expanded = depth < 2;
    }

    if (value is List) {
      final children = <_JsonNode>[];
      for (var i = 0; i < value.length; i++) {
        children.add(
          _JsonNode.fromValue(
            key: '[$i]',
            value: value[i],
            path: '$path[$i]',
            depth: depth + 1,
          ),
        );
      }
      return _JsonNode(
        key: key,
        value: value,
        path: path,
        depth: depth,
        type: _JsonType.array,
        children: children,
      )..expanded = depth < 2;
    }

    final type = switch (value) {
      null => _JsonType.nil,
      String() => _JsonType.string,
      num() => _JsonType.number,
      bool() => _JsonType.boolean,
      _ => _JsonType.string,
    };

    return _JsonNode(
      key: key,
      value: value,
      path: path,
      depth: depth,
      type: type,
      children: const [],
    );
  }
}
