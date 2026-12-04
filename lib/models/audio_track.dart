import 'package:flutter/foundation.dart';

import 'metadata_candidate.dart';
import 'metadata_patch.dart';

/// 单首音频文件在工作台中的处理状态
enum TrackProcessStatus {
  idle,
  searching,

  /// 低置信度或存在多个候选，等待人工挑选
  needsReview,
  writing,
  completed,
  noMatch,
  failed,
}

/// 可在标签编辑器中单独追踪差异与还原的字段枚举
enum TrackField {
  title('标题'),
  artist('艺术家'),
  album('专辑'),
  albumArtist('专辑艺术家'),
  year('年份'),
  trackNumber('音轨号'),
  trackTotal('总音轨'),
  discNumber('碟号'),
  discTotal('总碟数'),
  genre('流派'),
  composer('作曲'),
  comment('备注'),
  lyrics('内嵌歌词'),
  cover('封面');

  final String label;
  const TrackField(this.label);
}

/// 磁盘已保存状态的不可变快照，用于字段级差异高亮与单字段一键还原
/// 注：不持有封面原图字节，仅记录磁盘封面存在性、字节大小与 MIME，避免多曲目内存膨胀
class AudioTrackSnapshot {
  final String? title;
  final String? artist;
  final String? album;
  final String? albumArtist;
  final int? year;
  final int? trackNumber;
  final int? trackTotal;
  final int? discNumber;
  final int? discTotal;
  final String? genre;
  final String? composer;
  final String? comment;
  final bool hasLyrics;
  final bool lyricsLoaded;
  final String? lyrics;
  final bool hasCover;
  final int? coverByteLength;
  final String? coverMime;

  const AudioTrackSnapshot({
    this.title,
    this.artist,
    this.album,
    this.albumArtist,
    this.year,
    this.trackNumber,
    this.trackTotal,
    this.discNumber,
    this.discTotal,
    this.genre,
    this.composer,
    this.comment,
    this.hasLyrics = false,
    this.lyricsLoaded = true,
    this.lyrics,
    this.hasCover = false,
    this.coverByteLength,
    this.coverMime,
  });

  factory AudioTrackSnapshot.fromTrack(AudioTrack track) {
    return AudioTrackSnapshot(
      title: track.title,
      artist: track.artist,
      album: track.album,
      albumArtist: track.albumArtist,
      year: track.year,
      trackNumber: track.trackNumber,
      trackTotal: track.trackTotal,
      discNumber: track.discNumber,
      discTotal: track.discTotal,
      genre: track.genre,
      composer: track.composer,
      comment: track.comment,
      hasLyrics: track.hasLyrics,
      lyricsLoaded: track.lyricsLoaded,
      lyrics: track.lyrics,
      hasCover: track.hasSavedCover,
      coverByteLength: track.savedCoverSize,
      coverMime: track.coverMime,
    );
  }
}

/// 本地音频曲目及其当前工作台（含未落盘编辑）标签状态
class AudioTrack {
  final String filePath;
  final String fileName;
  final String? format;

  // 核心标签（自动补齐与编辑器共用）
  final String? title;
  final String? artist;
  final String? album;

  /// 磁盘文件本身是否包含内嵌封面及字节长度（列表扫描阶段不常驻封面原图字节）
  final bool hasSavedCover;
  final int? savedCoverSize;

  /// 仅当用户对封面做了未保存修改（[coverDirty] == true）时临时持有的草稿封面字节
  final Uint8List? draftCoverBytes;
  final String? coverMime;

  /// 磁盘文件（或同名 .lrc）是否存在歌词，以及完整歌词文本是否已按需加载到内存
  final bool hasSavedLyrics;
  final bool lyricsLoaded;
  final String? lyrics;

  // 扩展标签（标签编辑器）
  final String? albumArtist;
  final int? year;
  final int? trackNumber;
  final int? trackTotal;
  final int? discNumber;
  final int? discTotal;
  final String? genre;
  final String? composer;
  final String? comment;

  // 音频技术属性
  final int? durationMs;
  final int? bitrate;
  final int? sampleRate;

  // 编辑器脏状态与程序化同步版本号（仅程序化更新标签时递增，用于刷新表单）
  final bool hasUnsavedEdits;
  final bool coverDirty;
  final int syncRevision;

  /// 最近一次从磁盘读取或写入成功时的标签快照
  final AudioTrackSnapshot? savedSnapshot;

  // 匹配与处理状态
  final TrackProcessStatus status;
  final MetadataCandidate? matchedCandidate;
  final List<MetadataCandidate> candidates;
  final MetadataPatch? pendingPatch;
  final String? errorMessage;

  const AudioTrack({
    required this.filePath,
    required this.fileName,
    this.format,
    this.title,
    this.artist,
    this.album,
    this.hasSavedCover = false,
    this.savedCoverSize,
    this.draftCoverBytes,
    this.coverMime,
    this.hasSavedLyrics = false,
    this.lyricsLoaded = true,
    this.lyrics,
    this.albumArtist,
    this.year,
    this.trackNumber,
    this.trackTotal,
    this.discNumber,
    this.discTotal,
    this.genre,
    this.composer,
    this.comment,
    this.durationMs,
    this.bitrate,
    this.sampleRate,
    this.hasUnsavedEdits = false,
    this.coverDirty = false,
    this.syncRevision = 0,
    this.savedSnapshot,
    this.status = TrackProcessStatus.idle,
    this.matchedCandidate,
    this.candidates = const [],
    this.pendingPatch,
    this.errorMessage,
  });

  bool get hasTitle => title != null && title!.trim().isNotEmpty;
  bool get hasArtist => artist != null && artist!.trim().isNotEmpty;
  bool get hasAlbum => album != null && album!.trim().isNotEmpty;
  bool get hasCover => coverDirty
      ? (draftCoverBytes != null && draftCoverBytes!.isNotEmpty)
      : hasSavedCover;
  bool get hasLyrics => lyricsLoaded
      ? (lyrics != null && lyrics!.trim().isNotEmpty)
      : hasSavedLyrics;

  /// 是否所有自动补齐目标元数据（标题、艺术家、专辑、封面、歌词）均已齐全
  bool get isMetadataComplete =>
      hasTitle && hasArtist && hasAlbum && hasCover && hasLyrics;

  /// 缺失的核心元数据项名称列表
  List<String> get missingFields => [
    if (!hasTitle) '标题',
    if (!hasArtist) '艺术家',
    if (!hasAlbum) '专辑',
    if (!hasCover) '封面',
    if (!hasLyrics) '歌词',
  ];

  /// 以当前标签状态生成磁盘基准快照
  AudioTrack captureSavedSnapshot() {
    return copyWith(savedSnapshot: AudioTrackSnapshot.fromTrack(this));
  }

  static String? _normText(String? v) {
    final t = v?.trim();
    return (t == null || t.isEmpty) ? null : t;
  }

  static String? _normLyrics(String? v) {
    if (v == null || v.trim().isEmpty) return null;
    return v;
  }

  /// 判断单个字段相对于磁盘快照是否发生修改
  bool isFieldModified(TrackField field) {
    final snap = savedSnapshot;
    if (snap == null) return false;
    return switch (field) {
      TrackField.title => _normText(title) != _normText(snap.title),
      TrackField.artist => _normText(artist) != _normText(snap.artist),
      TrackField.album => _normText(album) != _normText(snap.album),
      TrackField.albumArtist =>
        _normText(albumArtist) != _normText(snap.albumArtist),
      TrackField.year => year != snap.year,
      TrackField.trackNumber => trackNumber != snap.trackNumber,
      TrackField.trackTotal => trackTotal != snap.trackTotal,
      TrackField.discNumber => discNumber != snap.discNumber,
      TrackField.discTotal => discTotal != snap.discTotal,
      TrackField.genre => _normText(genre) != _normText(snap.genre),
      TrackField.composer => _normText(composer) != _normText(snap.composer),
      TrackField.comment => _normText(comment) != _normText(snap.comment),
      TrackField.lyrics => (!lyricsLoaded && !snap.lyricsLoaded)
          ? false
          : _normLyrics(lyrics) != _normLyrics(snap.lyrics),
      TrackField.cover => coverDirty,
    };
  }

  /// 获取某字段在磁盘上的原始显示值（用于悬停提示）
  String originalFieldDisplayValue(TrackField field) {
    final snap = savedSnapshot;
    if (snap == null) return '无记录';
    final raw = switch (field) {
      TrackField.title => snap.title,
      TrackField.artist => snap.artist,
      TrackField.album => snap.album,
      TrackField.albumArtist => snap.albumArtist,
      TrackField.year => snap.year?.toString(),
      TrackField.trackNumber => snap.trackNumber?.toString(),
      TrackField.trackTotal => snap.trackTotal?.toString(),
      TrackField.discNumber => snap.discNumber?.toString(),
      TrackField.discTotal => snap.discTotal?.toString(),
      TrackField.genre => snap.genre,
      TrackField.composer => snap.composer,
      TrackField.comment => snap.comment,
      TrackField.lyrics =>
        snap.lyrics != null && snap.lyrics!.trim().isNotEmpty
            ? '原有 ${snap.lyrics!.split('\n').length} 行歌词'
            : (snap.hasLyrics ? '原有歌词' : null),
      TrackField.cover =>
        snap.hasCover
            ? (snap.coverByteLength != null && snap.coverByteLength! > 0
                  ? '原有封面 (${(snap.coverByteLength! / 1024).toStringAsFixed(0)} KB)'
                  : '原有封面')
            : null,
    };
    if (raw == null || raw.trim().isEmpty) return '空';
    return raw;
  }

  /// 基于磁盘快照精确计算当前是否存在未保存改动
  bool computeHasUnsavedEdits() {
    if (savedSnapshot == null) return hasUnsavedEdits;
    for (final field in TrackField.values) {
      if (isFieldModified(field)) return true;
    }
    return false;
  }

  /// 还原单个字段为磁盘快照中的原值，并递增 syncRevision 以同步输入框
  AudioTrack revertField(TrackField field) {
    final snap = savedSnapshot;
    if (snap == null) return this;
    final updated = switch (field) {
      TrackField.title => copyWith(title: snap.title),
      TrackField.artist => copyWith(artist: snap.artist),
      TrackField.album => copyWith(album: snap.album),
      TrackField.albumArtist => copyWith(albumArtist: snap.albumArtist),
      TrackField.year => copyWith(year: snap.year),
      TrackField.trackNumber => copyWith(trackNumber: snap.trackNumber),
      TrackField.trackTotal => copyWith(trackTotal: snap.trackTotal),
      TrackField.discNumber => copyWith(discNumber: snap.discNumber),
      TrackField.discTotal => copyWith(discTotal: snap.discTotal),
      TrackField.genre => copyWith(genre: snap.genre),
      TrackField.composer => copyWith(composer: snap.composer),
      TrackField.comment => copyWith(comment: snap.comment),
      TrackField.lyrics => copyWith(
        lyrics: snap.lyrics,
        hasSavedLyrics: snap.hasLyrics,
        lyricsLoaded: snap.lyricsLoaded,
      ),
      TrackField.cover => copyWith(
        hasSavedCover: snap.hasCover,
        savedCoverSize: snap.coverByteLength,
        draftCoverBytes: null,
        coverMime: snap.coverMime,
        coverDirty: false,
      ),
    };
    return updated.copyWith(
      hasUnsavedEdits: updated.computeHasUnsavedEdits(),
      coverDirty: updated.isFieldModified(TrackField.cover),
      syncRevision: syncRevision + 1,
    );
  }

  static const Object _unset = Object();

  AudioTrack copyWith({
    Object? format = _unset,
    Object? title = _unset,
    Object? artist = _unset,
    Object? album = _unset,
    bool? hasSavedCover,
    Object? savedCoverSize = _unset,
    Object? draftCoverBytes = _unset,
    Object? coverMime = _unset,
    bool? hasSavedLyrics,
    bool? lyricsLoaded,
    Object? lyrics = _unset,
    Object? albumArtist = _unset,
    Object? year = _unset,
    Object? trackNumber = _unset,
    Object? trackTotal = _unset,
    Object? discNumber = _unset,
    Object? discTotal = _unset,
    Object? genre = _unset,
    Object? composer = _unset,
    Object? comment = _unset,
    Object? durationMs = _unset,
    Object? bitrate = _unset,
    Object? sampleRate = _unset,
    bool? hasUnsavedEdits,
    bool? coverDirty,
    int? syncRevision,
    Object? savedSnapshot = _unset,
    TrackProcessStatus? status,
    Object? matchedCandidate = _unset,
    List<MetadataCandidate>? candidates,
    Object? pendingPatch = _unset,
    Object? errorMessage = _unset,
  }) {
    return AudioTrack(
      filePath: filePath,
      fileName: fileName,
      format: identical(format, _unset) ? this.format : format as String?,
      title: identical(title, _unset) ? this.title : title as String?,
      artist: identical(artist, _unset) ? this.artist : artist as String?,
      album: identical(album, _unset) ? this.album : album as String?,
      hasSavedCover: hasSavedCover ?? this.hasSavedCover,
      savedCoverSize: identical(savedCoverSize, _unset)
          ? this.savedCoverSize
          : savedCoverSize as int?,
      draftCoverBytes: identical(draftCoverBytes, _unset)
          ? this.draftCoverBytes
          : draftCoverBytes as Uint8List?,
      coverMime: identical(coverMime, _unset)
          ? this.coverMime
          : coverMime as String?,
      hasSavedLyrics: hasSavedLyrics ?? this.hasSavedLyrics,
      lyricsLoaded: lyricsLoaded ?? this.lyricsLoaded,
      lyrics: identical(lyrics, _unset) ? this.lyrics : lyrics as String?,
      albumArtist: identical(albumArtist, _unset)
          ? this.albumArtist
          : albumArtist as String?,
      year: identical(year, _unset) ? this.year : year as int?,
      trackNumber: identical(trackNumber, _unset)
          ? this.trackNumber
          : trackNumber as int?,
      trackTotal: identical(trackTotal, _unset)
          ? this.trackTotal
          : trackTotal as int?,
      discNumber: identical(discNumber, _unset)
          ? this.discNumber
          : discNumber as int?,
      discTotal: identical(discTotal, _unset)
          ? this.discTotal
          : discTotal as int?,
      genre: identical(genre, _unset) ? this.genre : genre as String?,
      composer: identical(composer, _unset)
          ? this.composer
          : composer as String?,
      comment: identical(comment, _unset) ? this.comment : comment as String?,
      durationMs: identical(durationMs, _unset)
          ? this.durationMs
          : durationMs as int?,
      bitrate: identical(bitrate, _unset) ? this.bitrate : bitrate as int?,
      sampleRate: identical(sampleRate, _unset)
          ? this.sampleRate
          : sampleRate as int?,
      hasUnsavedEdits: hasUnsavedEdits ?? this.hasUnsavedEdits,
      coverDirty: coverDirty ?? this.coverDirty,
      syncRevision: syncRevision ?? this.syncRevision,
      savedSnapshot: identical(savedSnapshot, _unset)
          ? this.savedSnapshot
          : savedSnapshot as AudioTrackSnapshot?,
      status: status ?? this.status,
      matchedCandidate: identical(matchedCandidate, _unset)
          ? this.matchedCandidate
          : matchedCandidate as MetadataCandidate?,
      candidates: candidates ?? this.candidates,
      pendingPatch: identical(pendingPatch, _unset)
          ? this.pendingPatch
          : pendingPatch as MetadataPatch?,
      errorMessage: identical(errorMessage, _unset)
          ? this.errorMessage
          : errorMessage as String?,
    );
  }
}
