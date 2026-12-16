/// 支持的三大国内音乐数据平台
enum MusicPlatform {
  netease('网易云音乐'),
  qqMusic('QQ 音乐'),
  kugou('酷狗音乐');

  final String displayName;
  const MusicPlatform(this.displayName);
}

/// 匹配搜索词来源
enum SearchQueryOrigin {
  /// 标题和艺术家均非空（来自内嵌标签或用户在编辑器中填写的值）
  embeddedTags,

  /// 标题或艺术家缺失，通过用户自定义文件名模板成功解析
  filenameTemplate,

  /// 标题或艺术家任一缺失，直接回退到内置文件名规则匹配
  filenameFallback,
}

/// 发起跨平台搜索时的标准化查询条件
class MetadataSearchQuery {
  final String rawKeyword;
  final String? title;
  final List<String> artists;
  final String? album;
  final int? durationMs;
  final SearchQueryOrigin origin;

  /// 当 origin 为 filenameFallback 且文件名含 "A - B" 分隔时，保存两段文本用于双向打分
  final (String left, String right)? filenameSplitParts;

  /// 当 origin 为 filenameTemplate 时，记录命中的模板字符串
  final String? matchedTemplate;

  /// 多艺术家拆分时是否将 `&` / `＆` 视作分隔符
  final bool splitArtistByAmpersand;

  const MetadataSearchQuery({
    required this.rawKeyword,
    this.title,
    this.artists = const [],
    this.album,
    this.durationMs,
    required this.origin,
    this.filenameSplitParts,
    this.matchedTemplate,
    this.splitArtistByAmpersand = true,
  });

  String get artistText => artists.join(';');

  /// 是否已明确解析出结构化的标题/艺术家字段（来自内嵌标签或自定义文件名模板）
  bool get hasStructuredFields =>
      origin == SearchQueryOrigin.embeddedTags ||
      origin == SearchQueryOrigin.filenameTemplate;

  /// 是否因标签缺失且自定义模板与内置文件名规则均未识别出结构，只能整串回退
  bool get isUnparsedFilenameFallback =>
      origin == SearchQueryOrigin.filenameFallback && filenameSplitParts == null;
}

/// 在线平台返回的候选歌曲元数据
class MetadataCandidate {
  final MusicPlatform platform;
  final String platformTrackId;
  final String title;
  final List<String> artists;
  final String? album;
  final String? albumArtist;
  final int? year;
  final int? trackNumber;
  final int? discNumber;
  final int? durationMs;
  final String? coverUrl;

  /// 平台额外标识（如 QQ 音乐的 mid / albumMid / albumPmid / vs，酷狗的 hash / albumId / albumAudioId）
  final Map<String, String> extras;

  /// 综合匹配置信度（0.0 ~ 1.0）
  final double confidence;

  const MetadataCandidate({
    required this.platform,
    required this.platformTrackId,
    required this.title,
    required this.artists,
    this.album,
    this.albumArtist,
    this.year,
    this.trackNumber,
    this.discNumber,
    this.durationMs,
    this.coverUrl,
    this.extras = const {},
    this.confidence = 0.0,
  });

  /// 多艺术家统一使用英文分号分隔（适配 myune_music_media）
  String get artistText => artists.join(';');

  MetadataCandidate withConfidence(double value) {
    return MetadataCandidate(
      platform: platform,
      platformTrackId: platformTrackId,
      title: title,
      artists: artists,
      album: album,
      albumArtist: albumArtist,
      year: year,
      trackNumber: trackNumber,
      discNumber: discNumber,
      durationMs: durationMs,
      coverUrl: coverUrl,
      extras: extras,
      confidence: value,
    );
  }
}
