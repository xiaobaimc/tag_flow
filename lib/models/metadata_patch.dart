import 'dart:typed_data';

import 'metadata_candidate.dart';

/// 准备写回音频文件的元数据补丁
class MetadataPatch {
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
  final Uint8List? coverBytes;
  final String? coverMime;
  final String? lyrics;
  final MusicPlatform sourcePlatform;
  final double confidence;
  final bool overwriteExisting;

  const MetadataPatch({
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
    this.coverBytes,
    this.coverMime,
    this.lyrics,
    required this.sourcePlatform,
    required this.confidence,
    this.overwriteExisting = false,
  });

  bool get hasAnyChange =>
      (title != null && title!.trim().isNotEmpty) ||
      (artist != null && artist!.trim().isNotEmpty) ||
      (album != null && album!.trim().isNotEmpty) ||
      (albumArtist != null && albumArtist!.trim().isNotEmpty) ||
      year != null ||
      trackNumber != null ||
      trackTotal != null ||
      discNumber != null ||
      discTotal != null ||
      (genre != null && genre!.trim().isNotEmpty) ||
      (composer != null && composer!.trim().isNotEmpty) ||
      (comment != null && comment!.trim().isNotEmpty) ||
      (coverBytes != null && coverBytes!.isNotEmpty) ||
      (lyrics != null && lyrics!.trim().isNotEmpty);
}
