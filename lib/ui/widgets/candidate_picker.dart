import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../models/audio_track.dart';
import '../../models/metadata_candidate.dart';

/// 候选结果对比与挑选面板（支持封面缩略图、时长偏差对比、三档置信度与折叠）
class CandidatePicker extends StatefulWidget {
  final AudioTrack track;
  final bool isBusy;
  final void Function(MetadataCandidate candidate) onSelectCandidate;

  const CandidatePicker({
    super.key,
    required this.track,
    required this.isBusy,
    required this.onSelectCandidate,
  });

  /// 清理候选列表的远程封面缩略图静态缓存（用于清空工作台释放内存）
  static void clearRemoteThumbCache() => _RemoteCoverThumbState.clearCache();

  @override
  State<CandidatePicker> createState() => _CandidatePickerState();
}

class _CandidatePickerState extends State<CandidatePicker> {
  bool _expanded = true;

  @override
  void didUpdateWidget(covariant CandidatePicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.track.filePath != oldWidget.track.filePath ||
        (widget.track.status == TrackProcessStatus.needsReview &&
            oldWidget.track.status != TrackProcessStatus.needsReview)) {
      _expanded = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final needsReview = track.status == TrackProcessStatus.needsReview;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: needsReview
            ? scheme.tertiaryContainer.withValues(alpha: 0.28)
            : scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: needsReview
              ? scheme.tertiary.withValues(alpha: 0.75)
              : scheme.outlineVariant.withValues(alpha: 0.75),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Icon(
                    needsReview ? Icons.fact_check_outlined : Icons.list_alt,
                    size: 18,
                    color: needsReview ? scheme.tertiary : scheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      needsReview
                          ? '低置信度结果，请挑选并点击 "填入预览" 核对 (共 ${track.candidates.length} 项)'
                          : '三平台搜索候选，点击 "填入预览" 核对后保存 (共 ${track.candidates.length} 项)',
                      style: textTheme.titleSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            const Divider(),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemCount: track.candidates.length,
                separatorBuilder: (_, _) => const Divider(indent: 56),
                itemBuilder: (context, idx) {
                  final cand = track.candidates[idx];
                  final isCurrentPreview =
                      !needsReview &&
                      track.matchedCandidate != null &&
                      track.matchedCandidate!.platform == cand.platform &&
                      track.matchedCandidate!.platformTrackId ==
                          cand.platformTrackId;
                  return _buildCandidateRow(
                    context,
                    track,
                    cand,
                    isCurrentPreview,
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCandidateRow(
    BuildContext context,
    AudioTrack track,
    MetadataCandidate cand,
    bool isCurrentPreview,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final pct = (cand.confidence * 100).round();

    final (confBg, confFg) = pct >= 72
        ? (scheme.primaryContainer, scheme.onPrimaryContainer)
        : pct >= 50
        ? (scheme.tertiaryContainer, scheme.onTertiaryContainer)
        : (scheme.errorContainer, scheme.onErrorContainer);

    final durationBadge = _buildDurationDeltaBadge(
      context,
      track.durationMs,
      cand.durationMs,
    );

    return Container(
      color: isCurrentPreview
          ? scheme.primaryContainer.withValues(alpha: 0.25)
          : null,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        children: [
          _buildCoverThumb(context, cand),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        '${cand.title} · ${cand.artistText}',
                        style: textTheme.bodyMedium?.copyWith(
                          fontWeight: isCurrentPreview
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (isCurrentPreview) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          '当前预览',
                          style: textTheme.labelSmall?.copyWith(
                            color: scheme.onPrimary,
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        cand.platform.displayName,
                        style: textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontSize: 10,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${cand.album ?? '未知专辑'}'
                        '${cand.year != null ? ' (${cand.year})' : ''}'
                        '${cand.durationMs != null ? ' · ${_formatDuration(cand.durationMs!)}' : ''}',
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (durationBadge != null) ...[
            const SizedBox(width: 6),
            durationBadge,
          ],
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: confBg,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              '$pct%',
              style: textTheme.labelSmall?.copyWith(
                color: confFg,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 6),
          FilledButton.tonal(
            onPressed: widget.isBusy
                ? null
                : () => widget.onSelectCandidate(cand),
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            ),
            child: Text(isCurrentPreview ? '重新填入' : '填入预览'),
          ),
        ],
      ),
    );
  }

  Widget _buildCoverThumb(BuildContext context, MetadataCandidate cand) {
    final rawUrl = cand.coverUrl?.trim();
    if (rawUrl == null || rawUrl.isEmpty) {
      return _buildFallbackThumb(context);
    }

    final thumbUrl = _resolveThumbUrl(cand.platform, rawUrl);
    final headers = _imageHeadersFor(cand.platform);

    return _RemoteCoverThumb(
      key: ValueKey(thumbUrl),
      url: thumbUrl,
      headers: headers,
      fallback: _buildFallbackThumb(context),
    );
  }

  Widget _buildFallbackThumb(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Icon(
        Icons.music_note_outlined,
        size: 18,
        color: scheme.onSurfaceVariant,
      ),
    );
  }

  static String _resolveThumbUrl(MusicPlatform platform, String url) {
    final normalized = url.startsWith('http://')
        ? 'https://${url.substring(7)}'
        : url;
    if (platform == MusicPlatform.netease) {
      final queryIdx = normalized.indexOf('?');
      final base = queryIdx >= 0
          ? normalized.substring(0, queryIdx)
          : normalized;
      return '$base?param=80y80';
    }
    if (platform == MusicPlatform.qqMusic) {
      // 将 QQ 音乐 800×800 封面 URL 替换为 150×150 小图，避免 36×36 候选缩略图下载并缓存大图
      return normalized
          .replaceAll('T002R800x800M000', 'T002R150x150M000')
          .replaceAll('T062R800x800M000', 'T062R150x150M000');
    }
    if (platform == MusicPlatform.kugou) {
      return normalized.replaceAll('/800/', '/150/');
    }
    return normalized;
  }

  static Map<String, String> _imageHeadersFor(MusicPlatform platform) {
    const ua =
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36';
    return switch (platform) {
      MusicPlatform.netease => const {
        'User-Agent': ua,
        'Referer': 'https://music.163.com/',
      },
      MusicPlatform.qqMusic => const {
        'User-Agent': ua,
        'Referer': 'https://y.qq.com/',
      },
      MusicPlatform.kugou => const {'User-Agent': ua},
    };
  }

  Widget? _buildDurationDeltaBadge(
    BuildContext context,
    int? localMs,
    int? candMs,
  ) {
    if (localMs == null || candMs == null) return null;
    final diffSec = ((candMs - localMs) / 1000).round();
    final absSec = diffSec.abs();
    if (absSec <= 2) return null;

    final scheme = Theme.of(context).colorScheme;
    final isLarge = absSec > 5;
    final label = diffSec > 0 ? '+${absSec}s' : '-${absSec}s';
    return Tooltip(
      message:
          '与本地时长 (${_formatDuration(localMs)}) 相差 $label${isLarge ? '，可能为不同版本' : ''}',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        decoration: BoxDecoration(
          color: isLarge
              ? scheme.errorContainer.withValues(alpha: 0.75)
              : scheme.secondaryContainer.withValues(alpha: 0.75),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: isLarge
                ? scheme.onErrorContainer
                : scheme.onSecondaryContainer,
            fontSize: 10,
          ),
        ),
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

/// 使用 `package:http` 拉取候选封面缩略图（完整覆盖 User-Agent，避免 Flutter NetworkImage 追加 Dart UA 触发网易云 403）
class _RemoteCoverThumb extends StatefulWidget {
  final String url;
  final Map<String, String> headers;
  final Widget fallback;

  const _RemoteCoverThumb({
    super.key,
    required this.url,
    required this.headers,
    required this.fallback,
  });

  @override
  State<_RemoteCoverThumb> createState() => _RemoteCoverThumbState();
}

class _RemoteCoverThumbState extends State<_RemoteCoverThumb> {
  static const int _maxCacheEntries = 60;
  static final Map<String, Uint8List> _cache = <String, Uint8List>{};
  static final Map<String, Future<Uint8List?>> _inFlight =
      <String, Future<Uint8List?>>{};

  static void clearCache() {
    _cache.clear();
  }

  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _RemoteCoverThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _bytes = null;
      _load();
    }
  }

  void _load() {
    final cached = _cache[widget.url];
    if (cached != null) {
      _bytes = cached;
      return;
    }

    final targetUrl = widget.url;
    final future = _inFlight.putIfAbsent(
      targetUrl,
      () => _fetchBytes(targetUrl, widget.headers),
    );
    future.then((data) {
      _inFlight.remove(targetUrl);
      if (data != null) {
        if (_cache.length >= _maxCacheEntries) {
          _cache.remove(_cache.keys.first);
        }
        _cache[targetUrl] = data;
      }
      if (mounted && widget.url == targetUrl && data != null) {
        setState(() => _bytes = data);
      }
    });
  }

  static Future<Uint8List?> _fetchBytes(
    String url,
    Map<String, String> headers,
  ) async {
    try {
      final resp = await http
          .get(Uri.parse(url), headers: headers)
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode == 200 && resp.bodyBytes.isNotEmpty) {
        return resp.bodyBytes;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = _bytes;
    if (data == null) return widget.fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Image.memory(
        data,
        width: 36,
        height: 36,
        fit: BoxFit.cover,
        cacheWidth: 72,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => widget.fallback,
      ),
    );
  }
}
