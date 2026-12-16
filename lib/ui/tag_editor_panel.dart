import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../controllers/workbench_controller.dart';
import '../models/audio_track.dart';
import '../models/metadata_candidate.dart';
import '../services/auto_tag_pipeline.dart';
import '../services/filename_parser.dart';
import '../services/providers/music_metadata_provider.dart';
import 'app_fonts.dart';
import 'file_picker_filters.dart';
import 'widgets/candidate_picker.dart';
import 'widgets/cover_section.dart';
import 'widgets/filename_pattern_dialog.dart';
import 'widgets/track_cover_builder.dart';

/// 右侧全功能标签编辑器：卡片式分组、字段差异高亮、单字段还原、封面预览与候选对比
class TagEditorPanel extends StatefulWidget {
  final WorkbenchController controller;
  final int trackIndex;

  const TagEditorPanel({
    super.key,
    required this.controller,
    required this.trackIndex,
  });

  @override
  State<TagEditorPanel> createState() => _TagEditorPanelState();
}

class _TagEditorPanelState extends State<TagEditorPanel> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _artistCtrl;
  late final TextEditingController _albumCtrl;
  late final TextEditingController _albumArtistCtrl;
  late final TextEditingController _yearCtrl;
  late final TextEditingController _trackNumCtrl;
  late final TextEditingController _trackTotalCtrl;
  late final TextEditingController _discNumCtrl;
  late final TextEditingController _discTotalCtrl;
  late final TextEditingController _genreCtrl;
  late final TextEditingController _composerCtrl;
  late final TextEditingController _commentCtrl;
  late final TextEditingController _lyricsCtrl;

  ValueListenable<AudioTrack>? _boundListenable;
  String _boundPath = '';
  int _syncedRevision = -1;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController();
    _artistCtrl = TextEditingController();
    _albumCtrl = TextEditingController();
    _albumArtistCtrl = TextEditingController();
    _yearCtrl = TextEditingController();
    _trackNumCtrl = TextEditingController();
    _trackTotalCtrl = TextEditingController();
    _discNumCtrl = TextEditingController();
    _discTotalCtrl = TextEditingController();
    _genreCtrl = TextEditingController();
    _composerCtrl = TextEditingController();
    _commentCtrl = TextEditingController();
    _lyricsCtrl = TextEditingController();
    _bindTrackListenable();
  }

  @override
  void didUpdateWidget(covariant TagEditorPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        oldWidget.trackIndex != widget.trackIndex) {
      _bindTrackListenable();
    } else {
      _onTrackChanged();
    }
  }

  void _bindTrackListenable() {
    _boundListenable?.removeListener(_onTrackChanged);
    _boundListenable = widget.controller.trackListenable(widget.trackIndex);
    _boundListenable!.addListener(_onTrackChanged);
    _syncFromTrack(_boundListenable!.value, force: true);
    if (!_boundListenable!.value.lyricsLoaded) {
      unawaited(widget.controller.ensureTrackLyricsLoaded(widget.trackIndex));
    }
  }

  void _onTrackChanged() {
    final track = _boundListenable?.value;
    if (track == null) return;
    if (track.filePath != _boundPath || track.syncRevision != _syncedRevision) {
      _syncFromTrack(track, force: true);
    }
  }

  void _syncFromTrack(AudioTrack track, {bool force = false}) {
    if (!force &&
        track.filePath == _boundPath &&
        track.syncRevision == _syncedRevision) {
      return;
    }
    _syncing = true;
    _boundPath = track.filePath;
    _syncedRevision = track.syncRevision;
    _setText(_titleCtrl, track.title ?? '');
    _setText(_artistCtrl, track.artist ?? '');
    _setText(_albumCtrl, track.album ?? '');
    _setText(_albumArtistCtrl, track.albumArtist ?? '');
    _setText(_yearCtrl, track.year?.toString() ?? '');
    _setText(_trackNumCtrl, track.trackNumber?.toString() ?? '');
    _setText(_trackTotalCtrl, track.trackTotal?.toString() ?? '');
    _setText(_discNumCtrl, track.discNumber?.toString() ?? '');
    _setText(_discTotalCtrl, track.discTotal?.toString() ?? '');
    _setText(_genreCtrl, track.genre ?? '');
    _setText(_composerCtrl, track.composer ?? '');
    _setText(_commentCtrl, track.comment ?? '');
    _setText(_lyricsCtrl, track.lyrics ?? '');
    _syncing = false;
  }

  static void _setText(TextEditingController ctrl, String value) {
    if (ctrl.text == value) return;
    ctrl.text = value;
  }

  @override
  void dispose() {
    _boundListenable?.removeListener(_onTrackChanged);
    _titleCtrl.dispose();
    _artistCtrl.dispose();
    _albumCtrl.dispose();
    _albumArtistCtrl.dispose();
    _yearCtrl.dispose();
    _trackNumCtrl.dispose();
    _trackTotalCtrl.dispose();
    _discNumCtrl.dispose();
    _discTotalCtrl.dispose();
    _genreCtrl.dispose();
    _composerCtrl.dispose();
    _commentCtrl.dispose();
    _lyricsCtrl.dispose();
    super.dispose();
  }

  void _pushDraftToController() {
    if (_syncing) return;
    final title = _titleCtrl.text.trim();
    final artist = _artistCtrl.text.trim();
    final album = _albumCtrl.text.trim();
    final albumArtist = _albumArtistCtrl.text.trim();
    final year = int.tryParse(_yearCtrl.text.trim());
    final trackNumber = int.tryParse(_trackNumCtrl.text.trim());
    final trackTotal = int.tryParse(_trackTotalCtrl.text.trim());
    final discNumber = int.tryParse(_discNumCtrl.text.trim());
    final discTotal = int.tryParse(_discTotalCtrl.text.trim());
    final genre = _genreCtrl.text.trim();
    final composer = _composerCtrl.text.trim();
    final comment = _commentCtrl.text.trim();
    final lyrics = _lyricsCtrl.text;
    final lyricsLoaded = _boundListenable?.value.lyricsLoaded ?? true;

    widget.controller.updateTrackDraft(
      widget.trackIndex,
      title: title,
      clearTitle: title.isEmpty,
      artist: artist,
      clearArtist: artist.isEmpty,
      album: album,
      clearAlbum: album.isEmpty,
      albumArtist: albumArtist,
      clearAlbumArtist: albumArtist.isEmpty,
      year: year,
      clearYear: year == null,
      trackNumber: trackNumber,
      clearTrackNumber: trackNumber == null,
      trackTotal: trackTotal,
      clearTrackTotal: trackTotal == null,
      discNumber: discNumber,
      clearDiscNumber: discNumber == null,
      discTotal: discTotal,
      clearDiscTotal: discTotal == null,
      genre: genre,
      clearGenre: genre.isEmpty,
      composer: composer,
      clearComposer: composer.isEmpty,
      comment: comment,
      clearComment: comment.isEmpty,
      lyrics: lyricsLoaded ? lyrics : null,
      clearLyrics: lyricsLoaded && lyrics.trim().isEmpty,
    );
  }

  Future<void> _pickCoverImage() async {
    final file = await FilePicker.pickFile(
      dialogTitle: '选择封面图片',
      type: FileType.custom,
      allowedExtensions: FilePickerFilters.coverImageExtensions(),
    );
    final path = file?.path;
    if (path == null) return;
    final bytes = await File(path).readAsBytes();
    final mime =
        CoverDownloadHelper.detectImageMime(bytes, null) ?? 'image/jpeg';
    await widget.controller.applyLocalCoverDraft(
      widget.trackIndex,
      bytes,
      mime,
    );
  }

  void _removeCover() {
    widget.controller.updateTrackCoverDraft(widget.trackIndex, null, null);
  }

  @override
  Widget build(BuildContext context) {
    final listenable = _boundListenable;
    if (listenable == null) return const SizedBox.shrink();

    return ValueListenableBuilder<AudioTrack>(
      valueListenable: listenable,
      builder: (context, track, _) {
        return ValueListenableBuilder<AutoTagConfig>(
          valueListenable: widget.controller.configNotifier,
          builder: (context, config, _) {
            return ValueListenableBuilder<StatusSnapshot>(
              valueListenable: widget.controller.statusNotifier,
              builder: (context, status, _) {
                return ValueListenableBuilder<Set<String>>(
                  valueListenable: widget.controller.busyPathsNotifier,
                  builder: (context, busyPaths, _) {
                    final isTrackBusy =
                        status.isGlobalBusy ||
                        busyPaths.contains(track.filePath);
                    return _buildEditorBody(
                      context,
                      track,
                      config,
                      isTrackBusy,
                    );
                  },
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _buildEditorBody(
    BuildContext context,
    AudioTrack track,
    AutoTagConfig config,
    bool isTrackBusy,
  ) {
    final queryPreview = FilenameParser.buildQuery(
      track,
      customTemplates: config.filenameTemplates,
      splitArtistByAmpersand: config.splitArtistByAmpersand,
    );
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final lyricsModified = track.isFieldModified(TrackField.lyrics);
    final lyricsLineCount =
        track.lyricsLoaded &&
            track.lyrics != null &&
            track.lyrics!.trim().isNotEmpty
        ? track.lyrics!.split('\n').length
        : 0;
    final yearText = _yearCtrl.text.trim();
    final parsedYear = int.tryParse(yearText);
    final yearError =
        yearText.isNotEmpty &&
            (parsedYear == null || parsedYear < 1900 || parsedYear > 2100)
        ? '建议填写 1900-2100 之间的年份'
        : null;

    return Column(
      children: [
        // 顶部固定操作条（不随下方表单滚动消失）
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          decoration: BoxDecoration(
            color: scheme.surface,
            border: Border(
              bottom: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.65),
              ),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Tooltip(
                      message: '保存当前歌曲修改 (Ctrl + S)',
                      child: FilledButton.icon(
                        onPressed: (!isTrackBusy && track.hasUnsavedEdits)
                            ? () => widget.controller.saveTrackEdits(
                                widget.trackIndex,
                              )
                            : null,
                        icon:
                            isTrackBusy &&
                                track.status == TrackProcessStatus.writing
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.save_outlined, size: 17),
                        label: Text(track.hasUnsavedEdits ? '保存标签*' : '已保存'),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: (!isTrackBusy && track.hasUnsavedEdits)
                          ? () => widget.controller.revertTrackEdits(
                              widget.trackIndex,
                            )
                          : null,
                      icon: const Icon(Icons.restore_outlined, size: 17),
                      label: const Text('还原全部'),
                    ),
                    Tooltip(
                      message: '三平台自动匹配并填入预览 (Ctrl + Enter)',
                      child: FilledButton.tonalIcon(
                        onPressed: isTrackBusy
                            ? null
                            : () => widget.controller.searchSingleTrack(
                                widget.trackIndex,
                                fillDraftOnHighConfidence: true,
                              ),
                        icon:
                            isTrackBusy &&
                                track.status == TrackProcessStatus.searching
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(
                                Icons.auto_fix_high_outlined,
                                size: 17,
                              ),
                        label: const Text('匹配并预览'),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: isTrackBusy
                          ? null
                          : () => widget.controller.searchSingleTrack(
                              widget.trackIndex,
                              fillDraftOnHighConfidence: false,
                            ),
                      icon: const Icon(Icons.manage_search_outlined, size: 17),
                      label: const Text('搜索候选'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        // 可滚动主体内容
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 匹配依据提示条
                _buildQueryBasisBanner(
                  context,
                  track: track,
                  queryPreview: queryPreview,
                  isTrackBusy: isTrackBusy,
                ),

                // 错误提示条
                if (track.errorMessage != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.errorContainer.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: scheme.error.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.error_outline,
                          size: 16,
                          color: scheme.error,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            track.errorMessage!,
                            style: textTheme.bodySmall?.copyWith(
                              color: scheme.onErrorContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                // 候选结果对比区
                if (track.candidates.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  CandidatePicker(
                    track: track,
                    isBusy: isTrackBusy,
                    onSelectCandidate: (cand) => widget.controller
                        .previewCandidateInEditor(widget.trackIndex, cand),
                  ),
                ],

                const SizedBox(height: 14),

                // 卡片 1：基础信息（封面 + 标题/艺术家/专辑）
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _sectionTitle(
                          context,
                          Icons.music_note_outlined,
                          '基础信息',
                        ),
                        const SizedBox(height: 14),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            TrackCoverBuilder(
                              coverStore: widget.controller.coverStore,
                              filePath: track.filePath,
                              hasSavedCover: track.hasSavedCover,
                              coverDirty: track.coverDirty,
                              draftCoverBytes: track.draftCoverBytes,
                              builder: (context, coverBytes) => CoverSection(
                                track: track,
                                coverBytes: coverBytes,
                                isBusy: isTrackBusy,
                                onFetchOnline: () =>
                                    widget.controller.fetchOnlineCoverForTrack(
                                      widget.trackIndex,
                                    ),
                                onPickLocal: _pickCoverImage,
                                onCompress: () =>
                                    widget.controller.compressTrackCover(
                                      widget.trackIndex,
                                    ),
                                onRemove: _removeCover,
                                onRevert: () =>
                                    widget.controller.revertTrackField(
                                      widget.trackIndex,
                                      TrackField.cover,
                                    ),
                                onDropImageBytes: (bytes, mime) => unawaited(
                                  widget.controller.applyLocalCoverDraft(
                                    widget.trackIndex,
                                    bytes,
                                    mime,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                children: [
                                  _buildField(
                                    context,
                                    track: track,
                                    field: TrackField.title,
                                    ctrl: _titleCtrl,
                                    hint: '歌曲标题',
                                    isTrackBusy: isTrackBusy,
                                  ),
                                  const SizedBox(height: 12),
                                  _buildField(
                                    context,
                                    track: track,
                                    field: TrackField.artist,
                                    ctrl: _artistCtrl,
                                    hint: '多艺术家请使用英文分号 ; 分隔',
                                    isTrackBusy: isTrackBusy,
                                  ),
                                  const SizedBox(height: 12),
                                  _buildField(
                                    context,
                                    track: track,
                                    field: TrackField.album,
                                    ctrl: _albumCtrl,
                                    hint: '专辑名称',
                                    isTrackBusy: isTrackBusy,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 14),

                // 卡片 2：扩展标签
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _sectionTitle(context, Icons.tag_outlined, '扩展标签'),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: _buildField(
                                context,
                                track: track,
                                field: TrackField.albumArtist,
                                ctrl: _albumArtistCtrl,
                                isTrackBusy: isTrackBusy,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _buildField(
                                context,
                                track: track,
                                field: TrackField.genre,
                                ctrl: _genreCtrl,
                                isTrackBusy: isTrackBusy,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: _buildField(
                                context,
                                track: track,
                                field: TrackField.year,
                                ctrl: _yearCtrl,
                                hint: '例如 2024',
                                digitsOnly: true,
                                maxLength: 4,
                                errorText: yearError,
                                isTrackBusy: isTrackBusy,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _buildField(
                                context,
                                track: track,
                                field: TrackField.composer,
                                ctrl: _composerCtrl,
                                isTrackBusy: isTrackBusy,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: _buildField(
                                context,
                                track: track,
                                field: TrackField.trackNumber,
                                ctrl: _trackNumCtrl,
                                digitsOnly: true,
                                isTrackBusy: isTrackBusy,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _buildField(
                                context,
                                track: track,
                                field: TrackField.trackTotal,
                                ctrl: _trackTotalCtrl,
                                digitsOnly: true,
                                isTrackBusy: isTrackBusy,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _buildField(
                                context,
                                track: track,
                                field: TrackField.discNumber,
                                ctrl: _discNumCtrl,
                                digitsOnly: true,
                                isTrackBusy: isTrackBusy,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _buildField(
                                context,
                                track: track,
                                field: TrackField.discTotal,
                                ctrl: _discTotalCtrl,
                                digitsOnly: true,
                                isTrackBusy: isTrackBusy,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        _buildField(
                          context,
                          track: track,
                          field: TrackField.comment,
                          ctrl: _commentCtrl,
                          isTrackBusy: isTrackBusy,
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 14),

                // 卡片 3：内嵌歌词
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            _sectionTitle(context, Icons.lyrics_outlined, '歌词'),
                            const SizedBox(width: 8),
                            ValueListenableBuilder(
                              valueListenable: widget.controller.configNotifier,
                              builder: (context, config, _) {
                                return Tooltip(
                                  message:
                                      '当前歌词写入位置：${config.lyricSaveTarget.displayName}\n可在右上角 "设置" 中更改',
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 1,
                                    ),
                                    decoration: BoxDecoration(
                                      color: scheme.secondaryContainer
                                          .withValues(alpha: 0.75),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      config.lyricSaveTarget.shortLabel,
                                      style: textTheme.labelSmall?.copyWith(
                                        color: scheme.onSecondaryContainer,
                                        fontSize: 10.5,
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                            const SizedBox(width: 6),
                            if (lyricsLineCount > 0)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.surfaceContainerHighest,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  '$lyricsLineCount 行',
                                  style: textTheme.labelSmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            if (lyricsModified) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.primaryContainer,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  '已修改',
                                  style: textTheme.labelSmall?.copyWith(
                                    color: scheme.onPrimaryContainer,
                                    fontSize: 10,
                                  ),
                                ),
                              ),
                            ],
                            const Spacer(),
                            if (lyricsModified)
                              Tooltip(
                                message:
                                    '还原歌词 (${track.originalFieldDisplayValue(TrackField.lyrics)})',
                                child: IconButton(
                                  onPressed: isTrackBusy
                                      ? null
                                      : () =>
                                            widget.controller.revertTrackField(
                                              widget.trackIndex,
                                              TrackField.lyrics,
                                            ),
                                  icon: const Icon(
                                    Icons.undo_rounded,
                                    size: 17,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                ),
                              ),
                            const SizedBox(width: 4),
                            FilledButton.tonalIcon(
                              onPressed: isTrackBusy
                                  ? null
                                  : () => widget.controller
                                        .fetchOnlineLyricsForTrack(
                                          widget.trackIndex,
                                        ),
                              icon: const Icon(
                                Icons.download_outlined,
                                size: 15,
                              ),
                              label: const Text('网络获取歌词'),
                              style: FilledButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _lyricsCtrl,
                          enabled: track.lyricsLoaded,
                          onChanged: (_) => _pushDraftToController(),
                          maxLines: 12,
                          minLines: 6,
                          style: AppFonts.monoStyle(
                            textTheme.bodySmall,
                            height: 1.45,
                          ),
                          decoration: InputDecoration(
                            hintText: !track.lyricsLoaded && track.hasSavedLyrics
                                ? '正在加载内嵌歌词...'
                                : '暂无内嵌歌词，可直接粘贴编辑，或点击 "网络获取歌词" / "匹配并预览"',
                            enabledBorder: lyricsModified
                                ? OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(8),
                                    borderSide: BorderSide(
                                      color: scheme.primary.withValues(
                                        alpha: 0.8,
                                      ),
                                      width: 1.5,
                                    ),
                                  )
                                : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 14),

                // 卡片 4：音频技术属性与文件路径
                Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 16,
                          runSpacing: 6,
                          children: [
                            _techChip(context, '格式', track.format ?? '未知'),
                            if (track.durationMs != null)
                              _techChip(
                                context,
                                '时长',
                                _formatDuration(track.durationMs!),
                              ),
                            if (track.bitrate != null)
                              _techChip(
                                context,
                                '比特率',
                                '${track.bitrate} kbps',
                              ),
                            if (track.sampleRate != null)
                              _techChip(
                                context,
                                '采样率',
                                '${(track.sampleRate! / 1000).toStringAsFixed(1)} kHz',
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Icon(
                              Icons.folder_outlined,
                              size: 15,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: SelectableText(
                                track.filePath,
                                style: AppFonts.monoStyle(
                                  textTheme.bodySmall,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            Tooltip(
                              message: '复制文件路径',
                              child: IconButton(
                                onPressed: () {
                                  Clipboard.setData(
                                    ClipboardData(text: track.filePath),
                                  );
                                  widget.controller.notifyInfo('已复制文件路径');
                                },
                                icon: const Icon(Icons.copy_outlined, size: 15),
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _sectionTitle(BuildContext context, IconData icon, String title) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 17, color: scheme.primary),
        const SizedBox(width: 6),
        Text(
          title,
          style: Theme.of(context).textTheme.titleSmall
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
      ],
    );
  }

  Widget _techChip(BuildContext context, String label, String value) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$label: ',
          style: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        ),
        Text(
          value,
          style: textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
        ),
      ],
    );
  }

  Widget _buildField(
    BuildContext context, {
    required AudioTrack track,
    required TrackField field,
    required TextEditingController ctrl,
    required bool isTrackBusy,
    String? hint,
    bool digitsOnly = false,
    int? maxLength,
    String? errorText,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final isModified = track.isFieldModified(field);

    return TextField(
      controller: ctrl,
      onChanged: (_) => _pushDraftToController(),
      keyboardType: digitsOnly ? TextInputType.number : null,
      inputFormatters: [
        if (digitsOnly) FilteringTextInputFormatter.digitsOnly,
        if (maxLength != null) LengthLimitingTextInputFormatter(maxLength),
      ],
      decoration: InputDecoration(
        labelText: isModified ? '${field.label} •' : field.label,
        hintText: hint,
        errorText: errorText,
        enabledBorder: isModified
            ? OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(
                  color: scheme.primary.withValues(alpha: 0.8),
                  width: 1.5,
                ),
              )
            : null,
        suffixIcon: isModified
            ? Tooltip(
                message:
                    '还原 "${field.label}" (原值: ${track.originalFieldDisplayValue(field)})',
                child: IconButton(
                  onPressed: isTrackBusy
                      ? null
                      : () => widget.controller.revertTrackField(
                          widget.trackIndex,
                          field,
                        ),
                  icon: Icon(
                    Icons.undo_rounded,
                    size: 16,
                    color: scheme.primary,
                  ),
                ),
              )
            : null,
      ),
    );
  }

  Widget _buildQueryBasisBanner(
    BuildContext context, {
    required AudioTrack track,
    required MetadataSearchQuery queryPreview,
    required bool isTrackBusy,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isUnparsed = queryPreview.isUnparsedFilenameFallback;
    final isTemplate = queryPreview.origin == SearchQueryOrigin.filenameTemplate;

    final String summaryText;
    final IconData leadingIcon;
    final Color bgColor;
    final Color fgColor;
    final Color? borderColor;

    if (queryPreview.origin == SearchQueryOrigin.embeddedTags) {
      summaryText =
          '匹配依据：标题 + 艺术家 (${queryPreview.title} / ${queryPreview.artistText})';
      leadingIcon = Icons.label_outline;
      bgColor = scheme.surfaceContainerHighest.withValues(alpha: 0.45);
      fgColor = scheme.onSurfaceVariant;
      borderColor = null;
    } else if (isTemplate) {
      final parts = <String>[
        if (queryPreview.title != null && queryPreview.title!.isNotEmpty)
          queryPreview.title!,
        if (queryPreview.artistText.isNotEmpty) queryPreview.artistText,
      ];
      summaryText = '匹配依据：自定义文件名格式 (${parts.join(' / ')})';
      leadingIcon = Icons.extension_outlined;
      bgColor = scheme.primaryContainer.withValues(alpha: 0.35);
      fgColor = scheme.onPrimaryContainer;
      borderColor = scheme.primary.withValues(alpha: 0.35);
    } else if (isUnparsed) {
      summaryText =
          '匹配依据：标题或艺术家缺失，内置规则未识别 (${queryPreview.rawKeyword})';
      leadingIcon = Icons.rule_folder_outlined;
      bgColor = scheme.tertiaryContainer.withValues(alpha: 0.35);
      fgColor = scheme.onTertiaryContainer;
      borderColor = scheme.tertiary.withValues(alpha: 0.45);
    } else {
      summaryText = '匹配依据：标题或艺术家缺失，回退文件名 (${queryPreview.rawKeyword})';
      leadingIcon = Icons.description_outlined;
      bgColor = scheme.surfaceContainerHighest.withValues(alpha: 0.45);
      fgColor = scheme.onSurfaceVariant;
      borderColor = null;
    }

    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: 12,
        vertical: (isUnparsed || isTemplate) ? 5 : 7,
      ),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
        border: borderColor != null ? Border.all(color: borderColor) : null,
      ),
      child: Row(
        children: [
          Icon(leadingIcon, size: 15, color: fgColor),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              summaryText,
              style: textTheme.bodySmall?.copyWith(color: fgColor),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (isUnparsed) ...[
            const SizedBox(width: 8),
            FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                textStyle: textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: isTrackBusy
                  ? null
                  : () => showFilenamePatternDialog(
                      context,
                      controller: widget.controller,
                      sampleFilePath: track.filePath,
                    ),
              icon: const Icon(Icons.extension_outlined, size: 14),
              label: const Text('自定义格式'),
            ),
          ] else if (isTemplate) ...[
            const SizedBox(width: 6),
            TextButton(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                textStyle: textTheme.labelSmall,
              ),
              onPressed: isTrackBusy
                  ? null
                  : () => showFilenamePatternDialog(
                      context,
                      controller: widget.controller,
                      sampleFilePath: track.filePath,
                    ),
              child: const Text('调整格式'),
            ),
          ],
        ],
      ),
    );
  }

  static String _formatDuration(int durationMs) {
    final totalSec = durationMs ~/ 1000;
    final minutes = totalSec ~/ 60;
    final seconds = totalSec % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }
}
