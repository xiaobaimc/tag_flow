import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../controllers/workbench_controller.dart';
import '../../services/filename_parser.dart';
import '../app_fonts.dart';
import 'info_icon.dart';

/// 弹出「自定义文件名格式」配置对话框（支持可视化积木拼装与进阶正则表达式）
Future<bool> showFilenamePatternDialog(
  BuildContext context, {
  required WorkbenchController controller,
  String? sampleFilePath,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (_) => _FilenamePatternDialog(
      controller: controller,
      sampleFilePath: sampleFilePath,
    ),
  );
  return result ?? false;
}

enum _ComposerMode { blocks, regex }

class _FilenamePatternDialog extends StatefulWidget {
  final WorkbenchController controller;
  final String? sampleFilePath;

  const _FilenamePatternDialog({required this.controller, this.sampleFilePath});

  @override
  State<_FilenamePatternDialog> createState() => _FilenamePatternDialogState();
}

class _FilenamePatternDialogState extends State<_FilenamePatternDialog> {
  static const List<(String label, String value)> _quickSeparators = [
    (' - ', ' - '),
    ('[', '['),
    (']', ']'),
    ('【', '【'),
    ('】', '】'),
    ('(', '('),
    (')', ')'),
    ('_', '_'),
    ('.', '.'),
    ('空格', ' '),
  ];

  static const List<(FilenameTemplateField field, String snippet)>
  _regexGroupSnippets = [
    (FilenameTemplateField.artist, r'(?<artist>.+?)'),
    (FilenameTemplateField.title, r'(?<title>.+)'),
    (FilenameTemplateField.album, r'(?<album>.+?)'),
    (FilenameTemplateField.trackNumber, r'(?<track>\d+)'),
  ];

  static const List<(String name, String source)> _regexPresets = [
    ('[艺术家]标题', r'^\[(?<artist>[^\]]+)\](?<title>.+)$'),
    ('【艺术家】标题', r'^【(?<artist>[^】]+)】(?<title>.+)$'),
    ('编号. 艺术家 - 标题', r'^(?<track>\d+)\.\s*(?<artist>.+?)\s*-\s*(?<title>.+)$'),
  ];

  late List<String> _savedTemplates;
  late bool _splitArtistByAmpersand;
  _ComposerMode _mode = _ComposerMode.blocks;

  /// 当前积木编辑器中的已固化片段
  final List<TemplateSegment> _segments = [];

  /// 积木输入框末尾正在输入的普通分隔文本
  final TextEditingController _pendingInputCtrl = TextEditingController();
  final FocusNode _pendingInputFocus = FocusNode();

  /// 进阶正则表达式输入框
  final TextEditingController _regexCtrl = TextEditingController();
  final FocusNode _regexFocus = FocusNode();

  /// 实时预览用的示例文件名（不含扩展名）
  late final TextEditingController _sampleCtrl;

  /// 若正在编辑某条已保存规则，记录其索引；null 表示新建规则
  int? _editingRuleIndex;

  @override
  void initState() {
    super.initState();
    final config = widget.controller.config;
    _savedTemplates = List<String>.from(config.filenameTemplates);
    _splitArtistByAmpersand = config.splitArtistByAmpersand;

    final initialSample = _resolveInitialSample(widget.sampleFilePath);
    _sampleCtrl = TextEditingController(text: initialSample);

    // 若从已存在规则打开且未指定特定待解析文件，自动载入第一条规则便于微调
    if (widget.sampleFilePath == null && _savedTemplates.isNotEmpty) {
      _loadPatternIntoComposer(_savedTemplates.first, editingIndex: 0);
    }

    _pendingInputCtrl.addListener(_onComposerChanged);
    _pendingInputFocus.addListener(_onComposerChanged);
    _regexCtrl.addListener(_onComposerChanged);
    _sampleCtrl.addListener(_onComposerChanged);
  }

  String _resolveInitialSample(String? filePath) {
    if (filePath != null && filePath.trim().isNotEmpty) {
      return p.basenameWithoutExtension(filePath).trim();
    }
    final selected = widget.controller.selectedTrack;
    if (selected != null) {
      return p.basenameWithoutExtension(selected.filePath).trim();
    }
    return '[艺术家1&艺术家2]歌曲标题';
  }

  @override
  void dispose() {
    _pendingInputCtrl.removeListener(_onComposerChanged);
    _pendingInputFocus.removeListener(_onComposerChanged);
    _regexCtrl.removeListener(_onComposerChanged);
    _sampleCtrl.removeListener(_onComposerChanged);
    _pendingInputCtrl.dispose();
    _pendingInputFocus.dispose();
    _regexCtrl.dispose();
    _regexFocus.dispose();
    _sampleCtrl.dispose();
    super.dispose();
  }

  void _onComposerChanged() {
    if (mounted) setState(() {});
  }

  List<TemplateSegment> _currentBlockSegments() {
    final result = <TemplateSegment>[..._segments];
    final pending = _pendingInputCtrl.text;
    if (pending.isNotEmpty) {
      if (result.isNotEmpty && result.last is TextTemplateSegment) {
        final prev = result.removeLast() as TextTemplateSegment;
        result.add(TextTemplateSegment(prev.text + pending));
      } else {
        result.add(TextTemplateSegment(pending));
      }
    }
    return result;
  }

  bool get _hasComposerContent => _mode == _ComposerMode.regex
      ? _regexCtrl.text.trim().isNotEmpty
      : (_segments.isNotEmpty || _pendingInputCtrl.text.isNotEmpty);

  String _currentPattern() {
    if (_mode == _ComposerMode.regex) {
      final raw = _regexCtrl.text.trim();
      return raw.isEmpty ? '' : FilenameTemplateParser.encodeRegexPattern(raw);
    }
    return FilenameTemplateParser.serializeSegments(_currentBlockSegments());
  }

  String? _currentValidationError() {
    if (!_hasComposerContent) return null;
    if (_mode == _ComposerMode.regex) {
      return FilenameTemplateParser.validateRegexSource(_regexCtrl.text);
    }
    return FilenameTemplateParser.validateSegments(_currentBlockSegments());
  }

  Set<FilenameTemplateField> _usedFields() {
    final fields = <FilenameTemplateField>{};
    for (final seg in _segments) {
      if (seg is FieldTemplateSegment) {
        fields.add(seg.field);
      }
    }
    return fields;
  }

  void _switchMode(_ComposerMode nextMode) {
    if (_mode == nextMode) return;
    setState(() {
      if (nextMode == _ComposerMode.regex && _regexCtrl.text.trim().isEmpty) {
        // 若当前积木组合有效，自动翻译为等价正则，便于进阶用户在此基础上二次微调
        final visualPattern = FilenameTemplateParser.serializeSegments(
          _currentBlockSegments(),
        );
        final generated = FilenameTemplateParser.compileToRegexSource(
          visualPattern,
        );
        if (generated != null) {
          _regexCtrl.value = TextEditingValue(
            text: generated,
            selection: TextSelection.collapsed(offset: generated.length),
          );
        }
      }
      _mode = nextMode;
    });
    if (nextMode == _ComposerMode.regex) {
      _regexFocus.requestFocus();
    } else {
      _pendingInputFocus.requestFocus();
    }
  }

  void _flushPendingText() {
    final pending = _pendingInputCtrl.text;
    if (pending.isEmpty) return;
    if (_segments.isNotEmpty && _segments.last is TextTemplateSegment) {
      final prev = _segments.removeLast() as TextTemplateSegment;
      _segments.add(TextTemplateSegment(prev.text + pending));
    } else {
      _segments.add(TextTemplateSegment(pending));
    }
    _pendingInputCtrl.clear();
  }

  void _insertFieldBlock(FilenameTemplateField field) {
    if (!field.allowMultiple && _usedFields().contains(field)) return;
    setState(() {
      _flushPendingText();
      _segments.add(FieldTemplateSegment(field));
    });
    _pendingInputFocus.requestFocus();
  }

  void _insertSeparator(String sep) {
    final nextText = _pendingInputCtrl.text + sep;
    _pendingInputCtrl.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextText.length),
    );
    _pendingInputFocus.requestFocus();
  }

  void _insertRegexSnippet(String snippet) {
    final text = _regexCtrl.text;
    final sel = _regexCtrl.selection;
    final start = sel.isValid && sel.start >= 0 ? sel.start : text.length;
    final end = sel.isValid && sel.end >= 0 ? sel.end : text.length;
    final nextText = text.replaceRange(start, end, snippet);
    _regexCtrl.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: start + snippet.length),
    );
    _regexFocus.requestFocus();
  }

  void _removeSegmentAt(int index) {
    if (index < 0 || index >= _segments.length) return;
    setState(() {
      _segments.removeAt(index);
      _mergeAdjacentTextSegments();
    });
    _pendingInputFocus.requestFocus();
  }

  void _mergeAdjacentTextSegments() {
    final merged = <TemplateSegment>[];
    for (final seg in _segments) {
      if (seg is TextTemplateSegment) {
        if (seg.text.isEmpty) continue;
        if (merged.isNotEmpty && merged.last is TextTemplateSegment) {
          final prev = merged.removeLast() as TextTemplateSegment;
          merged.add(TextTemplateSegment(prev.text + seg.text));
        } else {
          merged.add(seg);
        }
      } else {
        merged.add(seg);
      }
    }
    _segments
      ..clear()
      ..addAll(merged);
  }

  void _clearComposer() {
    setState(() {
      if (_mode == _ComposerMode.regex) {
        _regexCtrl.clear();
      } else {
        _segments.clear();
        _pendingInputCtrl.clear();
      }
      _editingRuleIndex = null;
    });
    if (_mode == _ComposerMode.regex) {
      _regexFocus.requestFocus();
    } else {
      _pendingInputFocus.requestFocus();
    }
  }

  void _loadPatternIntoComposer(String pattern, {int? editingIndex}) {
    setState(() {
      if (FilenameTemplateParser.isRegexPattern(pattern)) {
        _mode = _ComposerMode.regex;
        final source = FilenameTemplateParser.extractRegexSource(pattern);
        _regexCtrl.value = TextEditingValue(
          text: source,
          selection: TextSelection.collapsed(offset: source.length),
        );
      } else {
        _mode = _ComposerMode.blocks;
        final parsed = FilenameTemplateParser.parseSegments(pattern);
        _segments
          ..clear()
          ..addAll(parsed);
        _pendingInputCtrl.clear();
      }
      _editingRuleIndex = editingIndex;
    });
  }

  KeyEventResult _handleBackspaceKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey != LogicalKeyboardKey.backspace) {
      return KeyEventResult.ignored;
    }
    if (_pendingInputCtrl.text.isNotEmpty || _segments.isEmpty) {
      return KeyEventResult.ignored;
    }

    setState(() {
      final last = _segments.removeLast();
      if (last is TextTemplateSegment && last.text.length > 1) {
        final shortened = last.text.substring(0, last.text.length - 1);
        _pendingInputCtrl.value = TextEditingValue(
          text: shortened,
          selection: TextSelection.collapsed(offset: shortened.length),
        );
      }
    });
    return KeyEventResult.handled;
  }

  bool _commitComposerToList() {
    if (!_hasComposerContent) return false;
    if (_currentValidationError() != null) return false;

    final pattern = _currentPattern();
    if (pattern.isEmpty) return false;

    setState(() {
      if (_editingRuleIndex != null &&
          _editingRuleIndex! >= 0 &&
          _editingRuleIndex! < _savedTemplates.length) {
        _savedTemplates[_editingRuleIndex!] = pattern;
        final deduped = <String>[];
        for (final item in _savedTemplates) {
          if (!deduped.contains(item)) deduped.add(item);
        }
        _savedTemplates = deduped;
      } else {
        _savedTemplates.remove(pattern);
        _savedTemplates.insert(0, pattern);
      }
      if (_mode == _ComposerMode.regex) {
        _regexCtrl.clear();
      } else {
        _segments.clear();
        _pendingInputCtrl.clear();
      }
      _editingRuleIndex = null;
    });
    return true;
  }

  void _saveAndClose() {
    if (_hasComposerContent) {
      if (_currentValidationError() != null) return;
      _commitComposerToList();
    }

    widget.controller.updateFilenameParsingRules(
      templates: _savedTemplates,
      splitArtistByAmpersand: _splitArtistByAmpersand,
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final validationError = _currentValidationError();
    final currentPattern = _currentPattern();
    final canCommitComposer = _hasComposerContent && validationError == null;
    final canSave = !_hasComposerContent || validationError == null;
    final usedFields = _usedFields();

    // 计算实时预览匹配：优先使用正在编辑的规则，否则尝试已保存列表
    final sampleStem = _sampleCtrl.text.trim();
    FilenameTemplateMatch? previewMatch;
    if (canCommitComposer) {
      previewMatch = FilenameTemplateParser.tryMatchStem(
        currentPattern,
        sampleStem,
        splitArtistByAmpersand: _splitArtistByAmpersand,
      );
    } else if (!_hasComposerContent) {
      for (final tpl in _savedTemplates) {
        final m = FilenameTemplateParser.tryMatchStem(
          tpl,
          sampleStem,
          splitArtistByAmpersand: _splitArtistByAmpersand,
        );
        if (m != null) {
          previewMatch = m;
          break;
        }
      }
    }

    return AlertDialog(
      title: Row(
        children: [
          Icon(
            _mode == _ComposerMode.regex
                ? Icons.code_rounded
                : Icons.extension_outlined,
            color: scheme.primary,
            size: 22,
          ),
          const SizedBox(width: 8),
          const Expanded(child: Text('自定义文件名解析格式')),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
        child: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 模式切换：积木拼装 / 正则模式（进阶）
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<_ComposerMode>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment<_ComposerMode>(
                        value: _ComposerMode.blocks,
                        icon: Icon(Icons.extension_outlined, size: 16),
                        label: Text('积木拼装'),
                      ),
                      ButtonSegment<_ComposerMode>(
                        value: _ComposerMode.regex,
                        icon: Icon(Icons.code_rounded, size: 16),
                        label: Text('正则模式 (进阶)'),
                      ),
                    ],
                    selected: {_mode},
                    onSelectionChanged: (selection) =>
                        _switchMode(selection.first),
                  ),
                ),
                const SizedBox(height: 12),

                if (_mode == _ComposerMode.blocks) ...[
                  Text(
                    '点击下方字段积木，在中间输入或点选固定符号 (如 [ ]、-)，未命中时自动回退内置规则',
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 10),
                  _buildVisualBlockInput(context, validationError),
                  if (validationError != null)
                    _buildValidationErrorRow(context, validationError),
                  const SizedBox(height: 12),
                  Text(
                    '点击插入字段积木',
                    style: textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final field in FilenameTemplateField.values)
                        _buildFieldPaletteChip(
                          context,
                          field: field,
                          disabled:
                              !field.allowMultiple &&
                              usedFields.contains(field),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '常用分隔符 (也可直接在上方输入框输入)',
                    style: textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final (label, value) in _quickSeparators)
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          label: Text(
                            label,
                            style: AppFonts.monoStyle(
                              textTheme.labelMedium,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onPressed: () => _insertSeparator(value),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '常用格式预设',
                    style: textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final preset in FilenameTemplateParser.presets)
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          avatar: Icon(
                            Icons.auto_awesome_outlined,
                            size: 14,
                            color: scheme.primary,
                          ),
                          label: Text(preset.name),
                          onPressed: () =>
                              _loadPatternIntoComposer(preset.pattern),
                        ),
                    ],
                  ),
                ] else ...[
                  Text(
                    '针对不含扩展名的文件名匹配，使用命名捕获组提取字段：(?<artist>...)、(?<title>...)、(?<album>...)、(?<track>...)',
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 10),
                  _buildRegexInput(context, validationError),
                  if (validationError != null)
                    _buildValidationErrorRow(context, validationError),
                  const SizedBox(height: 12),
                  Text(
                    '点击在光标处插入命名捕获组',
                    style: textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final (field, snippet) in _regexGroupSnippets)
                        _buildRegexGroupChip(
                          context,
                          field: field,
                          snippet: snippet,
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '常用正则示例',
                    style: textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final (name, source) in _regexPresets)
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          avatar: Icon(
                            Icons.code_rounded,
                            size: 14,
                            color: scheme.primary,
                          ),
                          label: Text(name),
                          onPressed: () {
                            _regexCtrl.value = TextEditingValue(
                              text: source,
                              selection: TextSelection.collapsed(
                                offset: source.length,
                              ),
                            );
                            _regexFocus.requestFocus();
                          },
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 14),

                // 实时示例解析预览卡片
                _buildLivePreviewCard(
                  context,
                  previewMatch: previewMatch,
                  hasActiveTemplate:
                      canCommitComposer ||
                      (!_hasComposerContent && _savedTemplates.isNotEmpty),
                ),
                const SizedBox(height: 10),

                // 多艺术家 `&` 分隔开关
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Row(
                    children: [
                      Flexible(child: Text('将 "&" / "＆" 识别为多艺术家分隔符')),
                      SizedBox(width: 4),
                      InfoIcon('例如将 "艺术家1&艺术家2" 拆分为多位艺术家'),
                    ],
                  ),
                  value: _splitArtistByAmpersand,
                  onChanged: (v) => setState(() => _splitArtistByAmpersand = v),
                ),
                //
                // 已保存的规则列表（支持多条按顺序优先匹配）
                if (_savedTemplates.isNotEmpty || canCommitComposer) ...[
                  const SizedBox(height: 6),
                  const Divider(),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text(
                        '已保存的规则 (按顺序优先匹配，共 ${_savedTemplates.length} 条)',
                        style: textTheme.labelMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      if (canCommitComposer)
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: _commitComposerToList,
                          icon: Icon(
                            _editingRuleIndex != null
                                ? Icons.check_outlined
                                : Icons.add_outlined,
                            size: 16,
                          ),
                          label: Text(
                            _editingRuleIndex != null ? '更新该条规则' : '加入规则列表',
                          ),
                        ),
                    ],
                  ),
                  if (_savedTemplates.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '点击右下角 "保存规则" 将自动加入上方规则并立即生效',
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  else ...[
                    const SizedBox(height: 6),
                    for (var i = 0; i < _savedTemplates.length; i++)
                      _buildSavedRuleRow(context, i, _savedTemplates[i]),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: canSave ? _saveAndClose : null,
          child: const Text('保存规则'),
        ),
      ],
    );
  }

  Widget _buildValidationErrorRow(BuildContext context, String message) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(Icons.info_outline, size: 14, color: scheme.error),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              message,
              style: textTheme.bodySmall?.copyWith(color: scheme.error),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRegexInput(BuildContext context, String? validationError) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return TextField(
      controller: _regexCtrl,
      focusNode: _regexFocus,
      maxLines: 2,
      minLines: 1,
      style: AppFonts.monoStyle(
        textTheme.bodyMedium,
        fontWeight: FontWeight.w500,
      ),
      decoration: InputDecoration(
        isDense: true,
        labelText: '正则表达式',
        hintText: r'^\[(?<artist>[^\]]+)\](?<title>.+)$',
        hintStyle: AppFonts.monoStyle(
          textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant.withValues(alpha: 0.65),
          ),
        ),
        enabledBorder: validationError != null
            ? OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: scheme.error, width: 1.5),
              )
            : null,
        focusedBorder: validationError != null
            ? OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: scheme.error, width: 1.5),
              )
            : null,
        suffixIcon: _regexCtrl.text.isNotEmpty
            ? IconButton(
                tooltip: '清空正则',
                onPressed: _clearComposer,
                icon: Icon(
                  Icons.clear_rounded,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
              )
            : null,
      ),
    );
  }

  Widget _buildRegexGroupChip(
    BuildContext context, {
    required FilenameTemplateField field,
    required String snippet,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final (bg, fg, _) = _fieldStyle(scheme, field);

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => _insertRegexSnippet(snippet),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                field.label,
                style: textTheme.labelSmall?.copyWith(
                  color: fg,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                snippet,
                style: AppFonts.monoStyle(
                  textTheme.labelSmall?.copyWith(
                    color: fg.withValues(alpha: 0.9),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVisualBlockInput(BuildContext context, String? validationError) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final hasError = validationError != null;
    final isFocused = _pendingInputFocus.hasFocus;

    return GestureDetector(
      onTap: () => _pendingInputFocus.requestFocus(),
      child: Focus(
        onKeyEvent: _handleBackspaceKey,
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: hasError
                  ? scheme.error
                  : isFocused
                  ? scheme.primary
                  : scheme.outlineVariant,
              width: (hasError || isFocused) ? 1.5 : 1.0,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 4,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (var i = 0; i < _segments.length; i++)
                      _buildSegmentChip(context, i, _segments[i]),
                    IntrinsicWidth(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minWidth: 80),
                        child: TextField(
                          controller: _pendingInputCtrl,
                          focusNode: _pendingInputFocus,
                          style: AppFonts.monoStyle(
                            textTheme.bodyMedium,
                            fontWeight: FontWeight.w500,
                          ),
                          decoration: InputDecoration(
                            isDense: true,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            filled: false,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 4,
                            ),
                            hintText: _segments.isEmpty
                                ? '输入符号或点击下方积木，如 [艺术家]标题'
                                : '输入分隔符...',
                            hintStyle: textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant.withValues(
                                alpha: 0.7,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (_hasComposerContent)
                IconButton(
                  tooltip: '清空当前组合',
                  visualDensity: VisualDensity.compact,
                  onPressed: _clearComposer,
                  icon: Icon(
                    Icons.clear_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSegmentChip(
    BuildContext context,
    int index,
    TemplateSegment segment,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    switch (segment) {
      case TextTemplateSegment(:final text):
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.8),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.7),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                text == ' ' ? '␣' : text,
                style: AppFonts.monoStyle(
                  textTheme.bodyMedium,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 2),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => _removeSegmentAt(index),
                child: Icon(
                  Icons.close_rounded,
                  size: 13,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        );
      case FieldTemplateSegment(:final field):
        final (bg, fg, icon) = _fieldStyle(scheme, field);
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: fg),
              const SizedBox(width: 4),
              Text(
                field.label,
                style: textTheme.labelMedium?.copyWith(
                  color: fg,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 4),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => _removeSegmentAt(index),
                child: Icon(Icons.close_rounded, size: 13, color: fg),
              ),
            ],
          ),
        );
    }
  }

  Widget _buildFieldPaletteChip(
    BuildContext context, {
    required FilenameTemplateField field,
    required bool disabled,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final (bg, fg, icon) = _fieldStyle(scheme, field);

    return Opacity(
      opacity: disabled ? 0.45 : 1.0,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: disabled ? null : () => _insertFieldBlock(field),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  disabled ? Icons.check_rounded : icon,
                  size: 14,
                  color: fg,
                ),
                const SizedBox(width: 5),
                Text(
                  field.label,
                  style: textTheme.labelMedium?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLivePreviewCard(
    BuildContext context, {
    required FilenameTemplateMatch? previewMatch,
    required bool hasActiveTemplate,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: previewMatch != null
            ? scheme.primaryContainer.withValues(alpha: 0.25)
            : scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: previewMatch != null
              ? scheme.primary.withValues(alpha: 0.45)
              : scheme.outlineVariant.withValues(alpha: 0.7),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                previewMatch != null
                    ? Icons.check_circle_outline
                    : Icons.preview_outlined,
                size: 16,
                color: previewMatch != null
                    ? scheme.primary
                    : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Text(
                '实时解析预览',
                style: textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: previewMatch != null
                      ? scheme.primary
                      : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _sampleCtrl,
            style: AppFonts.monoStyle(textTheme.bodySmall),
            decoration: const InputDecoration(
              isDense: true,
              labelText: '测试文件名 (不含扩展名)',
              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            ),
          ),
          const SizedBox(height: 8),
          if (previewMatch != null)
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (previewMatch.artists.isNotEmpty)
                  _previewBadge(
                    context,
                    field: FilenameTemplateField.artist,
                    value: previewMatch.artistText,
                  ),
                if (previewMatch.title != null)
                  _previewBadge(
                    context,
                    field: FilenameTemplateField.title,
                    value: previewMatch.title!,
                  ),
                if (previewMatch.album != null)
                  _previewBadge(
                    context,
                    field: FilenameTemplateField.album,
                    value: previewMatch.album!,
                  ),
                if (previewMatch.trackNumber != null)
                  _previewBadge(
                    context,
                    field: FilenameTemplateField.trackNumber,
                    value: '${previewMatch.trackNumber}',
                  ),
              ],
            )
          else
            Text(
              hasActiveTemplate
                  ? '当前规则未匹配此示例文件名 (匹配时会自动尝试下一条或回退内置规则)'
                  : _mode == _ComposerMode.regex
                  ? '在上方输入含命名捕获组的正则表达式即可实时预览'
                  : '在上方拼装积木或选择预设即可实时预览',
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }

  Widget _previewBadge(
    BuildContext context, {
    required FilenameTemplateField field,
    required String value,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final (bg, fg, _) = _fieldStyle(scheme, field);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        '${field.label}：$value',
        style: textTheme.bodySmall?.copyWith(
          color: fg,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildSavedRuleRow(BuildContext context, int index, String pattern) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isRegex = FilenameTemplateParser.isRegexPattern(pattern);
    final isEditing = _editingRuleIndex == index;

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isEditing
            ? scheme.primaryContainer.withValues(alpha: 0.3)
            : scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isEditing
              ? scheme.primary.withValues(alpha: 0.6)
              : scheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: Row(
        children: [
          Text(
            '${index + 1}.',
            style: textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () =>
                  _loadPatternIntoComposer(pattern, editingIndex: index),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: isRegex
                    ? Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.secondaryContainer,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '正则',
                              style: textTheme.labelSmall?.copyWith(
                                color: scheme.onSecondaryContainer,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              FilenameTemplateParser.extractRegexSource(
                                pattern,
                              ),
                              style: AppFonts.monoStyle(textTheme.bodySmall),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      )
                    : Wrap(
                        spacing: 3,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          for (final seg
                              in FilenameTemplateParser.parseSegments(pattern))
                            switch (seg) {
                              TextTemplateSegment(:final text) => Text(
                                text == ' ' ? '␣' : text,
                                style: AppFonts.monoStyle(
                                  textTheme.bodySmall,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              FieldTemplateSegment(:final field) => Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: _fieldStyle(scheme, field).$1,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  field.label,
                                  style: textTheme.labelSmall?.copyWith(
                                    color: _fieldStyle(scheme, field).$2,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            },
                        ],
                      ),
              ),
            ),
          ),
          if (index > 0)
            IconButton(
              tooltip: '提高优先级',
              visualDensity: VisualDensity.compact,
              iconSize: 16,
              onPressed: () {
                setState(() {
                  final item = _savedTemplates.removeAt(index);
                  _savedTemplates.insert(index - 1, item);
                  if (_editingRuleIndex == index) {
                    _editingRuleIndex = index - 1;
                  } else if (_editingRuleIndex == index - 1) {
                    _editingRuleIndex = index;
                  }
                });
              },
              icon: const Icon(Icons.arrow_upward_rounded),
            ),
          IconButton(
            tooltip: '删除规则',
            visualDensity: VisualDensity.compact,
            iconSize: 16,
            onPressed: () {
              setState(() {
                _savedTemplates.removeAt(index);
                if (_editingRuleIndex == index) {
                  _editingRuleIndex = null;
                } else if (_editingRuleIndex != null &&
                    _editingRuleIndex! > index) {
                  _editingRuleIndex = _editingRuleIndex! - 1;
                }
              });
            },
            icon: Icon(Icons.delete_outline, color: scheme.error),
          ),
        ],
      ),
    );
  }

  static (Color bg, Color fg, IconData icon) _fieldStyle(
    ColorScheme scheme,
    FilenameTemplateField field,
  ) {
    return switch (field) {
      FilenameTemplateField.artist => (
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
        Icons.person_outline,
      ),
      FilenameTemplateField.title => (
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
        Icons.music_note_outlined,
      ),
      FilenameTemplateField.album => (
        scheme.secondaryContainer,
        scheme.onSecondaryContainer,
        Icons.album_outlined,
      ),
      FilenameTemplateField.trackNumber => (
        scheme.surfaceContainerHighest,
        scheme.onSurface,
        Icons.tag_rounded,
      ),
      FilenameTemplateField.ignore => (
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
        Icons.more_horiz_rounded,
      ),
    };
  }
}
