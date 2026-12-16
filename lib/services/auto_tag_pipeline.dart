import '../lyrics/lyric_serializer.dart';
import '../models/audio_track.dart';
import '../models/metadata_candidate.dart';
import '../models/metadata_patch.dart';
import 'filename_parser.dart';
import 'metadata_matcher.dart';
import 'providers/music_metadata_provider.dart';
import 'tag_repository.dart';

/// 一键自动补全管线配置
class AutoTagConfig {
  /// 是否覆盖已有标签（false 表示仅补全缺失字段）
  final bool overwriteExisting;

  /// 高置信度阈值：达到该阈值时，批量一键补全直接自动落盘，否则交由用户人工挑选
  final double highConfidenceThreshold;

  /// 最低候选保留阈值
  final double minCandidateConfidence;

  /// 内嵌歌词写入格式（默认标准行级 LRC，可切换增强型逐字 LRC / awlrc）
  final EmbeddedLyricFormat lyricFormat;

  /// 歌词写入目标位置（默认仅写入音频内置标签，可选仅写同名 .lrc 或两者都写）
  final LyricSaveTarget lyricSaveTarget;

  /// 是否合并写入翻译与罗马音
  final bool includeTranslation;
  final bool includeRomaji;

  /// 是否剔除歌词头尾的演职员/元信息/版权声明行
  final bool filterLyricMetadata;

  /// 封面最大分辨率（像素，null 表示不限制；默认 800×800）
  final int? coverMaxDimension;

  /// 封面最大体积（KB，null 表示不限制；默认 500 KB）
  final int? coverMaxSizeKb;

  /// 是否在左侧曲目列表显示封面缩略图（关闭可进一步降低大曲库内存占用）
  final bool showListCoverThumbnails;

  /// 用户自定义文件名解析模板（按顺序优先匹配，未命中回退内置规则）
  final List<String> filenameTemplates;

  /// 多艺术家拆分时是否将 `&` / `＆` 识别为分隔符（如 `艺术家1&艺术家2`）
  final bool splitArtistByAmpersand;

  /// 自动补齐哪些字段
  final bool fillTitle;
  final bool fillArtist;
  final bool fillAlbum;
  final bool fillCover;
  final bool fillLyrics;
  final bool fillExtraTags;

  static const Object _unset = Object();

  const AutoTagConfig({
    this.overwriteExisting = false,
    this.highConfidenceThreshold = MetadataMatcher.highConfidenceThreshold,
    this.minCandidateConfidence = MetadataMatcher.minCandidateConfidence,
    this.lyricFormat = EmbeddedLyricFormat.standardLrc,
    this.lyricSaveTarget = LyricSaveTarget.embeddedOnly,
    this.includeTranslation = true,
    this.includeRomaji = true,
    this.filterLyricMetadata = true,
    this.coverMaxDimension = 800,
    this.coverMaxSizeKb = 500,
    this.showListCoverThumbnails = true,
    this.filenameTemplates = const [],
    this.splitArtistByAmpersand = true,
    this.fillTitle = true,
    this.fillArtist = true,
    this.fillAlbum = true,
    this.fillCover = true,
    this.fillLyrics = true,
    this.fillExtraTags = true,
  });

  /// 兼容旧语义：拉取在线封面时的期望请求边长（不限制分辨率时请求 1200 或原图）
  int get coverSize => coverMaxDimension ?? 0;

  /// 是否配置了封面分辨率或体积压缩限制
  bool get hasCoverConstraints =>
      (coverMaxDimension != null && coverMaxDimension! > 0) ||
      (coverMaxSizeKb != null && coverMaxSizeKb! > 0);

  int? get coverMaxSizeBytes =>
      (coverMaxSizeKb != null && coverMaxSizeKb! > 0)
      ? coverMaxSizeKb! * 1024
      : null;

  AutoTagConfig copyWith({
    bool? overwriteExisting,
    double? highConfidenceThreshold,
    double? minCandidateConfidence,
    EmbeddedLyricFormat? lyricFormat,
    LyricSaveTarget? lyricSaveTarget,
    bool? includeTranslation,
    bool? includeRomaji,
    bool? filterLyricMetadata,
    Object? coverMaxDimension = _unset,
    Object? coverMaxSizeKb = _unset,
    bool? showListCoverThumbnails,
    List<String>? filenameTemplates,
    bool? splitArtistByAmpersand,
    bool? fillTitle,
    bool? fillArtist,
    bool? fillAlbum,
    bool? fillCover,
    bool? fillLyrics,
    bool? fillExtraTags,
  }) {
    return AutoTagConfig(
      overwriteExisting: overwriteExisting ?? this.overwriteExisting,
      highConfidenceThreshold:
          highConfidenceThreshold ?? this.highConfidenceThreshold,
      minCandidateConfidence:
          minCandidateConfidence ?? this.minCandidateConfidence,
      lyricFormat: lyricFormat ?? this.lyricFormat,
      lyricSaveTarget: lyricSaveTarget ?? this.lyricSaveTarget,
      includeTranslation: includeTranslation ?? this.includeTranslation,
      includeRomaji: includeRomaji ?? this.includeRomaji,
      filterLyricMetadata: filterLyricMetadata ?? this.filterLyricMetadata,
      coverMaxDimension: identical(coverMaxDimension, _unset)
          ? this.coverMaxDimension
          : coverMaxDimension as int?,
      coverMaxSizeKb: identical(coverMaxSizeKb, _unset)
          ? this.coverMaxSizeKb
          : coverMaxSizeKb as int?,
      showListCoverThumbnails:
          showListCoverThumbnails ?? this.showListCoverThumbnails,
      filenameTemplates: filenameTemplates ?? this.filenameTemplates,
      splitArtistByAmpersand:
          splitArtistByAmpersand ?? this.splitArtistByAmpersand,
      fillTitle: fillTitle ?? this.fillTitle,
      fillArtist: fillArtist ?? this.fillArtist,
      fillAlbum: fillAlbum ?? this.fillAlbum,
      fillCover: fillCover ?? this.fillCover,
      fillLyrics: fillLyrics ?? this.fillLyrics,
      fillExtraTags: fillExtraTags ?? this.fillExtraTags,
    );
  }
}

/// 并行搜索结果
class TrackSearchResult {
  final MetadataSearchQuery query;
  final List<MetadataCandidate> candidates;

  const TrackSearchResult({required this.query, required this.candidates});

  MetadataCandidate? get best => candidates.isEmpty ? null : candidates.first;
}

/// 自动化元数据补全编排管线：
/// 1. 优先读取当前（含编辑器未落盘填写的）标题+艺术家；缺一不可，否则回退到文件名
/// 2. 并行搜索三大平台（网易云 / QQ音乐 / 酷狗），统一按置信度降序汇总
/// 3. 支持：批量高置信度直写、编辑器草稿预览填入、单独在线获取封面/歌词
class AutoTagPipeline {
  /// 批量写入且选择非标准 LRC（逐字格式）时，若网易云候选实际不具备逐字歌词，施加轻度降权倍率
  static const double batchNeteaseNonWordLyricFactor = 0.90;

  final TagRepository tagRepository;
  final Map<MusicPlatform, MusicMetadataProvider> _providers;

  AutoTagPipeline({
    required this.tagRepository,
    required List<MusicMetadataProvider> providers,
  }) : _providers = {for (final p in providers) p.platform: p};

  static String _candidateKey(MetadataCandidate candidate) =>
      '${candidate.platform.name}:${candidate.platformTrackId}';

  /// 并行向三大平台搜索候选曲目并按置信度统一排序
  Future<TrackSearchResult> searchAllPlatforms(
    AudioTrack track, {
    AutoTagConfig config = const AutoTagConfig(),
  }) async {
    final query = FilenameParser.buildQuery(
      track,
      customTemplates: config.filenameTemplates,
      splitArtistByAmpersand: config.splitArtistByAmpersand,
    );
    if (query.rawKeyword.trim().isEmpty) {
      return TrackSearchResult(query: query, candidates: const []);
    }

    final futures = _providers.values.map((provider) async {
      try {
        return await provider.searchTracks(query);
      } catch (_) {
        return const <MetadataCandidate>[];
      }
    });

    final results = await Future.wait(futures);
    final merged = <MetadataCandidate>[];
    final seenKeys = <String>{};

    for (final list in results) {
      for (final item in list) {
        final key = '${item.platform.name}:${item.platformTrackId}';
        if (seenKeys.add(key)) {
          merged.add(item);
        }
      }
    }

    final ranked = MetadataMatcher.rank(
      query,
      merged,
      minConfidence: config.minCandidateConfidence,
    );

    return TrackSearchResult(query: query, candidates: ranked);
  }

  /// 单独从网络获取封面图（按当前标签/未落盘草稿或文件名检索，优先高置信度候选并跨平台兜底）
  Future<
    ({
      CoverImageData? cover,
      MetadataCandidate? source,
      List<MetadataCandidate> candidates,
    })
  >
  fetchOnlineCoverOnly(
    AudioTrack track, {
    AutoTagConfig config = const AutoTagConfig(),
  }) async {
    final searchResult = await searchAllPlatforms(track, config: config);
    final ranked = searchResult.candidates.take(15).toList();
    if (ranked.isEmpty) {
      return (
        cover: null,
        source: null,
        candidates: const <MetadataCandidate>[],
      );
    }

    for (final cand in ranked.take(6)) {
      final provider = _providers[cand.platform];
      if (provider == null) continue;
      final cover = await provider.fetchCover(
        cand,
        preferredSize: config.coverSize,
      );
      if (cover != null) {
        final processed = await _applyCoverConstraints(cover, config);
        return (cover: processed, source: cand, candidates: ranked);
      }
    }

    return (cover: null, source: null, candidates: ranked);
  }

  /// 单独从网络获取歌词（按当前选定的 LRC / 增强 LRC / awlrc 格式返回，并自动跨平台兜底）
  Future<
    ({
      LyricFetchResult? lyrics,
      MetadataCandidate? source,
      List<MetadataCandidate> candidates,
    })
  >
  fetchOnlineLyricsOnly(
    AudioTrack track, {
    AutoTagConfig config = const AutoTagConfig(),
  }) async {
    final searchResult = await searchAllPlatforms(track, config: config);
    final ranked = searchResult.candidates.take(15).toList();
    if (ranked.isEmpty) {
      return (
        lyrics: null,
        source: null,
        candidates: const <MetadataCandidate>[],
      );
    }

    for (final cand in ranked.take(6)) {
      final provider = _providers[cand.platform];
      if (provider == null) continue;
      final lyrics = await provider.fetchLyrics(
        cand,
        format: config.lyricFormat,
        includeTranslation: config.includeTranslation,
        includeRomaji: config.includeRomaji,
        filterMetadataLines: config.filterLyricMetadata,
      );
      if (lyrics != null && lyrics.formattedLyrics.isNotEmpty) {
        return (lyrics: lyrics, source: cand, candidates: ranked);
      }
    }

    return (lyrics: null, source: null, candidates: ranked);
  }

  /// 仅在「批量写入」且用户选择非标准 LRC（增强型逐字 LRC / awlrc）时调用：
  /// 实际检查排在前面的网易云候选是否具备逐字歌词（YRC）：
  /// - 若具备逐字歌词（hasWordTimestamps == true），保持原置信度不降权；
  /// - 若不具备逐字歌词，则轻微降低该网易云候选权重（* 0.90），并重新排序；
  /// 同时返回已检查过的歌词缓存，避免后续组装补丁时重复请求网络。
  Future<
    ({
      List<MetadataCandidate> candidates,
      Map<String, LyricFetchResult?> lyricCache,
    })
  >
  adjustCandidatesForBatchWordLyrics(
    List<MetadataCandidate> ranked, {
    required AutoTagConfig config,
  }) async {
    if (config.lyricFormat == EmbeddedLyricFormat.standardLrc ||
        !config.fillLyrics ||
        ranked.isEmpty ||
        ranked.first.platform != MusicPlatform.netease) {
      return (
        candidates: ranked,
        lyricCache: const <String, LyricFetchResult?>{},
      );
    }

    final neteaseProvider = _providers[MusicPlatform.netease];
    if (neteaseProvider == null) {
      return (
        candidates: ranked,
        lyricCache: const <String, LyricFetchResult?>{},
      );
    }

    final adjusted = List<MetadataCandidate>.from(ranked);
    final lyricCache = <String, LyricFetchResult?>{};
    var checkedNetease = 0;

    for (var i = 0; i < adjusted.length && checkedNetease < 3; i++) {
      final cand = adjusted[i];
      if (cand.platform != MusicPlatform.netease) {
        // 已经遇到非网易云候选，前面的高分网易云均已检查完毕
        break;
      }
      if (cand.confidence < config.highConfidenceThreshold) {
        break;
      }

      checkedNetease++;
      final key = _candidateKey(cand);
      LyricFetchResult? fetched;
      try {
        fetched = await neteaseProvider.fetchLyrics(
          cand,
          format: config.lyricFormat,
          includeTranslation: config.includeTranslation,
          includeRomaji: config.includeRomaji,
          filterMetadataLines: config.filterLyricMetadata,
        );
      } catch (_) {
        fetched = null;
      }
      lyricCache[key] = fetched;

      if (fetched != null && fetched.hasWordTimestamps) {
        // 该网易云候选具备 YRC 逐字歌词，不降权
        if (i == 0) {
          // 排在首位的网易云本身就是逐字歌词，直接保留原排序
          break;
        }
      } else {
        adjusted[i] = cand.withConfidence(
          (cand.confidence * batchNeteaseNonWordLyricFactor).clamp(0.0, 1.0),
        );
      }
    }

    adjusted.sort((a, b) => b.confidence.compareTo(a.confidence));
    return (candidates: adjusted, lyricCache: lyricCache);
  }

  /// 为指定候选拉取封面与歌词并组装补丁（若主候选缺失封面或歌词，可从同高置信度备选跨平台兜底）
  Future<MetadataPatch> buildPatchForCandidate(
    AudioTrack track,
    MetadataCandidate selected, {
    List<MetadataCandidate> fallbackCandidates = const [],
    AutoTagConfig config = const AutoTagConfig(),
    Map<String, LyricFetchResult?> lyricCache = const {},
  }) async {
    final needCover =
        config.fillCover && (config.overwriteExisting || !track.hasCover);
    final missingLrcFile =
        config.lyricSaveTarget.writeLrcFile &&
        !tagRepository.hasExternalLrcFile(track.filePath);
    final needLyrics =
        config.fillLyrics && (config.overwriteExisting || !track.hasLyrics);

    final coverFuture = needCover
        ? _fetchCoverWithFallback(selected, fallbackCandidates, config)
        : Future<CoverImageData?>.value(null);
    final lyricsFuture = needLyrics
        ? _fetchLyricsWithFallback(
            selected,
            fallbackCandidates,
            config,
            lyricCache: lyricCache,
          )
        : Future<LyricFetchResult?>.value(null);

    final (cover, lyrics) = await (coverFuture, lyricsFuture).wait;
    String? effectiveLyrics = lyrics?.formattedLyrics;
    if (effectiveLyrics == null &&
        config.fillLyrics &&
        missingLrcFile &&
        track.hasLyrics) {
      effectiveLyrics = track.lyricsLoaded
          ? track.lyrics
          : await tagRepository.readTrackLyrics(track.filePath);
    }

    return MetadataPatch(
      title: config.fillTitle ? selected.title : null,
      artist: config.fillArtist ? selected.artistText : null,
      album: config.fillAlbum ? selected.album : null,
      albumArtist: config.fillExtraTags ? selected.albumArtist : null,
      year: config.fillExtraTags ? selected.year : null,
      trackNumber: config.fillExtraTags ? selected.trackNumber : null,
      discNumber: config.fillExtraTags ? selected.discNumber : null,
      coverBytes: cover?.bytes,
      coverMime: cover?.mimeType,
      lyrics: effectiveLyrics,
      sourcePlatform: selected.platform,
      confidence: selected.confidence,
      overwriteExisting: config.overwriteExisting,
    );
  }

  /// 将补丁合并到内存中的曲目草稿（不落盘），方便用户在标签编辑器中先预览封面、歌词与各字段
  AudioTrack applyPatchToDraft(
    AudioTrack track,
    MetadataCandidate selected,
    MetadataPatch patch, {
    List<MetadataCandidate>? candidates,
  }) {
    final overwrite = patch.overwriteExisting;
    final nextTitle = (overwrite || !track.hasTitle) && patch.title != null
        ? patch.title
        : track.title;
    final nextArtist = (overwrite || !track.hasArtist) && patch.artist != null
        ? patch.artist
        : track.artist;
    final nextAlbum = (overwrite || !track.hasAlbum) && patch.album != null
        ? patch.album
        : track.album;
    final nextAlbumArtist =
        (overwrite || (track.albumArtist?.trim().isEmpty ?? true)) &&
            patch.albumArtist != null
        ? patch.albumArtist
        : track.albumArtist;
    final nextYear = (overwrite || track.year == null) && patch.year != null
        ? patch.year
        : track.year;
    final nextTrackNum =
        (overwrite || track.trackNumber == null) && patch.trackNumber != null
        ? patch.trackNumber
        : track.trackNumber;
    final nextDiscNum =
        (overwrite || track.discNumber == null) && patch.discNumber != null
        ? patch.discNumber
        : track.discNumber;

    final applyCover =
        (overwrite || !track.hasCover) &&
        patch.coverBytes != null &&
        patch.coverBytes!.isNotEmpty;
    final applyLyrics =
        (overwrite || !track.hasLyrics) &&
        patch.lyrics != null &&
        patch.lyrics!.trim().isNotEmpty;

    return track.copyWith(
      title: nextTitle,
      artist: nextArtist,
      album: nextAlbum,
      albumArtist: nextAlbumArtist,
      year: nextYear,
      trackNumber: nextTrackNum,
      discNumber: nextDiscNum,
      draftCoverBytes: applyCover ? patch.coverBytes : track.draftCoverBytes,
      coverMime: applyCover ? patch.coverMime : track.coverMime,
      hasSavedLyrics: applyLyrics ? true : track.hasSavedLyrics,
      lyricsLoaded: applyLyrics ? true : track.lyricsLoaded,
      lyrics: applyLyrics ? patch.lyrics : track.lyrics,
      coverDirty: track.coverDirty || applyCover,
      hasUnsavedEdits: true,
      syncRevision: track.syncRevision + 1,
      status: TrackProcessStatus.idle,
      matchedCandidate: selected,
      candidates: candidates ?? track.candidates,
      pendingPatch: null,
      errorMessage: null,
    );
  }

  Future<CoverImageData?> _fetchCoverWithFallback(
    MetadataCandidate primary,
    List<MetadataCandidate> fallbacks,
    AutoTagConfig config,
  ) async {
    final coverSize = config.coverSize;
    final primaryProvider = _providers[primary.platform];
    if (primaryProvider != null) {
      final img = await primaryProvider.fetchCover(
        primary,
        preferredSize: coverSize,
      );
      if (img != null) return _applyCoverConstraints(img, config);
    }

    for (final cand in fallbacks) {
      if (cand.platform == primary.platform &&
          cand.platformTrackId == primary.platformTrackId) {
        continue;
      }
      if (cand.confidence < 0.55) break;
      final provider = _providers[cand.platform];
      if (provider == null) continue;
      final img = await provider.fetchCover(cand, preferredSize: coverSize);
      if (img != null) return _applyCoverConstraints(img, config);
    }
    return null;
  }

  /// 按用户设置的封面最大分辨率与最大体积对下载到的封面执行 Rust 侧缩放压缩
  Future<CoverImageData> _applyCoverConstraints(
    CoverImageData raw,
    AutoTagConfig config,
  ) async {
    if (!config.hasCoverConstraints) return raw;
    try {
      final processed = await tagRepository.processCoverBytes(
        raw.bytes,
        maxDimension: config.coverMaxDimension,
        maxSizeBytes: config.coverMaxSizeBytes,
      );
      return CoverImageData(bytes: processed.bytes, mimeType: processed.mime);
    } catch (_) {
      return raw;
    }
  }

  Future<LyricFetchResult?> _fetchLyricsWithFallback(
    MetadataCandidate primary,
    List<MetadataCandidate> fallbacks,
    AutoTagConfig config, {
    Map<String, LyricFetchResult?> lyricCache = const {},
  }) async {
    Future<LyricFetchResult?> fetchCached(MetadataCandidate cand) async {
      final key = _candidateKey(cand);
      if (lyricCache.containsKey(key)) {
        return lyricCache[key];
      }
      final provider = _providers[cand.platform];
      if (provider == null) return null;
      return provider.fetchLyrics(
        cand,
        format: config.lyricFormat,
        includeTranslation: config.includeTranslation,
        includeRomaji: config.includeRomaji,
        filterMetadataLines: config.filterLyricMetadata,
      );
    }

    final primaryLyric = await fetchCached(primary);
    if (primaryLyric != null && primaryLyric.formattedLyrics.isNotEmpty) {
      return primaryLyric;
    }

    for (final cand in fallbacks) {
      if (cand.platform == primary.platform &&
          cand.platformTrackId == primary.platformTrackId) {
        continue;
      }
      if (cand.confidence < 0.55) break;
      final lyr = await fetchCached(cand);
      if (lyr != null && lyr.formattedLyrics.isNotEmpty) return lyr;
    }
    return null;
  }

  /// 将补丁写回音频文件（及/或同名 .lrc 文件）并重新读取校验（用于批量一键自动补全）
  Future<AudioTrack> applyPatchAndReload(
    AudioTrack track,
    MetadataCandidate selected,
    MetadataPatch patch, {
    LyricSaveTarget lyricSaveTarget = LyricSaveTarget.embeddedOnly,
  }) async {
    await tagRepository.applyPatch(
      track.filePath,
      patch,
      lyricSaveTarget: lyricSaveTarget,
    );
    final reloaded = await tagRepository.readTrack(track.filePath);
    return reloaded.copyWith(
      status: TrackProcessStatus.completed,
      matchedCandidate: selected,
      candidates: track.candidates,
      pendingPatch: null,
      hasUnsavedEdits: false,
      coverDirty: false,
      draftCoverBytes: null,
      syncRevision: track.syncRevision + 1,
      errorMessage: null,
    );
  }
}
