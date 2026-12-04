import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../../lyrics/decryptor/qrc_decryptor.dart';
import '../../lyrics/lyric_info_filter.dart';
import '../../lyrics/lyric_serializer.dart';
import '../../lyrics/parser/parsed_models.dart';
import '../../lyrics/parser/qrc_parser.dart';
import '../../models/metadata_candidate.dart';
import 'music_metadata_provider.dart';

/// QQ 音乐元数据提供者
class QQMusicMetadataProvider implements MusicMetadataProvider {
  static const _musicuUrl = 'https://u.y.qq.com/cgi-bin/musicu.fcg';
  static const _legacySearchUrl =
      'https://c.y.qq.com/soso/fcgi-bin/client_search_cp';
  static const _timeout = Duration(seconds: 10);

  static const _browserHeaders = {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36',
    'Referer': 'https://y.qq.com/',
  };

  final QrcParser _qrcParser = QrcParser();
  late Map<String, dynamic> _comm;
  bool _inited = false;

  QQMusicMetadataProvider() {
    final romSuffix = ['5', '4', '2'][Random().nextInt(3)];
    _comm = {
      'ct': 11,
      'cv': '1003006',
      'v': '1003006',
      'os_ver': '15',
      'phonetype': '24122RKC7C',
      'rom':
          'Redmi/miro/miro:15/AE3A.240806.005/OS2.0.10$romSuffix.0.VOMCNXM:user/release-keys',
      'tmeAppID': 'qqmusiclight',
      'nettype': 'NETWORK_WIFI',
      'udid': '0',
    };
  }

  @override
  MusicPlatform get platform => MusicPlatform.qqMusic;

  Future<void> _ensureSession() async {
    if (_inited) return;
    final data = await _requestMusicu(
      'GetSession',
      'music.getSession.session',
      {'caller': 0, 'uid': '0', 'vkey': 0},
    );
    final session = data['session'] as Map<String, dynamic>?;
    if (session != null) {
      _comm['uid'] = session['uid'];
      _comm['sid'] = session['sid'];
      _comm['userip'] = session['userip'];
      _inited = true;
    }
  }

  Future<Map<String, dynamic>> _requestMusicu(
    String method,
    String module,
    Map<String, dynamic> param, {
    bool useSessionComm = true,
  }) async {
    if (useSessionComm && !_inited && method != 'GetSession') {
      await _ensureSession();
    }

    final comm = useSessionComm
        ? _comm
        : const {'ct': 19, 'cv': 1859, 'uin': '0'};

    final body = jsonEncode({
      'comm': comm,
      'request': {'method': method, 'module': module, 'param': param},
    });

    final response = await http
        .post(
          Uri.parse(_musicuUrl),
          headers: useSessionComm
              ? const {
                  'cookie': 'tmeLoginType=-1;',
                  'content-type': 'application/json',
                  'accept-encoding': 'gzip',
                  'user-agent': 'okhttp/3.14.9',
                }
              : const {
                  'Content-Type': 'application/json; charset=utf-8',
                  'Referer': 'https://y.qq.com/',
                  'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36',
                },
          body: body,
        )
        .timeout(_timeout);

    if (response.statusCode != 200) {
      throw Exception('QQ Music HTTP ${response.statusCode}');
    }

    final data =
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    if (data['code'] != 0) {
      throw Exception('QQ Music API error: ${data['code']}');
    }

    final requestData = data['request'] as Map<String, dynamic>;
    if (requestData['code'] != 0) {
      throw Exception('QQ Music request error: ${requestData['code']}');
    }

    return requestData['data'] as Map<String, dynamic>? ?? const {};
  }

  @override
  Future<List<MetadataCandidate>> searchTracks(
    MetadataSearchQuery query,
  ) async {
    final keyword = query.rawKeyword.trim();
    if (keyword.isEmpty) return const [];

    var songs = await _searchViaLegacy(keyword);
    if (songs.isEmpty) {
      songs = await _searchViaMusicu(keyword);
    }

    if (songs.isEmpty &&
        query.origin == SearchQueryOrigin.embeddedTags &&
        query.title != null &&
        query.title!.trim().isNotEmpty &&
        query.title!.trim() != keyword) {
      final titleOnly = query.title!.trim();
      songs = await _searchViaLegacy(titleOnly);
      if (songs.isEmpty) {
        songs = await _searchViaMusicu(titleOnly);
      }
    }

    return songs
        .map(_parseSongCandidate)
        .whereType<MetadataCandidate>()
        .toList();
  }

  Future<List<Map<String, dynamic>>> _searchViaMusicu(String keyword) async {
    try {
      final data = await _requestMusicu(
        'DoSearchForQQMusicDesktop',
        'music.search.SearchCgiService',
        {
          'query': keyword,
          'page_num': 1,
          'num_per_page': 15,
          'search_type': 0,
          'grp': 1,
        },
      );
      final songs =
          ((data['body'] as Map<String, dynamic>?)?['song']
                  as Map<String, dynamic>?)?['list']
              as List<dynamic>? ??
          const [];
      return songs.whereType<Map<String, dynamic>>().toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<Map<String, dynamic>>> _searchViaLegacy(String keyword) async {
    try {
      final uri = Uri.parse(_legacySearchUrl).replace(
        queryParameters: {
          'w': keyword,
          'p': '1',
          'n': '15',
          'format': 'json',
          'cr': '1',
          'new_json': '1',
        },
      );
      final response = await http
          .get(uri, headers: _browserHeaders)
          .timeout(_timeout);
      if (response.statusCode != 200) return const [];

      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      if (data['code'] != 0) return const [];

      final songs =
          ((data['data'] as Map<String, dynamic>?)?['song']
                  as Map<String, dynamic>?)?['list']
              as List<dynamic>? ??
          const [];
      return songs.whereType<Map<String, dynamic>>().toList();
    } catch (_) {
      return const [];
    }
  }

  MetadataCandidate? _parseSongCandidate(Map<String, dynamic> song) {
    final id = (song['id'] as num?)?.toInt();
    final mid = (song['mid'] as String?)?.trim() ?? '';
    final rawTitle =
        ((song['title'] as String?) ?? (song['name'] as String?) ?? '').trim();
    if (id == null || rawTitle.isEmpty) return null;

    final subtitle = (song['subtitle'] as String?)?.trim() ?? '';
    final fullTitle = subtitle.isNotEmpty && !rawTitle.contains(subtitle)
        ? '$rawTitle ($subtitle)'
        : rawTitle;

    final singers = song['singer'] as List<dynamic>? ?? const [];
    final artists = singers
        .whereType<Map<String, dynamic>>()
        .map((s) => (s['name'] as String?)?.trim() ?? '')
        .where((n) => n.isNotEmpty)
        .toList();

    final albumMap = song['album'] as Map<String, dynamic>?;
    final albumName =
        ((albumMap?['name'] as String?) ?? (albumMap?['title'] as String?))
            ?.trim();
    final albumMid = (albumMap?['mid'] as String?)?.trim() ?? '';
    final albumPmid = (albumMap?['pmid'] as String?)?.trim() ?? '';

    final vsList = song['vs'] as List<dynamic>? ?? const [];
    String vs1 = '';
    if (vsList.length > 1 && vsList[1] is String) {
      vs1 = (vsList[1] as String).split(',').first.trim();
    }

    final intervalSec = (song['interval'] as num?)?.toInt() ?? 0;
    final trackNumber = (song['index_album'] as num?)?.toInt();
    final indexCd = (song['index_cd'] as num?)?.toInt();
    final discNumber = (indexCd != null && indexCd >= 0) ? indexCd + 1 : null;
    final year = _parseYear((song['time_public'] as String?)?.trim());

    final primaryCoverUrl = _buildInitialCoverUrl(
      albumPmid: albumPmid,
      albumMid: albumMid,
      vs1: vs1,
      size: 800,
    );

    return MetadataCandidate(
      platform: MusicPlatform.qqMusic,
      platformTrackId: id.toString(),
      title: fullTitle,
      artists: artists,
      album: (albumName != null && albumName.isNotEmpty) ? albumName : null,
      year: year,
      trackNumber: (trackNumber != null && trackNumber > 0)
          ? trackNumber
          : null,
      discNumber: discNumber,
      durationMs: intervalSec > 0 ? intervalSec * 1000 : null,
      coverUrl: primaryCoverUrl,
      extras: {
        if (mid.isNotEmpty) 'mid': mid,
        if (albumMid.isNotEmpty) 'albumMid': albumMid,
        if (albumPmid.isNotEmpty) 'albumPmid': albumPmid,
        if (vs1.isNotEmpty) 'vs1': vs1,
        'interval': '$intervalSec',
      },
    );
  }

  @override
  Future<CoverImageData?> fetchCover(
    MetadataCandidate candidate, {
    int preferredSize = 800,
  }) async {
    var albumPmid = candidate.extras['albumPmid'] ?? '';
    var albumMid = candidate.extras['albumMid'] ?? '';
    var vs1 = candidate.extras['vs1'] ?? '';

    // 1. 按 pmid -> albumMid -> vs[1] 优先链路拉取 800x800（含分辨率降级）
    final direct = await _tryFetchCoverChain(
      albumPmid: albumPmid,
      albumMid: albumMid,
      vs1: vs1,
      preferredSize: preferredSize,
    );
    if (direct != null) return direct;

    // 2. 缺失封面标识或 404 时，通过歌曲详情接口补充 pmid / mid / vs[1]
    final songDetail = await _fetchSongDetail(
      songMid: candidate.extras['mid'],
      songId: int.tryParse(candidate.platformTrackId),
    );
    if (songDetail != null) {
      final albumMap = songDetail['album'] as Map<String, dynamic>?;
      albumPmid = (albumMap?['pmid'] as String?)?.trim() ?? albumPmid;
      albumMid = (albumMap?['mid'] as String?)?.trim() ?? albumMid;
      final vsList = songDetail['vs'] as List<dynamic>? ?? const [];
      if (vsList.length > 1 && vsList[1] is String) {
        final v = (vsList[1] as String).split(',').first.trim();
        if (v.isNotEmpty) vs1 = v;
      }

      final fromSong = await _tryFetchCoverChain(
        albumPmid: albumPmid,
        albumMid: albumMid,
        vs1: vs1,
        preferredSize: preferredSize,
      );
      if (fromSong != null) return fromSong;
    }

    // 3. 若有 albumMid，再查专辑详情接口获取权威 basicInfo.pmid
    if (_isValidMid(albumMid)) {
      final authoritativePmid = await _fetchAlbumPmid(albumMid);
      if (authoritativePmid != null && authoritativePmid.isNotEmpty) {
        return _tryFetchAlbumPic(authoritativePmid, preferredSize);
      }
    }

    return null;
  }

  Future<CoverImageData?> _tryFetchCoverChain({
    required String albumPmid,
    required String albumMid,
    required String vs1,
    required int preferredSize,
  }) async {
    if (_isValidMid(albumPmid)) {
      final img = await _tryFetchAlbumPic(albumPmid, preferredSize);
      if (img != null) return img;
    }

    if (_isValidMid(albumMid) && albumMid != albumPmid) {
      final img = await _tryFetchAlbumPic(albumMid, preferredSize);
      if (img != null) return img;
    }

    if (vs1.isNotEmpty) {
      final urls = [
        if (preferredSize <= 0 || preferredSize > 800)
          'https://y.gtimg.cn/music/photo_new/T062M000$vs1.jpg',
        if (preferredSize > 0)
          'https://y.gtimg.cn/music/photo_new/T062R${_qqCdnSize(preferredSize)}x${_qqCdnSize(preferredSize)}M000$vs1.jpg',
        'https://y.gtimg.cn/music/photo_new/T062M000$vs1.jpg',
      ];
      for (final url in urls.toSet()) {
        final img = await _downloadImage(url);
        if (img != null) return img;
      }
    }

    return null;
  }

  static int _qqCdnSize(int preferredSize) {
    if (preferredSize <= 300) return 300;
    if (preferredSize <= 500) return 500;
    return 800;
  }

  Future<CoverImageData?> _tryFetchAlbumPic(
    String picId,
    int preferredSize,
  ) async {
    final cdnSize = _qqCdnSize(preferredSize > 0 ? preferredSize : 800);
    final urls = [
      // 不限制分辨率或目标 > 800 时优先尝试原图，由 Rust 按需精确缩放
      if (preferredSize <= 0 || preferredSize > 800)
        'https://y.gtimg.cn/music/photo_new/T002M000$picId.jpg',
      'https://y.gtimg.cn/music/photo_new/T002R${cdnSize}x${cdnSize}M000$picId.jpg',
      if (cdnSize != 500)
        'https://y.gtimg.cn/music/photo_new/T002R500x500M000$picId.jpg',
      if (cdnSize != 300)
        'https://y.gtimg.cn/music/photo_new/T002R300x300M000$picId.jpg',
      'https://y.gtimg.cn/music/photo_new/T002M000$picId.jpg',
    ];
    for (final url in urls.toSet()) {
      final img = await _downloadImage(url);
      if (img != null) return img;
    }
    return null;
  }

  Future<Map<String, dynamic>?> _fetchSongDetail({
    String? songMid,
    int? songId,
  }) async {
    final param = <String, dynamic>{'song_type': 0};
    if (songMid != null && songMid.isNotEmpty) {
      param['song_mid'] = songMid;
    } else if (songId != null && songId > 0) {
      param['song_id'] = songId;
    } else {
      return null;
    }

    try {
      final data = await _requestMusicu(
        'get_song_detail_yqq',
        'music.pf_song_detail_svr',
        param,
        useSessionComm: false,
      );
      return data['track_info'] as Map<String, dynamic>?;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _fetchAlbumPmid(String albumMid) async {
    try {
      final data = await _requestMusicu(
        'GetAlbumDetail',
        'music.musichallAlbum.AlbumInfoServer',
        {'albumMid': albumMid},
        useSessionComm: false,
      );
      final basicInfo = data['basicInfo'] as Map<String, dynamic>?;
      return (basicInfo?['pmid'] as String?)?.trim();
    } catch (_) {
      return null;
    }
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
    final songId = int.tryParse(candidate.platformTrackId);
    if (songId == null || songId <= 0) return null;

    try {
      await _ensureSession();
      final durationSec =
          int.tryParse(candidate.extras['interval'] ?? '') ??
          ((candidate.durationMs ?? 0) ~/ 1000);

      final param = {
        'albumName': base64Encode(utf8.encode(candidate.album ?? '')),
        'crypt': 1,
        'ct': 19,
        'cv': 2111,
        'interval': durationSec,
        'lrc_t': 0,
        'qrc': 1,
        'qrc_t': 0,
        'roma': 1,
        'roma_t': 0,
        'singerName': base64Encode(utf8.encode(candidate.artists.join(', '))),
        'songID': songId,
        'songName': base64Encode(utf8.encode(candidate.title)),
        'trans': 1,
        'trans_t': 0,
        'type': 0,
      };

      final data = await _requestMusicu(
        'GetPlayLyricInfo',
        'music.musichallSong.PlayLyricInfo',
        param,
      );

      final origLrc = data['lyric'] as String? ?? '';
      final transLrc = data['trans'] as String? ?? '';
      final romaLrc = data['roma'] as String? ?? '';

      final qrcT = (data['qrc_t'] as num?)?.toInt() ?? 0;
      final lrcT = (data['lrc_t'] as num?)?.toInt() ?? 0;
      final origT = qrcT != 0 ? qrcT : lrcT;
      final transT = (data['trans_t'] as num?)?.toInt() ?? 0;
      final romaT = (data['roma_t'] as num?)?.toInt() ?? 0;

      final origDecrypted = (origLrc.isNotEmpty && origT != 0)
          ? QrcDecryptor.decrypt(origLrc)
          : null;
      if (origDecrypted == null) return null;

      final transDecrypted = (transLrc.isNotEmpty && transT != 0)
          ? QrcDecryptor.decrypt(transLrc)
          : null;
      final romaDecrypted = (romaLrc.isNotEmpty && romaT != 0)
          ? QrcDecryptor.decrypt(romaLrc)
          : null;

      final origParsed = _qrcParser.parse(origDecrypted);
      if (origParsed.lines.isEmpty) return null;

      final translationLines = transDecrypted != null
          ? _qrcParser.parse(transDecrypted).lines
          : const <ParsedLine>[];
      final romajiLines = romaDecrypted != null
          ? _qrcParser.parse(romaDecrypted).lines
          : const <ParsedLine>[];

      final parsed = ParsedLyrics(
        tags: origParsed.tags,
        lines: origParsed.lines,
        translationLines: translationLines,
        romajiLines: romajiLines,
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
        hasTranslation: translationLines.isNotEmpty,
        hasRomaji: romajiLines.isNotEmpty,
      );
    } catch (_) {
      return null;
    }
  }

  static bool _isValidMid(String mid) {
    if (mid.isEmpty) return false;
    return !RegExp(r'^0+$').hasMatch(mid);
  }

  static String? _buildInitialCoverUrl({
    required String albumPmid,
    required String albumMid,
    required String vs1,
    required int size,
  }) {
    if (_isValidMid(albumPmid)) {
      return 'https://y.gtimg.cn/music/photo_new/T002R${size}x${size}M000$albumPmid.jpg';
    }
    if (_isValidMid(albumMid)) {
      return 'https://y.gtimg.cn/music/photo_new/T002R${size}x${size}M000$albumMid.jpg';
    }
    if (vs1.isNotEmpty) {
      return 'https://y.gtimg.cn/music/photo_new/T062R${size}x${size}M000$vs1.jpg';
    }
    return null;
  }

  static int? _parseYear(String? dateStr) {
    if (dateStr == null || dateStr.length < 4) return null;
    final y = int.tryParse(dateStr.substring(0, 4));
    return (y != null && y >= 1900 && y <= 2100) ? y : null;
  }
}
