import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../lyrics/lyric_serializer.dart';
import '../models/audio_track.dart';
import '../models/metadata_patch.dart';
import '../src/rust/api/audio_tag.dart';

/// Lofty-rs 支持的单个音频容器格式及其可写/只读标签说明
class AudioFormatSpec {
  final String name;
  final List<String> extensions;
  final String primaryWritableTag;
  final List<String> writableTags;
  final List<String> readOnlyTags;

  const AudioFormatSpec({
    required this.name,
    required this.extensions,
    required this.primaryWritableTag,
    required this.writableTags,
    this.readOnlyTags = const [],
  });
}

/// 通过 flutter_rust_bridge + Lofty 读写本地音频元数据
class TagRepository {
  /// 与当前集成版本 lofty-rs 0.25.5 完全对齐的 12 种音频格式规格表
  /// 注：
  /// 1. 带只读标记的附属标签（FLAC/APE/MPC 的 ID3v2、MPC 的 ID3v1）仅支持读取，写入始终落盘至主可写标签
  /// 2. DSF 尚未包含在 lofty 0.25.5 发布版中，故暂不纳入白名单
  static const List<AudioFormatSpec> formatSpecs = [
    AudioFormatSpec(
      name: 'FLAC',
      extensions: ['.flac'],
      primaryWritableTag: 'Vorbis Comments',
      writableTags: ['Vorbis Comments'],
      readOnlyTags: ['ID3v2'],
    ),
    AudioFormatSpec(
      name: 'MPEG (MP3 / MP2 / MP1)',
      extensions: ['.mp3', '.mp2', '.mp1'],
      primaryWritableTag: 'ID3v2',
      writableTags: ['ID3v2', 'ID3v1', 'APE', 'Lyrics3'],
    ),
    AudioFormatSpec(
      name: 'MP4 / M4A',
      extensions: ['.m4a', '.mp4', '.m4b', '.m4p', '.m4r'],
      primaryWritableTag: 'iTunes ilst',
      writableTags: ['iTunes ilst'],
    ),
    AudioFormatSpec(
      name: 'AAC (ADTS)',
      extensions: ['.aac'],
      primaryWritableTag: 'ID3v2',
      writableTags: ['ID3v2', 'ID3v1'],
    ),
    AudioFormatSpec(
      name: 'Ogg Vorbis',
      extensions: ['.ogg'],
      primaryWritableTag: 'Vorbis Comments',
      writableTags: ['Vorbis Comments'],
    ),
    AudioFormatSpec(
      name: 'Opus',
      extensions: ['.opus'],
      primaryWritableTag: 'Vorbis Comments',
      writableTags: ['Vorbis Comments'],
    ),
    AudioFormatSpec(
      name: 'Speex',
      extensions: ['.spx'],
      primaryWritableTag: 'Vorbis Comments',
      writableTags: ['Vorbis Comments'],
    ),
    AudioFormatSpec(
      name: 'WAV',
      extensions: ['.wav', '.wave'],
      primaryWritableTag: 'ID3v2',
      writableTags: ['ID3v2', 'RIFF INFO'],
    ),
    AudioFormatSpec(
      name: 'AIFF',
      extensions: ['.aiff', '.aif', '.afc', '.aifc'],
      primaryWritableTag: 'ID3v2',
      writableTags: ['ID3v2', 'Text Chunks'],
    ),
    AudioFormatSpec(
      name: 'APE',
      extensions: ['.ape'],
      primaryWritableTag: 'APE',
      writableTags: ['APE', 'ID3v1'],
      readOnlyTags: ['ID3v2'],
    ),
    AudioFormatSpec(
      name: 'WavPack',
      extensions: ['.wv'],
      primaryWritableTag: 'APE',
      writableTags: ['APE', 'ID3v1'],
    ),
    AudioFormatSpec(
      name: 'MPC (Musepack)',
      extensions: ['.mpc', '.mp+', '.mpp'],
      primaryWritableTag: 'APE',
      writableTags: ['APE'],
      readOnlyTags: ['ID3v2', 'ID3v1'],
    ),
  ];

  /// Lofty 0.25.5 支持的所有音频扩展名白名单（与 FileType::from_ext 完全一致）
  static const Set<String> supportedExtensions = {
    '.flac',
    '.mp3',
    '.mp2',
    '.mp1',
    '.m4a',
    '.mp4',
    '.m4b',
    '.m4p',
    '.m4r',
    '.aac',
    '.ogg',
    '.opus',
    '.spx',
    '.wav',
    '.wave',
    '.aiff',
    '.aif',
    '.afc',
    '.aifc',
    '.ape',
    '.wv',
    '.mpc',
    '.mp+',
    '.mpp',
  };

  bool isSupportedAudioFile(String filePath) {
    final ext = p.extension(filePath).toLowerCase();
    return supportedExtensions.contains(ext);
  }

  /// 计算音频文件对应的同目录同名 .lrc 歌词文件路径
  static String lrcPathForAudio(String audioFilePath) {
    return '${p.withoutExtension(audioFilePath)}.lrc';
  }

  /// 判断音频文件同目录下是否已存在非空的同名 .lrc 文件
  bool hasExternalLrcFile(String audioFilePath) {
    final lrcFile = File(lrcPathForAudio(audioFilePath));
    return lrcFile.existsSync() && lrcFile.lengthSync() > 0;
  }

  /// 读取同目录同名 .lrc 文件（UTF-8）
  Future<String?> readExternalLrcFile(String audioFilePath) async {
    final lrcFile = File(lrcPathForAudio(audioFilePath));
    if (!await lrcFile.exists()) return null;
    try {
      final text = await lrcFile.readAsString(encoding: utf8);
      return _normalizeLyrics(text);
    } catch (_) {
      return null;
    }
  }

  /// 将歌词文本以 UTF-8 写入同目录同名 .lrc 文件
  Future<void> writeExternalLrcFile(String audioFilePath, String lyrics) async {
    final normalized = _normalizeLyrics(lyrics);
    if (normalized == null) return;
    final lrcFile = File(lrcPathForAudio(audioFilePath));
    await lrcFile.writeAsString(normalized, encoding: utf8, flush: true);
  }

  /// 扫描目录中的受支持音频文件
  Future<List<String>> scanDirectory(
    String directoryPath, {
    bool recursive = true,
  }) async {
    final dir = Directory(directoryPath);
    if (!await dir.exists()) return const [];

    final files = <String>[];
    await for (final entity in dir.list(
      recursive: recursive,
      followLinks: false,
    )) {
      if (entity is File && isSupportedAudioFile(entity.path)) {
        files.add(entity.path);
      }
    }
    files.sort();
    return files;
  }

  /// 读取单个音频文件的完整标签与基础属性（默认仅探测封面是否存在/大小，不常驻封面原图字节）
  Future<AudioTrack> readTrack(
    String filePath, {
    bool needCover = false,
    bool probeCoverMeta = true,
    bool needLyrics = true,
    bool needAudioProps = true,
  }) async {
    final info = await readAudioTag(
      path: filePath,
      options: AudioTagReadOptions(
        needCover: needCover,
        probeCoverMeta: probeCoverMeta,
        needLyrics: needLyrics,
        needAudioProps: needAudioProps,
      ),
    );

    var resolvedLyrics = _normalizeLyrics(info.lyrics);
    if (needLyrics && resolvedLyrics == null) {
      resolvedLyrics = await readExternalLrcFile(filePath);
    }

    return AudioTrack(
      filePath: filePath,
      fileName: p.basename(filePath),
      format: info.format,
      title: _normalizeOptional(info.title),
      artist: _normalizeOptional(info.artist),
      album: _normalizeOptional(info.album),
      albumArtist: _normalizeOptional(info.albumArtist),
      year: info.year,
      trackNumber: info.trackNumber,
      trackTotal: info.trackTotal,
      discNumber: info.discNumber,
      discTotal: info.discTotal,
      genre: _normalizeOptional(info.genre),
      composer: _normalizeOptional(info.composer),
      comment: _normalizeOptional(info.comment),
      hasSavedCover: info.hasCover,
      savedCoverSize: info.coverSize?.toInt(),
      coverMime: info.coverMime,
      lyrics: resolvedLyrics,
      durationMs: info.durationMs?.toInt(),
      bitrate: info.bitrate,
      sampleRate: info.sampleRate,
    ).captureSavedSnapshot();
  }

  /// 按需读取单个音频文件的内嵌封面原图字节（跳过歌词与音频技术属性解析）
  Future<({Uint8List bytes, String? mime})?> readTrackCover(
    String filePath,
  ) async {
    final info = await readAudioTag(
      path: filePath,
      options: const AudioTagReadOptions(
        needCover: true,
        probeCoverMeta: false,
        needLyrics: false,
        needAudioProps: false,
      ),
    );
    final bytes = info.cover;
    if (bytes == null || bytes.isEmpty) return null;
    return (bytes: bytes, mime: info.coverMime);
  }

  /// 自动补全模式：按 [lyricSaveTarget] 将补丁回写到音频文件与/或同名 .lrc 文件
  Future<void> applyPatch(
    String filePath,
    MetadataPatch patch, {
    LyricSaveTarget lyricSaveTarget = LyricSaveTarget.embeddedOnly,
  }) async {
    await writeAudioTag(
      path: filePath,
      request: AudioTagWriteRequest(
        title: patch.title,
        artist: patch.artist,
        album: patch.album,
        albumArtist: patch.albumArtist,
        year: patch.year,
        trackNumber: patch.trackNumber,
        trackTotal: patch.trackTotal,
        discNumber: patch.discNumber,
        discTotal: patch.discTotal,
        genre: patch.genre,
        composer: patch.composer,
        comment: patch.comment,
        cover: patch.coverBytes,
        coverMime: patch.coverMime,
        lyrics: lyricSaveTarget.writeEmbedded ? patch.lyrics : null,
        overwriteExisting: patch.overwriteExisting,
      ),
    );

    if (lyricSaveTarget.writeLrcFile &&
        patch.lyrics != null &&
        patch.lyrics!.trim().isNotEmpty) {
      if (patch.overwriteExisting || !hasExternalLrcFile(filePath)) {
        await writeExternalLrcFile(filePath, patch.lyrics!);
      }
    }
  }

  /// 标签编辑器模式：按 [lyricSaveTarget] 将用户编辑后的标签保存到音频文件与/或同名 .lrc 文件
  Future<void> saveEditorTrack(
    AudioTrack track, {
    LyricSaveTarget lyricSaveTarget = LyricSaveTarget.embeddedOnly,
  }) async {
    String? embeddedLyricsToWrite = track.lyrics;
    if (!lyricSaveTarget.writeEmbedded) {
      // 仅写入 .lrc 时保留音频文件中原有的内嵌歌词，不误删
      final existing = await readAudioTag(
        path: track.filePath,
        options: const AudioTagReadOptions(
          needCover: false,
          probeCoverMeta: false,
          needLyrics: true,
          needAudioProps: false,
        ),
      );
      embeddedLyricsToWrite = _normalizeLyrics(existing.lyrics);
    }

    await saveAudioTagEditor(
      path: track.filePath,
      data: AudioTagEditorData(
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
        lyrics: embeddedLyricsToWrite,
        updateCover: track.coverDirty,
        cover: track.draftCoverBytes,
        coverMime: track.coverMime,
      ),
    );

    if (lyricSaveTarget.writeLrcFile && track.hasLyrics) {
      await writeExternalLrcFile(track.filePath, track.lyrics!);
    }
  }

  static String? _normalizeOptional(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }

  static String? _normalizeLyrics(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    return value;
  }
}
