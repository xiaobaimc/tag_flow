import 'package:path/path.dart' as p;

import '../models/audio_track.dart';
import '../models/metadata_candidate.dart';

/// 根据曲目当前（含未落盘编辑的）标签构建搜索查询：
/// - 标题与艺术家**缺一不可**：仅当二者均非空时才使用标签搜索
/// - 任一缺失时，直接回退到文件名匹配
class FilenameParser {
  FilenameParser._();

  // 去除前导音轨编号（如 "01. ", "02 - ", "03_"）
  static final RegExp _leadingTrackNumber = RegExp(
    r'^\s*\d{1,3}\s*[-._\s]+\s*',
  );

  // 常见多歌手分隔符
  static final RegExp _artistSeparator = RegExp(r'\s*[,，、;；/]\s*');

  // 清理搜索关键词中干扰平台检索的分隔符号
  static final RegExp _searchNoiseSeparator = RegExp(r'\s*[-—–、,，;；/]+\s*');

  static MetadataSearchQuery buildQuery(AudioTrack track) {
    final tagTitle = _cleanPlaceholder(track.title);
    final tagArtist = _cleanPlaceholder(track.artist);

    // 标题与艺术家缺一不可：二者都存在时直接按标签/用户填写值搜索
    if (tagTitle.isNotEmpty && tagArtist.isNotEmpty) {
      final artists = splitArtists(tagArtist);
      final searchArtist = artists.join(' ');
      return MetadataSearchQuery(
        rawKeyword: '$tagTitle $searchArtist'.trim(),
        title: tagTitle,
        artists: artists,
        album: _cleanPlaceholder(track.album).isEmpty
            ? null
            : track.album!.trim(),
        durationMs: track.durationMs,
        origin: SearchQueryOrigin.embeddedTags,
      );
    }

    // 任一缺失 -> 回退至文件名
    final stem = _cleanStem(p.basenameWithoutExtension(track.filePath));
    final split = _trySplitByDash(stem);
    final cleanKeyword = _normalizeSearchKeyword(stem);

    return MetadataSearchQuery(
      rawKeyword: cleanKeyword,
      title: split != null ? split.$2 : stem,
      artists: split != null ? splitArtists(split.$1) : const [],
      album: _cleanPlaceholder(track.album).isEmpty
          ? null
          : track.album!.trim(),
      durationMs: track.durationMs,
      origin: SearchQueryOrigin.filenameFallback,
      filenameSplitParts: split,
    );
  }

  static List<String> splitArtists(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const [];
    return trimmed
        .split(_artistSeparator)
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  static String _normalizeSearchKeyword(String stem) {
    final normalized = stem.replaceAll(_searchNoiseSeparator, ' ').trim();
    return normalized.isEmpty ? stem.trim() : normalized;
  }

  static String _cleanPlaceholder(String? raw) {
    if (raw == null) return '';
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    const placeholders = {
      '未知歌手',
      '未知歌手 (解析失败)',
      '未知艺术家',
      '未知专辑',
      '未知歌曲',
      'unknown',
      'unknown artist',
      'unknown album',
      'untitled',
    };
    if (placeholders.contains(trimmed.toLowerCase())) return '';
    return trimmed;
  }

  static String _cleanStem(String stem) {
    var cleaned = stem.replaceAll('_', ' ').trim();
    cleaned = cleaned.replaceFirst(_leadingTrackNumber, '').trim();
    return cleaned.isEmpty ? stem.trim() : cleaned;
  }

  /// 尝试识别 "A - B" 分隔（兼容 "歌手 - 歌名" 与 "歌名 - 歌手"）
  static (String, String)? _trySplitByDash(String stem) {
    for (final sep in const [' - ', ' — ', ' – ']) {
      final parts = stem.split(sep);
      if (parts.length == 2) {
        final left = parts[0].trim();
        final right = parts[1].trim();
        if (left.isNotEmpty && right.isNotEmpty) {
          return (left, right);
        }
      }
    }
    return null;
  }
}
