import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../../lyrics/decryptor/krc_decryptor.dart';
import '../../lyrics/lyric_info_filter.dart';
import '../../lyrics/lyric_serializer.dart';
import '../../lyrics/parser/krc_parser.dart';
import '../../models/metadata_candidate.dart';
import '../filename_parser.dart';
import 'music_metadata_provider.dart';

/// 酷狗音乐元数据提供者
class KugouMetadataProvider implements MusicMetadataProvider {
  static const _signatureKey = 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA';
  static const _clientVer = '11070';
  static const _timeout = Duration(seconds: 10);

  static const _browserHeaders = {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36',
  };

  static final RegExp _htmlTagRegExp = RegExp(r'<[^>]+>');

  final KrcParser _krcParser = KrcParser();

  @override
  MusicPlatform get platform => MusicPlatform.kugou;

  static String _md5Hash(String text) =>
      md5.convert(utf8.encode(text)).toString();

  static String _generateSignature(Map<String, String> params) {
    final sorted = params.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final paramStr = sorted.map((e) => '${e.key}=${e.value}').join();
    return _md5Hash('$_signatureKey$paramStr$_signatureKey');
  }

  @override
  Future<List<MetadataCandidate>> searchTracks(
    MetadataSearchQuery query,
  ) async {
    final keyword = query.rawKeyword.trim();
    if (keyword.isEmpty) return const [];

    var candidates = await _searchViaWebV2(keyword);
    if (candidates.isEmpty) {
      candidates = await _searchViaMobileV3(keyword);
    }

    if (candidates.isEmpty &&
        query.origin == SearchQueryOrigin.embeddedTags &&
        query.title != null &&
        query.title!.trim().isNotEmpty &&
        query.title!.trim() != keyword) {
      final titleOnly = query.title!.trim();
      candidates = await _searchViaWebV2(titleOnly);
      if (candidates.isEmpty) {
        candidates = await _searchViaMobileV3(titleOnly);
      }
    }

    return candidates;
  }

  /// 首选 Web Search v2（HTTPS，直接返回 Singers[]、PublishDate、Image / union_cover）
  Future<List<MetadataCandidate>> _searchViaWebV2(String keyword) async {
    try {
      final uri = Uri.parse('https://songsearch.kugou.com/song_search_v2')
          .replace(
            queryParameters: {
              'keyword': keyword,
              'platform': 'WebFilter',
              'format': 'json',
              'page': '1',
              'pagesize': '15',
            },
          );
      final response = await http
          .get(uri, headers: _browserHeaders)
          .timeout(_timeout);
      if (response.statusCode != 200) return const [];

      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      final lists =
          (data['data'] as Map<String, dynamic>?)?['lists'] as List<dynamic>? ??
          const [];

      final flattened = <Map<String, dynamic>>[];
      final seenHashes = <String>{};

      void addItem(Map<String, dynamic> item) {
        final hash = ((item['FileHash'] as String?) ?? '').trim().toUpperCase();
        if (hash.isEmpty || !seenHashes.add(hash)) return;
        flattened.add(item);
      }

      for (final entry in lists.whereType<Map<String, dynamic>>()) {
        addItem(entry);
        final grp = entry['Grp'];
        if (grp is List) {
          for (final sub in grp.whereType<Map<String, dynamic>>()) {
            addItem(sub);
          }
        }
      }

      return flattened
          .map(_parseWebV2Item)
          .whereType<MetadataCandidate>()
          .toList();
    } catch (_) {
      return const [];
    }
  }

  MetadataCandidate? _parseWebV2Item(Map<String, dynamic> item) {
    final hash = ((item['FileHash'] as String?) ?? '').trim();
    final rawTitle = ((item['SongName'] as String?) ?? '')
        .replaceAll(_htmlTagRegExp, '')
        .trim();
    if (hash.isEmpty || rawTitle.isEmpty) return null;

    final singersRaw = item['Singers'] as List<dynamic>? ?? const [];
    var artists = singersRaw
        .whereType<Map<String, dynamic>>()
        .map((s) => (s['name'] as String?)?.trim() ?? '')
        .where((n) => n.isNotEmpty)
        .toList();

    if (artists.isEmpty) {
      final singerName = ((item['SingerName'] as String?) ?? '')
          .replaceAll(_htmlTagRegExp, '')
          .trim();
      artists = FilenameParser.splitArtists(singerName);
    }

    final albumName = ((item['AlbumName'] as String?) ?? '')
        .replaceAll(_htmlTagRegExp, '')
        .trim();
    final albumId = (item['AlbumID']?.toString() ?? '').trim();
    final mixSongId = (item['MixSongID']?.toString() ?? '').trim();
    final durationSec = (item['Duration'] as num?)?.toInt() ?? 0;
    final year = _parseYear((item['PublishDate'] as String?)?.trim());

    final transParam = item['trans_param'] as Map<String, dynamic>?;
    final coverTemplate = _pickFirstNonEmpty([
      item['Image'] as String?,
      transParam?['union_cover'] as String?,
      item['AlbumImage'] as String?,
    ]);

    return MetadataCandidate(
      platform: MusicPlatform.kugou,
      platformTrackId: hash,
      title: rawTitle,
      artists: artists,
      album: albumName.isNotEmpty ? albumName : null,
      year: year,
      durationMs: durationSec > 0 ? durationSec * 1000 : null,
      coverUrl: coverTemplate != null
          ? _resolveCoverTemplate(coverTemplate, 800)
          : null,
      extras: {
        'hash': hash,
        if (albumId.isNotEmpty && albumId != '0') 'albumId': albumId,
        if (mixSongId.isNotEmpty) 'albumAudioId': mixSongId,
        'coverTemplate': ?coverTemplate,
      },
    );
  }

  /// 备选 Mobile CDN Search v3（HTTP）
  Future<List<MetadataCandidate>> _searchViaMobileV3(String keyword) async {
    try {
      final uri = Uri.parse('http://mobilecdn.kugou.com/api/v3/search/song')
          .replace(
            queryParameters: {
              'format': 'json',
              'keyword': keyword,
              'page': '1',
              'pagesize': '15',
              'showtype': '1',
            },
          );
      final response = await http
          .get(uri, headers: _browserHeaders)
          .timeout(_timeout);
      if (response.statusCode != 200) return const [];

      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      if (data['status'] != 1) return const [];

      final rawInfo =
          (data['data'] as Map<String, dynamic>?)?['info'] as List<dynamic>? ??
          const [];

      final flattened = <Map<String, dynamic>>[];
      final seenHashes = <String>{};

      void addItem(Map<String, dynamic> item) {
        final hash = ((item['hash'] as String?) ?? '').trim().toUpperCase();
        if (hash.isEmpty || !seenHashes.add(hash)) return;
        flattened.add(item);
      }

      for (final entry in rawInfo.whereType<Map<String, dynamic>>()) {
        addItem(entry);
        final group = entry['group'];
        if (group is List) {
          for (final sub in group.whereType<Map<String, dynamic>>()) {
            addItem(sub);
          }
        }
      }

      return flattened
          .map(_parseMobileV3Item)
          .whereType<MetadataCandidate>()
          .toList();
    } catch (_) {
      return const [];
    }
  }

  MetadataCandidate? _parseMobileV3Item(Map<String, dynamic> item) {
    final hash = ((item['hash'] as String?) ?? '').trim();
    final title = ((item['songname'] as String?) ?? '').trim();
    if (hash.isEmpty || title.isEmpty) return null;

    final singerName = ((item['singername'] as String?) ?? '').trim();
    final artists = FilenameParser.splitArtists(singerName);
    final albumName = ((item['album_name'] as String?) ?? '').trim();
    final albumId = (item['album_id']?.toString() ?? '').trim();
    final albumAudioId = (item['album_audio_id']?.toString() ?? '').trim();
    final durationSec = (item['duration'] as num?)?.toInt() ?? 0;

    final transParam = item['trans_param'] as Map<String, dynamic>?;
    final coverTemplate = _pickFirstNonEmpty([
      transParam?['union_cover'] as String?,
    ]);

    return MetadataCandidate(
      platform: MusicPlatform.kugou,
      platformTrackId: hash,
      title: title,
      artists: artists,
      album: albumName.isNotEmpty ? albumName : null,
      durationMs: durationSec > 0 ? durationSec * 1000 : null,
      coverUrl: coverTemplate != null
          ? _resolveCoverTemplate(coverTemplate, 800)
          : null,
      extras: {
        'hash': hash,
        if (albumId.isNotEmpty && albumId != '0') 'albumId': albumId,
        if (albumAudioId.isNotEmpty) 'albumAudioId': albumAudioId,
        'coverTemplate': ?coverTemplate,
      },
    );
  }

  @override
  Future<CoverImageData?> fetchCover(
    MetadataCandidate candidate, {
    int preferredSize = 800,
  }) async {
    // 1. 优先使用搜索结果自带的封面模板（Image / trans_param.union_cover）
    final initialTemplate = candidate.extras['coverTemplate'];
    if (initialTemplate != null && initialTemplate.isNotEmpty) {
      final img = await _downloadFromTemplate(initialTemplate, preferredSize);
      if (img != null) return img;
    } else if (candidate.coverUrl != null && candidate.coverUrl!.isNotEmpty) {
      final img = await _downloadImage(candidate.coverUrl!);
      if (img != null) return img;
    }

    // 2. 兜底：通过 getSongInfo.php 拉取 album_img / trans_param.union_cover（避免使用歌手头像 imgUrl）
    final hash = candidate.extras['hash'] ?? candidate.platformTrackId;
    var albumId = candidate.extras['albumId'] ?? '';

    if (hash.isNotEmpty) {
      final songInfo = await _fetchSongInfo(hash);
      if (songInfo != null) {
        final transParam = songInfo['trans_param'] as Map<String, dynamic>?;
        final template = _pickFirstNonEmpty([
          songInfo['album_img'] as String?,
          transParam?['union_cover'] as String?,
        ]);
        if (template != null) {
          final img = await _downloadFromTemplate(template, preferredSize);
          if (img != null) return img;
        }
        final fetchedAlbumId = (songInfo['albumid']?.toString() ?? '').trim();
        if (albumId.isEmpty &&
            fetchedAlbumId.isNotEmpty &&
            fetchedAlbumId != '0') {
          albumId = fetchedAlbumId;
        }
      }
    }

    // 3. 兜底：通过专辑详情接口拉取 data.imgurl
    if (albumId.isNotEmpty && albumId != '0') {
      final albumTemplate = await _fetchAlbumCoverTemplate(albumId);
      if (albumTemplate != null) {
        return _downloadFromTemplate(albumTemplate, preferredSize);
      }
    }

    return null;
  }

  Future<Map<String, dynamic>?> _fetchSongInfo(String hash) async {
    try {
      final uri = Uri.parse('https://m.kugou.com/app/i/getSongInfo.php')
          .replace(queryParameters: {'cmd': 'playInfo', 'hash': hash});
      final response = await http
          .get(uri, headers: _browserHeaders)
          .timeout(_timeout);
      if (response.statusCode != 200) return null;
      return jsonDecode(utf8.decode(response.bodyBytes))
          as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _fetchAlbumCoverTemplate(String albumId) async {
    try {
      final uri = Uri.parse('http://mobilecdn.kugou.com/api/v3/album/info')
          .replace(queryParameters: {'albumid': albumId});
      final response = await http
          .get(uri, headers: _browserHeaders)
          .timeout(_timeout);
      if (response.statusCode != 200) return null;
      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      if (data['status'] != 1) return null;
      final imgUrl =
          ((data['data'] as Map<String, dynamic>?)?['imgurl'] as String?)
              ?.trim();
      return (imgUrl != null && imgUrl.isNotEmpty) ? imgUrl : null;
    } catch (_) {
      return null;
    }
  }

  Future<CoverImageData?> _downloadFromTemplate(
    String template,
    int preferredSize,
  ) async {
    final urls = <String>[
      if (preferredSize <= 0 || preferredSize > 480)
        _resolveOriginalTemplate(template),
      if (preferredSize > 0) _resolveCoverTemplate(template, preferredSize),
      if (preferredSize != 480) _resolveCoverTemplate(template, 480),
      _resolveOriginalTemplate(template),
    ];

    for (final url in urls.toSet()) {
      final img = await _downloadImage(url);
      if (img != null) return img;
    }
    return null;
  }

  Future<CoverImageData?> _downloadImage(String url) async {
    try {
      final response = await http
          .get(Uri.parse(url), headers: _browserHeaders)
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
    final hash = candidate.extras['hash'] ?? candidate.platformTrackId;
    if (hash.isEmpty) return null;

    try {
      final lyricCand = await _searchLyricCandidate(
        hash,
        albumId: candidate.extras['albumId'] ?? '0',
        albumAudioId: candidate.extras['albumAudioId'] ?? '',
      );
      if (lyricCand == null) return null;

      final encrypted = await _downloadLyric(
        lyricCand['id']!,
        lyricCand['accesskey']!,
      );
      if (encrypted == null) return null;

      final decrypted = KrcDecryptor.decrypt(encrypted);
      if (decrypted == null) return null;

      final parsed = _krcParser.parse(decrypted);
      if (parsed.lines.isEmpty) return null;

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
        hasTranslation: parsed.translationLines.isNotEmpty,
        hasRomaji: parsed.romajiLines.isNotEmpty,
      );
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, String>?> _searchLyricCandidate(
    String songHash, {
    String albumId = '0',
    String albumAudioId = '',
  }) async {
    final mid = _md5Hash(DateTime.now().millisecondsSinceEpoch.toString());
    final clientTime = (DateTime.now().millisecondsSinceEpoch ~/ 1000)
        .toString();

    final params = <String, String>{
      'clienttime': clientTime,
      'mid': mid,
      'clientver': _clientVer,
      'dfid': '-',
      'appid': '3116',
      'keyword': '%20',
      'bitrate': '0',
      'album_id': albumId.isEmpty ? '0' : albumId,
      'hash': songHash,
      'album_audio_id': albumAudioId,
    };
    params['signature'] = _generateSignature(params);

    final uri = Uri.parse('https://krcs.kugou.com/search')
        .replace(queryParameters: params);

    final response = await http
        .get(
          uri,
          headers: const {
            'User-Agent': 'Android14-1070-$_clientVer-201-0-Lyric-wifi',
          },
        )
        .timeout(_timeout);

    if (response.statusCode != 200) return null;
    final data =
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    final candidates = data['candidates'] as List<dynamic>? ?? const [];
    if (candidates.isEmpty || candidates.first is! Map<String, dynamic>) {
      return null;
    }

    final first = candidates.first as Map<String, dynamic>;
    final id = first['id']?.toString();
    final accesskey = first['accesskey']?.toString();
    if (id == null || accesskey == null) return null;
    return {'id': id, 'accesskey': accesskey};
  }

  Future<String?> _downloadLyric(String lyricId, String accessKey) async {
    final uri = Uri.parse('http://lyrics.kugou.com/download').replace(
      queryParameters: {
        'id': lyricId,
        'accesskey': accessKey,
        'fmt': 'krc',
        'charset': 'utf8',
        'client': 'mobi',
        'ver': '1',
      },
    );

    final response = await http
        .get(
          uri,
          headers: const {
            'User-Agent': 'Android14-1070-$_clientVer-201-0-Lyric-wifi',
          },
        )
        .timeout(_timeout);
    if (response.statusCode != 200) return null;
    final data =
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    return data['content'] as String?;
  }

  static String _resolveCoverTemplate(String template, int size) {
    final https = template.startsWith('http://')
        ? 'https://${template.substring(7)}'
        : template;
    return https.replaceAll('{size}', '$size');
  }

  static String _resolveOriginalTemplate(String template) {
    final https = template.startsWith('http://')
        ? 'https://${template.substring(7)}'
        : template;
    return https.replaceAll('/{size}', '').replaceAll('{size}', '0');
  }

  static String? _pickFirstNonEmpty(List<String?> items) {
    for (final item in items) {
      final trimmed = item?.trim();
      if (trimmed != null && trimmed.isNotEmpty) return trimmed;
    }
    return null;
  }

  static int? _parseYear(String? dateStr) {
    if (dateStr == null || dateStr.length < 4) return null;
    final y = int.tryParse(dateStr.substring(0, 4));
    return (y != null && y >= 1900 && y <= 2100) ? y : null;
  }
}
