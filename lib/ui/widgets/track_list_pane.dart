import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../controllers/workbench_controller.dart';
import '../../models/audio_track.dart';
import 'track_cover_builder.dart';

/// 左侧曲目列表面板：支持模糊搜索、状态筛选、新增/删除、多选勾选框、右键菜单与细粒度列表项
class TrackListPane extends StatefulWidget {
  final WorkbenchController controller;
  final FocusNode searchFocusNode;
  final VoidCallback onPickFiles;
  final VoidCallback onPickFolder;
  final VoidCallback onRequestClear;
  final void Function(Set<int> indices) onRequestRemoveTracks;

  const TrackListPane({
    super.key,
    required this.controller,
    required this.searchFocusNode,
    required this.onPickFiles,
    required this.onPickFolder,
    required this.onRequestClear,
    required this.onRequestRemoveTracks,
  });

  @override
  State<TrackListPane> createState() => _TrackListPaneState();
}

class _TrackListPaneState extends State<TrackListPane> {
  late final TextEditingController _searchCtrl;
  final ValueNotifier<bool> _isScrollingNotifier = ValueNotifier<bool>(false);
  Timer? _scrollIdleTimer;

  @override
  void initState() {
    super.initState();
    _searchCtrl = TextEditingController(text: widget.controller.searchQuery);
  }

  @override
  void didUpdateWidget(covariant TrackListPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller.searchQuery != _searchCtrl.text) {
      _searchCtrl.text = widget.controller.searchQuery;
    }
  }

  @override
  void dispose() {
    _scrollIdleTimer?.cancel();
    _isScrollingNotifier.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification ||
        notification is ScrollUpdateNotification) {
      if (!_isScrollingNotifier.value) {
        _isScrollingNotifier.value = true;
      }
      _scrollIdleTimer?.cancel();
      _scrollIdleTimer = Timer(const Duration(milliseconds: 140), () {
        if (mounted && _isScrollingNotifier.value) {
          _isScrollingNotifier.value = false;
        }
      });
    } else if (notification is ScrollEndNotification) {
      _scrollIdleTimer?.cancel();
      // 略微延后 100ms，待滚动末帧呈帧完成后再放行 IO 线程图片解码
      _scrollIdleTimer = Timer(const Duration(milliseconds: 100), () {
        if (mounted && _isScrollingNotifier.value) {
          _isScrollingNotifier.value = false;
        }
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final filteredIndices = controller.filteredTrackIndices;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isSelectionMode = controller.isSelectionMode;

    return Column(
      children: [
        // 顶部搜索与列表管理工具条
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  focusNode: widget.searchFocusNode,
                  onChanged: controller.setSearchQuery,
                  decoration: InputDecoration(
                    hintText: '模糊搜索标题、艺术家、专辑或文件名 (Ctrl+F)',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 34,
                      minHeight: 34,
                    ),
                    suffixIcon: _searchCtrl.text.isNotEmpty
                        ? IconButton(
                            tooltip: '清除搜索',
                            icon: const Icon(Icons.close, size: 16),
                            onPressed: () {
                              _searchCtrl.clear();
                              controller.setSearchQuery('');
                            },
                          )
                        : null,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              PopupMenuButton<String>(
                tooltip: '添加曲目到列表',
                enabled: !controller.isGlobalBusy,
                icon: const Icon(Icons.add_rounded, size: 20),
                onSelected: (value) {
                  if (value == 'files') {
                    widget.onPickFiles();
                  } else if (value == 'folder') {
                    widget.onPickFolder();
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'files',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.audio_file_outlined, size: 18),
                      title: Text('添加音频文件'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'folder',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.folder_open_outlined, size: 18),
                      title: Text('添加音乐文件夹'),
                    ),
                  ),
                ],
              ),
              Tooltip(
                message: isSelectionMode ? '退出多选模式' : '开启多选模式',
                child: IconButton(
                  onPressed: controller.tracks.isEmpty
                      ? null
                      : controller.toggleSelectionMode,
                  isSelected: isSelectionMode,
                  icon: Icon(
                    isSelectionMode
                        ? Icons.checklist_rtl_rounded
                        : Icons.checklist_outlined,
                    size: 20,
                    color: isSelectionMode ? scheme.primary : null,
                  ),
                ),
              ),
              Tooltip(
                message: '清空曲目列表',
                child: IconButton(
                  onPressed: (controller.isBusy || controller.tracks.isEmpty)
                      ? null
                      : widget.onRequestClear,
                  icon: const Icon(Icons.delete_sweep_outlined, size: 20),
                ),
              ),
            ],
          ),
        ),
        // 筛选标签条
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: TrackFilterMode.values.map((mode) {
                final count = switch (mode) {
                  TrackFilterMode.all => controller.tracks.length,
                  TrackFilterMode.incomplete => controller.incompleteCount,
                  TrackFilterMode.needsReview => controller.needsReviewCount,
                  TrackFilterMode.unsaved => controller.unsavedCount,
                };
                return ChoiceChip(
                  label: Text('${mode.label} ($count)'),
                  selected: controller.filterMode == mode,
                  onSelected: (_) => controller.setFilterMode(mode),
                );
              }).toList(),
            ),
          ),
        ),
        // 多选批量管理条
        if (isSelectionMode)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            color: scheme.primaryContainer.withValues(alpha: 0.45),
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(Icons.checklist_rounded, size: 16, color: scheme.primary),
                const SizedBox(width: 2),
                Text(
                  '已选 ${controller.selectedIndices.length} 首',
                  style: textTheme.labelMedium?.copyWith(
                    color: scheme.onPrimaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 6),
                TextButton(
                  onPressed: filteredIndices.isEmpty
                      ? null
                      : controller.selectAllFiltered,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                  ),
                  child: const Text('全选'),
                ),
                TextButton(
                  onPressed: filteredIndices.isEmpty
                      ? null
                      : controller.invertFilteredSelection,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                  ),
                  child: const Text('反选'),
                ),
                TextButton.icon(
                  onPressed:
                      (controller.isGlobalBusy ||
                          controller.selectedIndices.isEmpty)
                      ? null
                      : () => widget.onRequestRemoveTracks(
                          Set<int>.from(controller.selectedIndices),
                        ),
                  style: TextButton.styleFrom(
                    foregroundColor: scheme.error,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                  ),
                  icon: const Icon(Icons.delete_outline, size: 15),
                  label: const Text('移除所选'),
                ),
                TextButton(
                  onPressed: controller.clearMultiSelection,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                  ),
                  child: const Text('退出'),
                ),
              ],
            ),
          ),
        const Divider(),
        // 曲目列表
        Expanded(
          child: filteredIndices.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.filter_list_off_outlined,
                        size: 36,
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.55),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        controller.searchQuery.isNotEmpty
                            ? '没有匹配「${controller.searchQuery}」的曲目'
                            : '当前筛选条件下没有曲目',
                        style: textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                )
              : NotificationListener<ScrollNotification>(
                  onNotification: _handleScrollNotification,
                  child: ListView.separated(
                    itemCount: filteredIndices.length,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    separatorBuilder: (_, _) => const Divider(indent: 66),
                    itemBuilder: (context, viewIdx) {
                      final realIndex = filteredIndices[viewIdx];
                      final isSelected = controller.selectedIndices.contains(
                        realIndex,
                      );
                      final isPrimarySelected =
                          realIndex == controller.selectedIndex;
                      return _TrackListTile(
                        key: ValueKey(controller.tracks[realIndex].filePath),
                        controller: controller,
                        trackIndex: realIndex,
                        isSelected: isSelected,
                        isPrimarySelected: isPrimarySelected,
                        showCheckbox: isSelectionMode,
                        isScrollingListenable: _isScrollingNotifier,
                        onTap: () {
                          final keys = HardwareKeyboard.instance;
                          if (keys.isShiftPressed) {
                            controller.selectTrackRange(realIndex);
                          } else if (keys.isControlPressed ||
                              keys.isMetaPressed) {
                            controller.toggleTrackSelection(realIndex);
                          } else if (isSelectionMode) {
                            controller.toggleTrackSelection(realIndex);
                          } else {
                            controller.selectTrack(realIndex);
                          }
                        },
                        onToggleCheckbox: () =>
                            controller.toggleTrackSelection(realIndex),
                        onRemoveSingle: () =>
                            widget.onRequestRemoveTracks({realIndex}),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}

/// 单条曲目项：仅订阅自身的 `ValueNotifier<AudioTrack>` 与忙碌路径集合，支持悬停删除与右键菜单
class _TrackListTile extends StatefulWidget {
  final WorkbenchController controller;
  final int trackIndex;
  final bool isSelected;
  final bool isPrimarySelected;
  final bool showCheckbox;
  final ValueListenable<bool> isScrollingListenable;
  final VoidCallback onTap;
  final VoidCallback onToggleCheckbox;
  final VoidCallback onRemoveSingle;

  const _TrackListTile({
    super.key,
    required this.controller,
    required this.trackIndex,
    required this.isSelected,
    required this.isPrimarySelected,
    required this.showCheckbox,
    required this.isScrollingListenable,
    required this.onTap,
    required this.onToggleCheckbox,
    required this.onRemoveSingle,
  });

  @override
  State<_TrackListTile> createState() => _TrackListTileState();
}

class _TrackListTileState extends State<_TrackListTile> {
  bool _hovering = false;

  Future<void> _showContextMenu(
    BuildContext context,
    TapDownDetails details,
    AudioTrack track,
    bool isTrackBusy,
  ) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final position = RelativeRect.fromRect(
      details.globalPosition & const Size(1, 1),
      Offset.zero & overlay.size,
    );

    final selected = await showMenu<String>(
      context: context,
      position: position,
      items: [
        PopupMenuItem(
          value: 'match',
          enabled: !isTrackBusy && !widget.controller.isGlobalBusy,
          child: const ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.auto_fix_high_outlined, size: 18),
            title: Text('匹配并预览'),
          ),
        ),
        if (track.hasUnsavedEdits)
          PopupMenuItem(
            value: 'save',
            enabled: !isTrackBusy && !widget.controller.isGlobalBusy,
            child: const ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.save_outlined, size: 18),
              title: Text('保存标签'),
            ),
          ),
        PopupMenuItem(
          value: 'toggle_select',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              widget.isSelected
                  ? Icons.check_box_outlined
                  : Icons.check_box_outline_blank,
              size: 18,
            ),
            title: Text(widget.isSelected ? '取消多选此项' : '加入多选'),
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'remove',
          enabled: !isTrackBusy && !widget.controller.isGlobalBusy,
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.delete_outline,
              size: 18,
              color: Theme.of(context).colorScheme.error,
            ),
            title: Text(
              '从列表移除',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ),
      ],
    );

    if (!mounted || selected == null) return;
    switch (selected) {
      case 'match':
        widget.controller.selectTrack(widget.trackIndex);
        widget.controller.searchSingleTrack(
          widget.trackIndex,
          fillDraftOnHighConfidence: true,
        );
      case 'save':
        widget.controller.saveTrackEdits(widget.trackIndex);
      case 'toggle_select':
        widget.onToggleCheckbox();
      case 'remove':
        widget.onRemoveSingle();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return ValueListenableBuilder<AudioTrack>(
      valueListenable: widget.controller.trackListenable(widget.trackIndex),
      builder: (context, track, _) {
        final displayTitle = track.title ?? track.fileName;
        final displaySub = [
          track.artist ?? '未知艺术家',
          track.album ?? '未知专辑',
        ].join(' · ');

        return ValueListenableBuilder<Set<String>>(
          valueListenable: widget.controller.busyPathsNotifier,
          builder: (context, busyPaths, _) {
            final isTrackBusy = busyPaths.contains(track.filePath);

            return MouseRegion(
              onEnter: (_) => setState(() => _hovering = true),
              onExit: (_) => setState(() => _hovering = false),
              child: GestureDetector(
                onSecondaryTapDown: (details) =>
                    _showContextMenu(context, details, track, isTrackBusy),
                child: Material(
                  color: widget.isSelected
                      ? scheme.primaryContainer.withValues(
                          alpha: widget.isPrimarySelected ? 0.55 : 0.35,
                        )
                      : Colors.transparent,
                  child: InkWell(
                    onTap: widget.onTap,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          if (widget.showCheckbox) ...[
                            SizedBox(
                              width: 28,
                              height: 28,
                              child: Checkbox(
                                value: widget.isSelected,
                                onChanged: (_) => widget.onToggleCheckbox(),
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                            const SizedBox(width: 4),
                          ],
                          _buildThumbnail(context, track),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    if (track.hasUnsavedEdits) ...[
                                      Tooltip(
                                        message: '有未保存的修改',
                                        child: Container(
                                          width: 7,
                                          height: 7,
                                          margin: const EdgeInsets.only(
                                            right: 6,
                                          ),
                                          decoration: BoxDecoration(
                                            color: scheme.primary,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                      ),
                                    ],
                                    Expanded(
                                      child: Text(
                                        displayTitle,
                                        style: textTheme.bodyMedium?.copyWith(
                                          fontWeight: widget.isSelected
                                              ? FontWeight.w600
                                              : FontWeight.w500,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  displaySub,
                                  style: textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 4),
                                _buildMetadataBadge(context, track),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          if (_hovering &&
                              !isTrackBusy &&
                              !widget.controller.isGlobalBusy)
                            Tooltip(
                              message: '从列表移除（不删除本地文件）',
                              child: IconButton(
                                onPressed: widget.onRemoveSingle,
                                icon: Icon(
                                  Icons.close_rounded,
                                  size: 16,
                                  color: scheme.onSurfaceVariant,
                                ),
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 26,
                                  minHeight: 26,
                                ),
                              ),
                            )
                          else
                            _buildStatusPill(context, track, isTrackBusy),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildThumbnail(BuildContext context, AudioTrack track) {
    final scheme = Theme.of(context).colorScheme;
    final fallback = Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Icon(
        Icons.music_note_outlined,
        size: 20,
        color: scheme.onSurfaceVariant,
      ),
    );
    if (!track.hasCover || !widget.controller.config.showListCoverThumbnails) {
      return fallback;
    }

    return TrackCoverBuilder(
      coverStore: widget.controller.thumbnailStore,
      filePath: track.filePath,
      hasSavedCover: track.hasSavedCover,
      coverDirty: track.coverDirty,
      draftCoverBytes: track.draftCoverBytes,
      isScrollingListenable: widget.isScrollingListenable,
      builder: (context, coverBytes) {
        if (coverBytes == null || coverBytes.isEmpty) return fallback;
        // 正常 96×96 Rust 缩略图直接使用 MemoryImage（可与 ImageCache 精确同步命中，且免去二次 ResizeImage 解码开销）
        final needResize = track.coverDirty || coverBytes.length > 64 * 1024;
        return ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Image.memory(
            coverBytes,
            width: 44,
            height: 44,
            fit: BoxFit.cover,
            cacheWidth: needResize ? 88 : null,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => fallback,
          ),
        );
      },
    );
  }

  Widget _buildMetadataBadge(BuildContext context, AudioTrack track) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    if (track.isMetadataComplete) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check_circle_outline, size: 13, color: scheme.primary),
          const SizedBox(width: 3),
          Text(
            '元数据完整',
            style: textTheme.labelSmall?.copyWith(
              color: scheme.primary,
              fontSize: 11,
            ),
          ),
        ],
      );
    }

    final missing = track.missingFields;
    return Tooltip(
      message: '缺失字段：${missing.join('、')}',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: scheme.errorContainer.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          missing.length == 1
              ? '缺${missing.first}'
              : '缺 ${missing.length} 项 (${missing.take(2).join('·')}${missing.length > 2 ? '…' : ''})',
          style: textTheme.labelSmall?.copyWith(
            color: scheme.onErrorContainer,
            fontSize: 10.5,
          ),
        ),
      ),
    );
  }

  Widget _buildStatusPill(
    BuildContext context,
    AudioTrack track,
    bool isTrackBusy,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    if (isTrackBusy ||
        track.status == TrackProcessStatus.searching ||
        track.status == TrackProcessStatus.writing) {
      final label = track.status == TrackProcessStatus.writing ? '写入中' : '检索中';
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: scheme.primary,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: textTheme.labelSmall?.copyWith(color: scheme.primary),
          ),
        ],
      );
    }

    final (icon, label, color) = switch (track.status) {
      TrackProcessStatus.idle => (
        Icons.radio_button_unchecked,
        '待处理',
        scheme.onSurfaceVariant,
      ),
      TrackProcessStatus.needsReview => (
        Icons.fact_check_outlined,
        '待挑选(${track.candidates.length})',
        scheme.tertiary,
      ),
      TrackProcessStatus.completed => (
        Icons.done_all_rounded,
        '已完成',
        scheme.primary,
      ),
      TrackProcessStatus.noMatch => (
        Icons.search_off_rounded,
        '未匹配',
        scheme.error,
      ),
      TrackProcessStatus.failed => (
        Icons.error_outline_rounded,
        '失败',
        scheme.error,
      ),
      TrackProcessStatus.searching => (Icons.search, '检索中', scheme.primary),
      TrackProcessStatus.writing => (
        Icons.save_outlined,
        '写入中',
        scheme.primary,
      ),
    };

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 3),
        Text(
          label,
          style: textTheme.labelSmall?.copyWith(
            color: color,
            fontWeight: track.status == TrackProcessStatus.needsReview
                ? FontWeight.w600
                : null,
          ),
        ),
      ],
    );
  }
}
