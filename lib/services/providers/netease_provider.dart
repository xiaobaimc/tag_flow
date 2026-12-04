import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../lyrics/decryptor/eapi_decryptor.dart';
import '../../lyrics/lyric_info_filter.dart';
import '../../lyrics/lyric_serializer.dart';
import '../../lyrics/parser/parsed_models.dart';
import '../../lyrics/parser/yrc_parser.dart';
import '../../models/metadata_candidate.dart';
import 'music_metadata_provider.dart';

/// 网易云音乐元数据提供者
class NeteaseMetadataProvider implements MusicMetadataProvider {
  static const _baseUrl = 'https://music.163.com';
  static const _timeout = Duration(seconds: 10);

  static const _apiHeaders = {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36',
    'Referer': 'https://music.163.com/',
    'Content-Type': 'application/x-www-form-urlencoded',
  };

  static const _imageHeaders = {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36',
    'Referer': 'https://music.163.com/',
  };

  final YrcParser _yrcParser = YrcParser();
  static final RegExp _lrcPattern = RegExp(r'\[(\d+):(\d{1,2})[.:](\d{1,3})\]');

  static const int _wordLookaheadLines = 4;
  static const int _lineOffsetToleranceMs = 1000;
  static const int _lineMatchToleranceMs = 60;

  @override
  MusicPlatform get platform => MusicPlatform.netease;

  @override
  Future<List<MetadataCandidate>> searchTracks(
    MetadataSearchQuery query,
  ) async {
    final keyword = query.rawKeyword.trim();
    if (keyword.isEmpty) return const [];

    var songs = await _querySearchEapi(keyword);
    if (songs.isEmpty) {
      songs = await _querySearchPlain(keyword);
    }

    // 带歌手搜索无结果时，退回仅按歌名再查一次
    if (songs.isEmpty &&
        query.origin == SearchQueryOrigin.embeddedTags &&
        query.title != null &&
        query.title!.trim().isNotEmpty &&
        query.title!.trim() != keyword) {
      songs = await _querySearchEapi(query.title!.trim());
      if (songs.isEmpty) {
        songs = await _querySearchPlain(query.title!.trim());
      }
    }

    return songs
        .map(_parseSongCandidate)
        .whereType<MetadataCandidate>()
        .toList();
  }

  Future<List<Map<String, dynamic>>> _querySearchEapi(String keyword) async {
    const path = '/api/cloudsearch/pc';
    final params = {'s': keyword, 'type': 1, 'offset': 0, 'limit': 15};
    final encrypted = EapiDecryptor.encryptParams(path, params);

    try {
      final response = await http
          .post(
            Uri.parse('$_baseUrl/eapi/cloudsearch/pc'),
            headers: _apiHeaders,
            body: encrypted,
          )
          .timeout(_timeout);

      if (response.statusCode != 200) return const [];
      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      if (data['code'] != 200) return const [];

      final result = data['result'] as Map<String, dynamic>? ?? const {};
      final songs = result['songs'] as List<dynamic>? ?? const [];
      return songs.whereType<Map<String, dynamic>>().toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<Map<String, dynamic>>> _querySearchPlain(String keyword) async {
    try {
      final response = await http
          .post(
            Uri.parse('$_baseUrl/api/cloudsearch/pc'),
            headers: _apiHeaders,
            body: {
              's': keyword,
              'type': '1',
              'offset': '0',
              'limit': '15',
              'total': 'true',
            },
          )
          .timeout(_timeout);

      if (response.statusCode != 200) return const [];
      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      if (data['code'] != 200) return const [];

      final result = data['result'] as Map<String, dynamic>? ?? const {};
      final songs = result['songs'] as List<dynamic>? ?? const [];
      return songs.whereType<Map<String, dynamic>>().toList();
    } catch (_) {
      return const [];
    }
  }

  MetadataCandidate? _parseSongCandidate(Map<String, dynamic> song) {
    final id = (song['id'] as num?)?.toInt();
    final title = (song['name'] as String?)?.trim() ?? '';
    if (id == null || title.isEmpty) return null;

    final artistsList = song['ar'] as List<dynamic>? ?? const [];
    final artists = artistsList
        .whereType<Map<String, dynamic>>()
        .map((a) => (a['name'] as String?)?.trim() ?? '')
        .where((n) => n.isNotEmpty)
        .toList();

    final albumMap = song['al'] as Map<String, dynamic>?;
    final albumName = (albumMap?['name'] as String?)?.trim();
    final albumId = (albumMap?['id'] as num?)?.toInt();
    final rawPicUrl = (albumMap?['picUrl'] as String?)?.trim();
    final coverUrl = _normalizeHttps(rawPicUrl);

    final durationMs = (song['dt'] as num?)?.toInt();
    final trackNumber = (song['no'] as num?)?.toInt();
    final discNumber = _parseDiscNumber(song['cd']);
    final publishTimeMs = (song['publishTime'] as num?)?.toInt();
    final year = _yearFromEpochMs(publishTimeMs);

    return MetadataCandidate(
      platform: MusicPlatform.netease,
      platformTrackId: id.toString(),
      title: title,
      artists: artists,
      album: (albumName != null && albumName.isNotEmpty) ? albumName : null,
      year: year,
      trackNumber: (trackNumber != null && trackNumber > 0)
          ? trackNumber
          : null,
      discNumber: discNumber,
      durationMs: (durationMs != null && durationMs > 0) ? durationMs : null,
      coverUrl: coverUrl,
      extras: {if (albumId != null && albumId > 0) 'albumId': '$albumId'},
    );
  }

  @override
  Future<CoverImageData?> fetchCover(
    MetadataCandidate candidate, {
    int preferredSize = 800,
  }) async {
    var baseUrl = candidate.coverUrl;

    // 搜索结果未返回 al.picUrl 时，通过歌曲详情接口兜底
    if (baseUrl == null || baseUrl.isEmpty) {
      baseUrl = await _fetchCoverUrlFromSongDetail(candidate.platformTrackId);
    }
    if (baseUrl == null || baseUrl.isEmpty) return null;

    final cleanBase = _stripQueryParams(_normalizeHttps(baseUrl)!);
    if (preferredSize <= 0) {
      return _downloadImage(cleanBase);
    }

    final sizedUrl = '$cleanBase?param=${preferredSize}y$preferredSize';

    final sized = await _downloadImage(sizedUrl);
    if (sized != null) return sized;

    return _downloadImage(cleanBase);
  }

  Future<String?> _fetchCoverUrlFromSongDetail(String songId) async {
    final numericId = int.tryParse(songId);
    if (numericId == null) return null;

    try {
      final response = await http
          .post(
            Uri.parse('$_baseUrl/api/v3/song/detail'),
            headers: _apiHeaders,
            body: {
              'c': jsonEncode([
                {'id': numericId},
              ]),
            },
          )
          .timeout(_timeout);

      if (response.statusCode != 200) return null;
      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      if (data['code'] != 200) return null;

      final songs = data['songs'] as List<dynamic>? ?? const [];
      if (songs.isEmpty || songs.first is! Map<String, dynamic>) return null;
      final song = songs.first as Map<String, dynamic>;
      final al = song['al'] as Map<String, dynamic>?;
      return _normalizeHttps((al?['picUrl'] as String?)?.trim());
    } catch (_) {
      return null;
    }
  }

  Future<CoverImageData?> _downloadImage(String url) async {
    try {
      final response = await http
          .get(Uri.parse(url), headers: _imageHeaders)
          .timeout(_timeout);
      if (response.statusCode != 200) return null;
      final bytes = response.bodyBytes;
      final mime = CoverDownloadHelper.detectImageMime(
        bytes,
        response.headers['content-type'],
      );
      if (mime == null) return null;
      return CoverImageData(bytes: bytes, mimeType: mime);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<LyricFetchResult?> fetchLyrics(
    MetadataCandidate candidate, {
    EmbeddedLyricFormat format = EmbeddedLyricFormat.standardLrc,
    bool includeTranslation = true,
    bool includeRomaji = true,
    bool filterMetadataLines = false,
  }) async {
    final songId = int.tryParse(candidate.platformTrackId);
    if (songId == null) return null;

    const path = '/api/song/lyric/v1';
    final params = {'id': songId, 'lv': -1, 'tv': -1, 'rv': -1, 'yv': -1};
    final encrypted = EapiDecryptor.encryptParams(path, params);

    try {
      final response = await http
          .post(
            Uri.parse('$_baseUrl/eapi/song/lyric/v1'),
            headers: _apiHeaders,
            body: encrypted,
          )
          .timeout(_timeout);

      if (response.statusCode != 200) return null;
      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      if (data['code'] != 200) return null;

      final yrcContent =
          (data['yrc'] as Map<String, dynamic>?)?['lyric'] as String? ?? '';
      final lrcContent =
          (data['lrc'] as Map<String, dynamic>?)?['lyric'] as String? ?? '';
      final tlyricContent =
          (data['tlyric'] as Map<String, dynamic>?)?['lyric'] as String? ?? '';
      final romalrcContent =
          (data['romalrc'] as Map<String, dynamic>?)?['lyric'] as String? ?? '';

      final yrcLines = yrcContent.isNotEmpty
          ? _yrcParser.parse(yrcContent).lines
          : <ParsedLine>[];

      var lines = _parseLrcToLines(lrcContent);
      if (yrcLines.isNotEmpty) {
        lines = _attachWordTimings(lines, yrcLines);
      } else if (lines.isEmpty) {
        lines = yrcLines;
      }

      if (lines.isEmpty) return null;

      final transLines = tlyricContent.isNotEmpty
          ? _parseLrcToLines(tlyricContent)
          : <ParsedLine>[];
      final romaLines = romalrcContent.isNotEmpty
          ? _parseLrcToLines(romalrcContent)
          : <ParsedLine>[];

      final parsed = ParsedLyrics(
        lines: lines,
        translationLines: transLines,
        romajiLines: romaLines,
      );

      final serialized = LyricSerializer.serialize(
        parsed,
        format: format,
        includeTranslation: includeTranslation,
        includeRomaji: includeRomaji,
        filterMetadataLines: filterMetadataLines,
        trackInfo: LyricTrackInfo(
          title: candidate.title,
          artists: candidate.artists,
        ),
      );
      if (serialized.isEmpty) return null;

      return LyricFetchResult(
        formattedLyrics: serialized,
        hasWordTimestamps: parsed.hasWordTimestamps,
        hasTranslation: transLines.isNotEmpty,
        hasRomaji: romaLines.isNotEmpty,
      );
    } catch (_) {
      return null;
    }
  }

  List<ParsedLine> _attachWordTimings(
    List<ParsedLine> baseLines,
    List<ParsedLine> wordLines,
  ) {
    if (baseLines.isEmpty || wordLines.isEmpty) return baseLines;

    final result = <ParsedLine>[];
    var j = 0;

    for (final base in baseLines) {
      final int windowEnd = (j + _wordLookaheadLines) < wordLines.length
          ? (j + _wordLookaheadLines)
          : wordLines.length;

      var matchedIndex = -1;
      for (var k = j; k < windowEnd; k++) {
        if (wordLines[k].words.isNotEmpty &&
            _isSameText(base.text, wordLines[k].text)) {
          matchedIndex = k;
          break;
        }
      }

      if (matchedIndex < 0) {
        for (var k = j; k < windowEnd; k++) {
          if (wordLines[k].words.isEmpty) continue;
          if ((wordLines[k].startMs - base.startMs).abs() <=
              _lineMatchToleranceMs) {
            matchedIndex = k;
            break;
          }
        }
      }

      if (matchedIndex < 0) {
        while (j < wordLines.length &&
            wordLines[j].startMs < base.startMs - _lineOffsetToleranceMs) {
          j++;
        }
        result.add(base);
        continue;
      }

      result.add(
        ParsedLine(
          startMs: base.startMs,
          endMs: base.endMs,
          words: wordLines[matchedIndex].words,
        ),
      );
      j = matchedIndex + 1;
    }

    return result;
  }

  static bool _isSameText(String a, String b) {
    final na = a.replaceAll(RegExp(r'\s+'), '');
    final nb = b.replaceAll(RegExp(r'\s+'), '');
    return na.isNotEmpty && na == nb;
  }

  List<ParsedLine> _parseLrcToLines(String lrcContent) {
    final lines = <ParsedLine>[];

    for (var raw in lrcContent.split('\n')) {
      raw = raw.trim();
      if (raw.isEmpty) continue;

      if (raw.startsWith('{') && raw.endsWith('}')) {
        try {
          final jsonMap = jsonDecode(raw) as Map<String, dynamic>;
          final timeMs = (jsonMap['t'] as num?)?.toInt() ?? 0;
          final cArr = jsonMap['c'] as List<dynamic>? ?? const [];
          final buffer = StringBuffer();
          for (final item in cArr) {
            if (item is Map && item.containsKey('tx')) {
              buffer.write(item['tx'] ?? '');
            }
          }
          final text = buffer.toString().trim();
          if (text.isNotEmpty) {
            lines.add(
              ParsedLine(
                startMs: timeMs,
                endMs: timeMs,
                words: [ParsedWord(startMs: timeMs, endMs: timeMs, text: text)],
              ),
            );
          }
          continue;
        } catch (_) {}
      }

      final match = _lrcPattern.firstMatch(raw);
      if (match == null) continue;

      final ms =
          int.parse(match.group(1)!) * 60000 +
          int.parse(match.group(2)!) * 1000 +
          int.parse(match.group(3)!.padRight(3, '0').substring(0, 3));
      final text = raw.substring(match.end).trim();
      if (text.isEmpty) continue;

      lines.add(
        ParsedLine(
          startMs: ms,
          endMs: ms,
          words: [ParsedWord(startMs: ms, endMs: ms, text: text)],
        ),
      );
    }

    return lines;
  }

  static String? _normalizeHttps(String? url) {
    if (url == null || url.isEmpty) return null;
    if (url.startsWith('http://')) {
      return 'https://${url.substring(7)}';
    }
    return url;
  }

  static String _stripQueryParams(String url) {
    final idx = url.indexOf('?');
    return idx >= 0 ? url.substring(0, idx) : url;
  }

  static int? _parseDiscNumber(dynamic rawCd) {
    if (rawCd is int) return rawCd > 0 ? rawCd : null;
    if (rawCd is String) {
      final parsed = int.tryParse(rawCd.trim());
      if (parsed != null && parsed > 0) return parsed;
    }
    return null;
  }

  static int? _yearFromEpochMs(int? epochMs) {
    if (epochMs == null || epochMs <= 0) return null;
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs, isUtc: true);
    return (dt.year >= 1900 && dt.year <= 2100) ? dt.year : null;
  }
}
