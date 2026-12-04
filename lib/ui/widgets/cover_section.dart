import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/audio_track.dart';
import '../../services/providers/music_metadata_provider.dart';

/// 封面预览、拖入替换、放大查看与操作按钮区
class CoverSection extends StatefulWidget {
  final AudioTrack track;
  final Uint8List? coverBytes;
  final bool isBusy;
  final VoidCallback onFetchOnline;
  final VoidCallback onPickLocal;
  final VoidCallback onRemove;
  final VoidCallback? onCompress;
  final VoidCallback? onRevert;
  final void Function(Uint8List bytes, String mime) onDropImageBytes;

  const CoverSection({
    super.key,
    required this.track,
    required this.coverBytes,
    required this.isBusy,
    required this.onFetchOnline,
    required this.onPickLocal,
    required this.onRemove,
    required this.onDropImageBytes,
    this.onCompress,
    this.onRevert,
  });

  @override
  State<CoverSection> createState() => _CoverSectionState();
}

class _CoverSectionState extends State<CoverSection> {
  bool _draggingImage = false;
  bool _hoveringCover = false;
  (int, int)? _imageDimensions;
  Uint8List? _measuredBytes;

  static const Set<String> _imageExts = {
    '.jpg',
    '.jpeg',
    '.png',
    '.bmp',
    '.gif',
    '.webp',
  };

  @override
  void initState() {
    super.initState();
    _decodeDimensions(widget.coverBytes);
  }

  @override
  void didUpdateWidget(covariant CoverSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.coverBytes, _measuredBytes)) {
      _decodeDimensions(widget.coverBytes);
    }
  }

  Future<void> _decodeDimensions(Uint8List? bytes) async {
    _measuredBytes = bytes;
    if (bytes == null || bytes.isEmpty) {
      if (mounted && _imageDimensions != null) {
        setState(() => _imageDimensions = null);
      }
      return;
    }
    try {
      // 仅解析图片头获取原始分辨率，避免将大图完整解码为像素位图造成内存毛刺
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      try {
        final descriptor = await ui.ImageDescriptor.encoded(buffer);
        try {
          final dims = (descriptor.width, descriptor.height);
          if (mounted && identical(_measuredBytes, bytes)) {
            setState(() => _imageDimensions = dims);
          }
        } finally {
          descriptor.dispose();
        }
      } finally {
        buffer.dispose();
      }
    } catch (_) {
      if (mounted && identical(_measuredBytes, bytes)) {
        setState(() => _imageDimensions = null);
      }
    }
  }

  Future<void> _handleDrop(DropDoneDetails details) async {
    setState(() => _draggingImage = false);
    if (widget.isBusy || details.files.isEmpty) return;

    for (final item in details.files) {
      final path = item.path;
      final lower = path.toLowerCase();
      if (_imageExts.any(lower.endsWith)) {
        try {
          final bytes = await File(path).readAsBytes();
          final mime =
              CoverDownloadHelper.detectImageMime(bytes, null) ?? 'image/jpeg';
          widget.onDropImageBytes(bytes, mime);
          return;
        } catch (_) {
          // 忽略无法读取的文件
        }
      }
    }
  }

  void _openZoomDialog(BuildContext context) {
    final bytes = widget.coverBytes;
    if (bytes == null || bytes.isEmpty) return;
    final kb = (bytes.length / 1024).toStringAsFixed(1);
    final dimText = _imageDimensions != null
        ? '${_imageDimensions!.$1} × ${_imageDimensions!.$2}'
        : '未知分辨率';
    final zoomProvider = MemoryImage(bytes);

    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680, maxHeight: 720),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                child: Row(
                  children: [
                    const Icon(Icons.image_outlined, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '封面原图预览 · $dimText · $kb KB'
                        '${widget.track.coverMime != null ? ' · ${widget.track.coverMime}' : ''}',
                        style: Theme.of(ctx).textTheme.titleSmall,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭预览',
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              const Divider(),
              Flexible(
                child: InteractiveViewer(
                  minScale: 0.5,
                  maxScale: 4.0,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Image(image: zoomProvider, fit: BoxFit.contain),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ).whenComplete(() {
      // 关闭原图放大预览后及时驱逐全分辨率解码图，避免常驻 ImageCache
      unawaited(zoomProvider.evict());
    });
  }

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    final coverBytes = widget.coverBytes;
    final hasLoadedCover = coverBytes != null && coverBytes.isNotEmpty;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isCoverModified = track.isFieldModified(TrackField.cover);
    final byteLength = hasLoadedCover
        ? coverBytes.length
        : (!track.coverDirty ? track.savedCoverSize : null);
    final kbText = (byteLength != null && byteLength > 0)
        ? '${(byteLength / 1024).toStringAsFixed(0)} KB'
        : null;
    final metaLine = [
      if (_imageDimensions != null)
        '${_imageDimensions!.$1}×${_imageDimensions!.$2}',
      ?kbText,
    ].join(' · ');

    return SizedBox(
      width: 152,
      child: Column(
        children: [
          DropTarget(
            enable: !widget.isBusy,
            onDragEntered: (_) => setState(() => _draggingImage = true),
            onDragExited: (_) => setState(() => _draggingImage = false),
            onDragDone: _handleDrop,
            child: MouseRegion(
              cursor: hasLoadedCover
                  ? SystemMouseCursors.click
                  : SystemMouseCursors.basic,
              onEnter: (_) => setState(() => _hoveringCover = true),
              onExit: (_) => setState(() => _hoveringCover = false),
              child: GestureDetector(
                onTap: hasLoadedCover ? () => _openZoomDialog(context) : null,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  width: 136,
                  height: 136,
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: _draggingImage
                          ? scheme.primary
                          : isCoverModified
                          ? scheme.primary.withValues(alpha: 0.85)
                          : scheme.outlineVariant,
                      width: (_draggingImage || isCoverModified) ? 2 : 1,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8.5),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (hasLoadedCover)
                          Image.memory(
                            coverBytes,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            cacheWidth: 272,
                            errorBuilder: (_, _, _) => const Center(
                              child: Icon(
                                Icons.broken_image_outlined,
                                size: 42,
                              ),
                            ),
                          )
                        else if (track.hasCover)
                          Center(
                            child: SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: scheme.onSurfaceVariant.withValues(
                                  alpha: 0.65,
                                ),
                              ),
                            ),
                          )
                        else
                          Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.album_outlined,
                                size: 42,
                                color: scheme.onSurfaceVariant.withValues(
                                  alpha: 0.7,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                '拖入图片替换',
                                style: textTheme.labelSmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        if (_draggingImage)
                          Container(
                            color: scheme.primary.withValues(alpha: 0.22),
                            child: Center(
                              child: Icon(
                                Icons.file_download_outlined,
                                size: 36,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                        if (hasLoadedCover && _hoveringCover && !_draggingImage)
                          Container(
                            color: Colors.black.withValues(alpha: 0.36),
                            child: const Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.zoom_in_outlined,
                                    color: Colors.white,
                                    size: 26,
                                  ),
                                  SizedBox(height: 2),
                                  Text(
                                    '查看大图',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (isCoverModified)
                          Positioned(
                            top: 6,
                            left: 6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.primary,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                '已修改',
                                style: textTheme.labelSmall?.copyWith(
                                  color: scheme.onPrimary,
                                  fontSize: 10,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (metaLine.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              metaLine,
              style: textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          const SizedBox(height: 8),
          SizedBox(
            width: 136,
            child: FilledButton.tonalIcon(
              onPressed: widget.isBusy ? null : widget.onFetchOnline,
              icon: const Icon(Icons.image_search_outlined, size: 15),
              label: const Text('网络获取封面'),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 2,
            runSpacing: 2,
            children: [
              TextButton(
                onPressed: widget.isBusy ? null : widget.onPickLocal,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(0, 28),
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('本地选图'),
              ),
              if (widget.onCompress != null && track.hasCover)
                Tooltip(
                  message: '按设置中的分辨率与体积上限压缩当前封面',
                  child: TextButton(
                    onPressed: widget.isBusy ? null : widget.onCompress,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: const Size(0, 28),
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('压缩'),
                  ),
                ),
              TextButton(
                onPressed: (!widget.isBusy && track.hasCover)
                    ? widget.onRemove
                    : null,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(0, 28),
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('移除'),
              ),
              if (isCoverModified && widget.onRevert != null)
                Tooltip(
                  message:
                      '还原封面（原值：${track.originalFieldDisplayValue(TrackField.cover)}）',
                  child: IconButton(
                    onPressed: widget.isBusy ? null : widget.onRevert,
                    icon: const Icon(Icons.undo_rounded, size: 16),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 26,
                      minHeight: 26,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
