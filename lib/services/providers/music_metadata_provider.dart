import 'dart:typed_data';

import '../../lyrics/lyric_serializer.dart';
import '../../models/metadata_candidate.dart';

/// 封面下载结果
class CoverImageData {
  final Uint8List bytes;
  final String mimeType;

  const CoverImageData({required this.bytes, required this.mimeType});
}

/// 歌词获取结果
class LyricFetchResult {
  final String formattedLyrics;
  final bool hasWordTimestamps;
  final bool hasTranslation;
  final bool hasRomaji;

  const LyricFetchResult({
    required this.formattedLyrics,
    this.hasWordTimestamps = false,
    this.hasTranslation = false,
    this.hasRomaji = false,
  });
}

/// 三大音乐平台元数据提供者统一抽象
abstract class MusicMetadataProvider {
  MusicPlatform get platform;

  /// 根据标准化查询条件搜索候选歌曲列表（含标题、艺术家、专辑、时长、封面线索及扩展标签）
  Future<List<MetadataCandidate>> searchTracks(MetadataSearchQuery query);

  /// 拉取候选歌曲的专辑封面图字节（默认 800×800）
  Future<CoverImageData?> fetchCover(
    MetadataCandidate candidate, {
    int preferredSize = 800,
  });

  /// 拉取并按目标格式序列化候选歌曲的歌词文本
  Future<LyricFetchResult?> fetchLyrics(
    MetadataCandidate candidate, {
    EmbeddedLyricFormat format = EmbeddedLyricFormat.standardLrc,
    bool includeTranslation = true,
    bool includeRomaji = true,
    bool filterMetadataLines = false,
  });
}

/// 封面下载与 MIME 校验辅助
class CoverDownloadHelper {
  CoverDownloadHelper._();

  static String? detectImageMime(Uint8List bytes, String? contentTypeHeader) {
    if (bytes.length < 16) return null;

    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38) {
      return 'image/gif';
    }
    if (bytes[0] == 0x42 && bytes[1] == 0x4D) {
      return 'image/bmp';
    }

    final header = contentTypeHeader?.toLowerCase() ?? '';
    if (header.startsWith('image/jpeg') || header.startsWith('image/jpg')) {
      return 'image/jpeg';
    }
    if (header.startsWith('image/png')) {
      return 'image/png';
    }
    return null;
  }
}
