import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../controllers/workbench_controller.dart';
import '../../models/audio_track.dart';
import '../../services/providers/music_metadata_provider.dart';
import '../file_picker_filters.dart';

/// 多选批量编辑面板：统一修改多首曲目的公共元数据字段
class BatchEditPanel extends StatefulWidget {
  final WorkbenchController controller;
  final Set<int> selectedIndices;

  const BatchEditPanel({
    super.key,
    required this.controller,
    required this.selectedIndices,
  });

  @override
  State<BatchEditPanel> createState() => _BatchEditPanelState();
}

class _BatchEditPanelState extends State<BatchEditPanel> {
  final _artistCtrl = TextEditingController();
  final _albumCtrl = TextEditingController();
  final _albumArtistCtrl = TextEditingController();
  final _yearCtrl = TextEditingController();
  final _genreCtrl = TextEditingController();
  final _composerCtrl = TextEditingController();
  final _commentCtrl = TextEditingController();

  bool _applyArtist = false;
  bool _applyAlbum = false;
  bool _applyAlbumArtist = false;
  bool _applyYear = false;
  bool _applyGenre = false;
  bool _applyComposer = false;
  bool _applyComment = false;
  bool _applyCover = false;

  Uint8List? _batchCoverBytes;
  String? _batchCoverMime;
  String _selectionSignature = '';

  @override
  void initState() {
    super.initState();
    _resetFromSelection();
  }

  @override
  void didUpdateWidget(covariant BatchEditPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextSig = _computeSignature(widget.selectedIndices);
    if (nextSig != _selectionSignature) {
      _resetFromSelection();
    }
  }

  @override
  void dispose() {
    _artistCtrl.dispose();
    _albumCtrl.dispose();
    _albumArtistCtrl.dispose();
    _yearCtrl.dispose();
    _genreCtrl.dispose();
    _composerCtrl.dispose();
    _commentCtrl.dispose();
    super.dispose();
  }

  String _computeSignature(Set<int> indices) {
    final sorted = indices.toList()..sort();
    return sorted.join(',');
  }

  List<AudioTrack> _selectedTracks() {
    final sorted = widget.selectedIndices.toList()..sort();
    return [
      for (final i in sorted)
        if (i >= 0 && i < widget.controller.tracks.length)
          widget.controller.tracks[i],
    ];
  }

  String? _commonString(
    List<AudioTrack> tracks,
    String? Function(AudioTrack t) getter,
  ) {
    if (tracks.isEmpty) return null;
    final first = getter(tracks.first)?.trim() ?? '';
    for (final t in tracks.skip(1)) {
      if ((getter(t)?.trim() ?? '') != first) return null;
    }
    return first;
  }

  void _resetFromSelection() {
    _selectionSignature = _computeSignature(widget.selectedIndices);
    final tracks = _selectedTracks();
    _artistCtrl.text = _commonString(tracks, (t) => t.artist) ?? '';
    _albumCtrl.text = _commonString(tracks, (t) => t.album) ?? '';
    _albumArtistCtrl.text = _commonString(tracks, (t) => t.albumArtist) ?? '';
    _yearCtrl.text = _commonString(tracks, (t) => t.year?.toString()) ?? '';
    _genreCtrl.text = _commonString(tracks, (t) => t.genre) ?? '';
    _composerCtrl.text = _commonString(tracks, (t) => t.composer) ?? '';
    _commentCtrl.text = _commonString(tracks, (t) => t.comment) ?? '';

    _applyArtist = false;
    _applyAlbum = false;
    _applyAlbumArtist = false;
    _applyYear = false;
    _applyGenre = false;
    _applyComposer = false;
    _applyComment = false;
    _applyCover = false;
    _batchCoverBytes = null;
    _batchCoverMime = null;
  }

  bool get _hasAnySelectedField =>
      _applyArtist ||
      _applyAlbum ||
      _applyAlbumArtist ||
      _applyYear ||
      _applyGenre ||
      _applyComposer ||
      _applyComment ||
      _applyCover;

  BatchTagPatch _buildPatch() {
    String? norm(TextEditingController ctrl) {
      final t = ctrl.text.trim();
      return t.isEmpty ? null : t;
    }

    return BatchTagPatch(
      applyArtist: _applyArtist,
      artist: norm(_artistCtrl),
      applyAlbum: _applyAlbum,
      album: norm(_albumCtrl),
      applyAlbumArtist: _applyAlbumArtist,
      albumArtist: norm(_albumArtistCtrl),
      applyYear: _applyYear,
      year: int.tryParse(_yearCtrl.text.trim()),
      applyGenre: _applyGenre,
      genre: norm(_genreCtrl),
      applyComposer: _applyComposer,
      composer: norm(_composerCtrl),
      applyComment: _applyComment,
      comment: norm(_commentCtrl),
      applyCover: _applyCover,
      coverBytes: _batchCoverBytes,
      coverMime: _batchCoverMime,
    );
  }

  Future<void> _pickBatchCover() async {
    final file = await FilePicker.pickFile(
      dialogTitle: '选择要批量应用的封面图片',
      type: FileType.custom,
      allowedExtensions: FilePickerFilters.coverImageExtensions(),
    );
    final path = file?.path;
    if (path == null) return;
    final rawBytes = await File(path).readAsBytes();
    final rawMime =
        CoverDownloadHelper.detectImageMime(rawBytes, null) ?? 'image/jpeg';
    final processed = await widget.controller.processCoverWithConfig(
      rawBytes,
      rawMime,
    );
    if (!mounted) return;
    setState(() {
      _batchCoverBytes = processed.bytes;
      _batchCoverMime = processed.mime;
      _applyCover = true;
    });
    if (processed.bytes.length < rawBytes.length) {
      final beforeKb = (rawBytes.length / 1024).toStringAsFixed(0);
      final afterKb = (processed.bytes.length / 1024).toStringAsFixed(0);
      widget.controller.notifyInfo('批量封面已按设置压缩：$beforeKb KB → $afterKb KB');
    }
  }

  Future<void> _applyAndSave() async {
    final patch = _buildPatch();
    if (patch.isEmpty) return;
    final targets = Set<int>.from(widget.selectedIndices);
    widget.controller.applyBatchEdits(targets, patch);
    await widget.controller.saveAllUnsavedTracks(targetIndices: targets);
    if (mounted) {
      setState(_resetFromSelection);
    }
  }

  void _applyDraftOnly() {
    final patch = _buildPatch();
    if (patch.isEmpty) return;
    widget.controller.applyBatchEdits(widget.selectedIndices, patch);
    setState(_resetFromSelection);
  }

  @override
  Widget build(BuildContext context) {
    final tracks = _selectedTracks();
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return ValueListenableBuilder<StatusSnapshot>(
      valueListenable: widget.controller.statusNotifier,
      builder: (context, status, _) {
        final isGlobalBusy = status.isGlobalBusy;
        return SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 顶部批量操作栏
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.checklist_rtl_outlined,
                            color: scheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '批量编辑 · 已选 ${tracks.length} 首曲目',
                            style: textTheme.titleMedium,
                          ),
                          const Spacer(),
                          OutlinedButton.icon(
                            onPressed: widget.controller.clearMultiSelection,
                            icon: const Icon(Icons.close, size: 16),
                            label: const Text('退出多选'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final t in tracks.take(6))
                            Chip(
                              label: Text(
                                t.title ?? t.fileName,
                                overflow: TextOverflow.ellipsis,
                              ),
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                            ),
                          if (tracks.length > 6)
                            Chip(
                              label: Text('等共 ${tracks.length} 首'),
                              backgroundColor: scheme.secondaryContainer,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: (!isGlobalBusy && _hasAnySelectedField)
                                ? _applyAndSave
                                : null,
                            icon: const Icon(Icons.save_outlined, size: 18),
                            label: const Text('应用并保存所选'),
                          ),
                          FilledButton.tonalIcon(
                            onPressed: (!isGlobalBusy && _hasAnySelectedField)
                                ? _applyDraftOnly
                                : null,
                            icon: const Icon(
                              Icons.edit_note_outlined,
                              size: 18,
                            ),
                            label: const Text('仅应用到草稿'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _hasAnySelectedField
                                ? () => setState(_resetFromSelection)
                                : null,
                            icon: const Icon(Icons.restore_outlined, size: 18),
                            label: const Text('重置表单'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              // 批量字段表单卡片
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '勾选或直接输入需要统一修改的字段（未勾选的字段保持各曲目原值）',
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 14),
                      _buildBatchField(
                        label: '艺术家',
                        controller: _artistCtrl,
                        checked: _applyArtist,
                        isMixed: _commonString(tracks, (t) => t.artist) == null,
                        hint: '多艺术家请用英文分号 ; 分隔',
                        onToggle: (v) => setState(() => _applyArtist = v),
                      ),
                      const SizedBox(height: 10),
                      _buildBatchField(
                        label: '专辑',
                        controller: _albumCtrl,
                        checked: _applyAlbum,
                        isMixed: _commonString(tracks, (t) => t.album) == null,
                        onToggle: (v) => setState(() => _applyAlbum = v),
                      ),
                      const SizedBox(height: 10),
                      _buildBatchField(
                        label: '专辑艺术家',
                        controller: _albumArtistCtrl,
                        checked: _applyAlbumArtist,
                        isMixed:
                            _commonString(tracks, (t) => t.albumArtist) == null,
                        onToggle: (v) => setState(() => _applyAlbumArtist = v),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: _buildBatchField(
                              label: '年份',
                              controller: _yearCtrl,
                              checked: _applyYear,
                              isMixed:
                                  _commonString(
                                    tracks,
                                    (t) => t.year?.toString(),
                                  ) ==
                                  null,
                              hint: '例如 2024',
                              digitsOnly: true,
                              onToggle: (v) => setState(() => _applyYear = v),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _buildBatchField(
                              label: '流派',
                              controller: _genreCtrl,
                              checked: _applyGenre,
                              isMixed:
                                  _commonString(tracks, (t) => t.genre) == null,
                              onToggle: (v) => setState(() => _applyGenre = v),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _buildBatchField(
                        label: '作曲',
                        controller: _composerCtrl,
                        checked: _applyComposer,
                        isMixed:
                            _commonString(tracks, (t) => t.composer) == null,
                        onToggle: (v) => setState(() => _applyComposer = v),
                      ),
                      const SizedBox(height: 10),
                      _buildBatchField(
                        label: '备注',
                        controller: _commentCtrl,
                        checked: _applyComment,
                        isMixed:
                            _commonString(tracks, (t) => t.comment) == null,
                        onToggle: (v) => setState(() => _applyComment = v),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              // 批量封面设置卡片
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Checkbox(
                        value: _applyCover,
                        onChanged: (v) =>
                            setState(() => _applyCover = v ?? false),
                      ),
                      Container(
                        width: 64,
                        height: 64,
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: _applyCover
                                ? scheme.primary
                                : scheme.outlineVariant,
                          ),
                        ),
                        child: _batchCoverBytes != null
                            ? ClipRRect(
                                borderRadius: BorderRadius.circular(7),
                                child: Image.memory(
                                  _batchCoverBytes!,
                                  fit: BoxFit.cover,
                                  cacheWidth: 128,
                                ),
                              )
                            : const Icon(Icons.album_outlined, size: 28),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('批量替换封面', style: textTheme.titleSmall),
                            const SizedBox(height: 4),
                            Text(
                              !_applyCover
                                  ? '未勾选：保持各曲目现有封面不变'
                                  : _batchCoverBytes != null
                                  ? '已选择封面（${(_batchCoverBytes!.length / 1024).toStringAsFixed(0)} KB），将统一写入所选曲目'
                                  : '已勾选且未选图片：将清空所选曲目的内嵌封面',
                              style: textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        onPressed: isGlobalBusy ? null : _pickBatchCover,
                        icon: const Icon(Icons.image_outlined, size: 16),
                        label: const Text('选择封面图'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBatchField({
    required String label,
    required TextEditingController controller,
    required bool checked,
    required bool isMixed,
    required ValueChanged<bool> onToggle,
    String? hint,
    bool digitsOnly = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Checkbox(value: checked, onChanged: (v) => onToggle(v ?? false)),
        Expanded(
          child: TextField(
            controller: controller,
            inputFormatters: digitsOnly
                ? [FilteringTextInputFormatter.digitsOnly]
                : null,
            onChanged: (_) {
              if (!checked) onToggle(true);
            },
            decoration: InputDecoration(
              labelText: label,
              hintText: isMixed ? '<多值，保持不变>' : (hint ?? '输入新值，留空并勾选可清空'),
              enabledBorder: checked
                  ? OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(
                        color: scheme.primary.withValues(alpha: 0.75),
                        width: 1.4,
                      ),
                    )
                  : null,
            ),
          ),
        ),
      ],
    );
  }
}
