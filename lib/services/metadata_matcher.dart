import 'dart:math' as math;

import '../models/metadata_candidate.dart';
import 'filename_parser.dart';

enum _FieldMatchLevel { perfect, veryHigh, high, medium, low, noMatch }

/// 多维度候选曲目置信度打分器
///
/// 综合标题相似度、歌手集合匹配（含中英文别名与空格归一化）、专辑名称、时长误差、
/// 衍生版本差异强降权以及平台版权权重微调（如搜索含周杰伦时大幅降低网易云权重）。
class MetadataMatcher {
  MetadataMatcher._();

  static const double _fullScore = 25.2;

  /// 高置信度阈值：达到或超过该分值时，批量一键补全直接落盘
  static const double highConfidenceThreshold = 0.72;

  /// 最低候选保留阈值：低于该分值直接过滤为无关结果
  static const double minCandidateConfidence = 0.30;

  /// 当搜索请求包含周杰伦时，网易云因无版权多为翻唱/野鸡上传，施加大幅降权倍率
  static const double _jayChouNeteaseWeight = 0.35;

  static final RegExp _multiSpaceRegExp = RegExp(r'\s{2,}');
  static final RegExp _artistNoiseRegExp = RegExp(r'[\s\.·•\-_()（）\[\]【】]+');

  /// 检测搜索请求是否涉及周杰伦（包含标题、艺术家、文件名关键词）
  static bool isJayChouQuery(MetadataSearchQuery query) {
    bool hit(String? text) {
      if (text == null || text.isEmpty) return false;
      final lower = text.toLowerCase();
      return lower.contains('周杰伦') ||
          lower.contains('周杰倫') ||
          lower.contains('jay chou');
    }

    if (hit(query.rawKeyword) || hit(query.title)) return true;
    for (final a in query.artists) {
      if (hit(a)) return true;
    }
    final split = query.filenameSplitParts;
    if (split != null && (hit(split.$1) || hit(split.$2))) return true;
    return false;
  }

  static double score(MetadataSearchQuery query, MetadataCandidate candidate) {
    double baseScore;

    if (query.hasStructuredFields) {
      baseScore = _evaluateSingle(
        targetTitle: query.title ?? '',
        targetArtists: query.artists,
        targetAlbum: query.album,
        targetDurationMs: query.durationMs,
        candidate: candidate,
      );
    } else {
      final split = query.filenameSplitParts;
      if (split != null) {
        final (left, right) = split;
        // 含 "A - B" 分隔时严格走双方向（歌手-歌名 / 歌名-歌手），避免忽略歌手让标题带 "原唱 XXX" 的翻唱拿高分
        final artistTitleScore = _evaluateSingle(
          targetTitle: right,
          targetArtists: FilenameParser.splitArtists(
            left,
            splitAmpersand: query.splitArtistByAmpersand,
          ),
          targetAlbum: query.album,
          targetDurationMs: query.durationMs,
          candidate: candidate,
        );
        final titleArtistScore = _evaluateSingle(
          targetTitle: left,
          targetArtists: FilenameParser.splitArtists(
            right,
            splitAmpersand: query.splitArtistByAmpersand,
          ),
          targetAlbum: query.album,
          targetDurationMs: query.durationMs,
          candidate: candidate,
        );
        // 仅作极端兜底（例如歌名本身带 " - " 且文件名无歌手），封顶 0.65 防止压过正确歌手匹配
        final wholeFallback = _evaluateFilenameWhole(query, candidate) * 0.65;

        baseScore = math.max(
          math.max(artistTitleScore, titleArtistScore),
          wholeFallback,
        );
      } else {
        final directTitleScore = _evaluateSingle(
          targetTitle: query.rawKeyword,
          targetArtists: const [],
          targetAlbum: query.album,
          targetDurationMs: query.durationMs,
          candidate: candidate,
        );
        final wholeScore = _evaluateFilenameWhole(query, candidate);
        baseScore = math.max(directTitleScore, wholeScore);
      }
    }

    // 平台版权权重修正：搜索请求包含周杰伦时，大幅降低网易云权重
    if (candidate.platform == MusicPlatform.netease && isJayChouQuery(query)) {
      baseScore *= _jayChouNeteaseWeight;
    }

    return baseScore.clamp(0.0, 1.0);
  }

  /// 对所有平台候选统一打分并按置信度降序排列
  static List<MetadataCandidate> rank(
    MetadataSearchQuery query,
    Iterable<MetadataCandidate> candidates, {
    double minConfidence = minCandidateConfidence,
  }) {
    final ranked = <MetadataCandidate>[];
    for (final candidate in candidates) {
      final confidence = score(query, candidate);
      if (confidence >= minConfidence) {
        ranked.add(candidate.withConfidence(confidence));
      }
    }
    ranked.sort((a, b) => b.confidence.compareTo(a.confidence));
    return ranked;
  }

  static double _evaluateFilenameWhole(
    MetadataSearchQuery query,
    MetadataCandidate candidate,
  ) {
    final normFile = _normalizeName(query.rawKeyword);
    if (normFile.isEmpty) return 0.0;

    final artistJoined = candidate.artists.join(' ');
    final combo1 = _normalizeName('$artistJoined ${candidate.title}');
    final combo2 = _normalizeName('${candidate.title} $artistJoined');
    final sim = math.max(
      _computeTextSimilarity(normFile, combo1),
      _computeTextSimilarity(normFile, combo2),
    );

    final durationMatch = _compareDuration(
      query.durationMs,
      candidate.durationMs,
    );
    final double textScore = (sim / 100.0).clamp(0.0, 1.0);
    if (durationMatch == null) {
      return (textScore * 0.90).clamp(0.0, 1.0);
    }
    final durScore = _fieldScore(durationMatch) / 7.0;
    return (textScore * 0.65 + durScore * 0.35).clamp(0.0, 1.0);
  }

  static double _evaluateSingle({
    required String targetTitle,
    required List<String> targetArtists,
    required String? targetAlbum,
    required int? targetDurationMs,
    required MetadataCandidate candidate,
  }) {
    final titleMatch = _compareName(targetTitle, candidate.title);
    final artistMatch = _compareArtist(targetArtists, candidate.artists);
    final albumMatch = _compareName(targetAlbum, candidate.album);
    final durationMatch = _compareDuration(
      targetDurationMs,
      candidate.durationMs,
    );

    double rawScore = 0;
    double availableScore = 0;

    if (titleMatch != null) {
      rawScore += _fieldScore(titleMatch);
      availableScore += 7.0;
    }
    if (artistMatch != null) {
      rawScore += _fieldScore(artistMatch);
      availableScore += 7.0;
    } else if (targetArtists.isNotEmpty) {
      availableScore += 7.0;
    }
    if (albumMatch != null) {
      rawScore += _fieldScore(albumMatch) * 0.4;
      availableScore += 0.4 * 7.0;
    }
    if (durationMatch != null) {
      rawScore += _fieldScore(durationMatch);
      availableScore += 7.0;
    }

    if (availableScore <= 0) return 0.0;

    double totalScore = rawScore * (_fullScore / availableScore);
    totalScore += _versionTagDifferentialAdjustment(
      targetTitle,
      candidate.title,
    );

    // 当明确指定了歌手且完全不匹配时，额外惩罚防止靠标题+时长误杀原唱
    if (targetArtists.isNotEmpty && artistMatch == _FieldMatchLevel.noMatch) {
      totalScore -= 5.0;
    }

    return (totalScore / _fullScore).clamp(0.0, 1.0);
  }

  static _FieldMatchLevel? _compareName(String? name1, String? name2) {
    if (name1 == null ||
        name1.trim().isEmpty ||
        name2 == null ||
        name2.trim().isEmpty) {
      return null;
    }

    var n1 = _normalizeName(name1);
    var n2 = _normalizeName(name2);

    if (n1 == n2) return _FieldMatchLevel.perfect;

    n1 = n1.replaceAll('acoustic version', 'acoustic');
    n2 = n2.replaceAll('acoustic version', 'acoustic');

    if ('${n1.replaceAll(' - ', ' (').trim()})'.replaceAll(' ', '') ==
        '${n2.replaceAll(' - ', ' (').trim()})'.replaceAll(' ', '')) {
      return _FieldMatchLevel.veryHigh;
    }

    for (final tag in const [
      'deluxe',
      'explicit',
      'special edition',
      'bonus track',
      'feat',
      'with',
    ]) {
      if (_specialCompare(n1, n2, tag)) return _FieldMatchLevel.veryHigh;
    }

    if (_bracketsCompare(n1, n2)) return _FieldMatchLevel.medium;

    if (n1.length == n2.length && n1.isNotEmpty) {
      int count = 0;
      for (int i = 0; i < n1.length; i++) {
        if (n1[i] == n2[i]) count++;
      }
      final ratio = count / n1.length;
      if ((ratio >= 0.8 && n1.length >= 4) ||
          (ratio >= 0.5 && n1.length >= 2 && n1.length <= 3)) {
        return _FieldMatchLevel.high;
      }
    }

    final similarity = _computeTextSimilarity(n1, n2);
    if (similarity > 90) return _FieldMatchLevel.veryHigh;
    if (similarity > 80) return _FieldMatchLevel.high;
    if (similarity > 68) return _FieldMatchLevel.medium;
    if (similarity > 55) return _FieldMatchLevel.low;

    return _FieldMatchLevel.noMatch;
  }

  static String _normalizeName(String name) {
    return name
        .toLowerCase()
        .trim()
        .replaceAll('’', "'")
        .replaceAll('，', ',')
        .replaceAll('（', '(')
        .replaceAll('）', ')')
        .replaceAll('[', '(')
        .replaceAll(']', ')')
        .replaceAll(_multiSpaceRegExp, ' ')
        .replaceAll(' (', '(')
        .replaceAll('( ', '(')
        .replaceAll(' )', ')');
  }

  static String _normalizeArtistToken(String artist) {
    return artist.toLowerCase().trim().replaceAll(_artistNoiseRegExp, '');
  }

  /// 判断两个歌手名是否指向同一人（兼容 G.E.M. 邓紫棋 / 邓紫棋、Lara梁心颐 / 梁心颐、蒋雪儿Snow.J / 蒋雪儿）
  static bool _isArtistNameMatch(String a, String b) {
    if (a == b) return true;
    final na = _normalizeArtistToken(a);
    final nb = _normalizeArtistToken(b);
    if (na.isEmpty || nb.isEmpty) return false;
    if (na == nb) return true;
    final shorter = na.length <= nb.length ? na : nb;
    final longer = na.length <= nb.length ? nb : na;
    return shorter.length >= 2 && longer.contains(shorter);
  }

  static bool _specialCompare(String str1, String str2, String special) {
    final token = '($special';
    final idx1 = str1.indexOf(token);
    final idx2 = str2.indexOf(token);
    if (idx1 >= 0 && idx2 < 0 && str1.substring(0, idx1).trim() == str2) {
      return true;
    }
    if (idx2 >= 0 && idx1 < 0 && str2.substring(0, idx2).trim() == str1) {
      return true;
    }
    return false;
  }

  static bool _bracketsCompare(String str1, String str2) {
    final idx1 = str1.indexOf('(');
    final idx2 = str2.indexOf('(');
    if (idx1 >= 0 && idx2 < 0 && str1.substring(0, idx1).trim() == str2) {
      return true;
    }
    if (idx2 >= 0 && idx1 < 0 && str2.substring(0, idx2).trim() == str1) {
      return true;
    }
    return false;
  }

  static double _computeTextSimilarity(String textX, String textY) {
    final lenX = textX.length;
    final lenY = textY.length;
    if (lenX == 0 || lenY == 0) return 0;

    var prev = List<int>.filled(lenY + 1, 0);
    var curr = List<int>.filled(lenY + 1, 0);

    for (int x = 0; x < lenX; x++) {
      final cx = textX.codeUnitAt(x);
      for (int y = 0; y < lenY; y++) {
        if (cx == textY.codeUnitAt(y)) {
          curr[y + 1] = prev[y] + 1;
        } else {
          curr[y + 1] = math.max(prev[y + 1], curr[y]);
        }
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }

    return (prev[lenY] / math.max(lenX, lenY)) * 100.0;
  }

  static _FieldMatchLevel? _compareArtist(
    List<String> artist1,
    List<String> artist2,
  ) {
    final list1 = artist1
        .map((a) => a.trim().toLowerCase())
        .where((a) => a.isNotEmpty)
        .toList();
    final list2 = artist2
        .map((a) => a.trim().toLowerCase())
        .where((a) => a.isNotEmpty)
        .toList();

    if (list1.isEmpty || list2.isEmpty) return null;

    int exactCount = 0;
    int fuzzyCount = 0;
    final matchedTargetIndices = <int>{};

    for (final art2 in list2) {
      var foundExact = false;
      for (var i = 0; i < list1.length; i++) {
        if (matchedTargetIndices.contains(i)) continue;
        if (list1[i] == art2 ||
            _normalizeArtistToken(list1[i]) == _normalizeArtistToken(art2)) {
          matchedTargetIndices.add(i);
          exactCount++;
          fuzzyCount++;
          foundExact = true;
          break;
        }
      }
      if (foundExact) continue;

      for (var i = 0; i < list1.length; i++) {
        if (matchedTargetIndices.contains(i)) continue;
        if (_isArtistNameMatch(list1[i], art2)) {
          matchedTargetIndices.add(i);
          fuzzyCount++;
          break;
        }
      }
    }

    if (exactCount == list1.length && list1.length == list2.length) {
      return _FieldMatchLevel.perfect;
    }
    if (fuzzyCount == list1.length && list1.length == list2.length) {
      return _FieldMatchLevel.veryHigh;
    }
    if ((fuzzyCount + 1 >= list1.length && list1.length >= 2) ||
        (list1.length > 6 && fuzzyCount / list1.length > 0.8)) {
      return _FieldMatchLevel.veryHigh;
    }
    if (fuzzyCount == 1 && list1.length == 1 && list2.length == 2) {
      return _FieldMatchLevel.high;
    }
    if (fuzzyCount == 1 && list1.length == 1 && list2.length >= 3) {
      return _FieldMatchLevel.medium;
    }
    if (fuzzyCount >= 2) return _FieldMatchLevel.low;

    return _FieldMatchLevel.noMatch;
  }

  static _FieldMatchLevel? _compareDuration(int? duration1, int? duration2) {
    if (duration1 == null ||
        duration2 == null ||
        duration1 <= 0 ||
        duration2 <= 0) {
      return null;
    }
    final diff = (duration1 - duration2).abs();
    if (diff == 0) return _FieldMatchLevel.perfect;
    if (diff < 300) return _FieldMatchLevel.veryHigh;
    if (diff < 700) return _FieldMatchLevel.high;
    if (diff < 1500) return _FieldMatchLevel.medium;
    if (diff < 3500) return _FieldMatchLevel.low;
    return _FieldMatchLevel.noMatch;
  }

  /// 对称式衍生版本差异惩罚：当候选带有翻唱/原唱/DJ/伴奏/Live 等标记而目标不带时强力降权
  static double _versionTagDifferentialAdjustment(
    String targetTitle,
    String candidateTitle,
  ) {
    final targetLower = targetTitle.toLowerCase();
    final candLower = candidateTitle.toLowerCase();
    double adjustment = 0;

    bool candidateOnlyHas(List<String> tags) {
      final candHit = tags.any(candLower.contains);
      if (!candHit) return false;
      return !tags.any(targetLower.contains);
    }

    if (candidateOnlyHas(const ['片段', '铃声', '高潮版', '试听'])) {
      adjustment -= 6.5;
    }
    if (candidateOnlyHas(const ['翻唱', '原唱', 'cover', '改编'])) {
      adjustment -= 6.0;
    }
    if (candidateOnlyHas(const [
      'sped up',
      'slowed',
      'remix',
      'dj版',
      'dj舞曲',
      'dj',
      '变速',
      '0.8x',
      '1.2x',
    ])) {
      adjustment -= 5.0;
    }
    if (candidateOnlyHas(const [
      '伴奏',
      'instrumental',
      '纯音乐',
      '钢琴版',
      '吉他版',
      '消音',
    ])) {
      adjustment -= 5.0;
    }
    if (candidateOnlyHas(const ['live', '现场', '演唱会', '音乐会'])) {
      adjustment -= 2.5;
    }

    return adjustment;
  }

  static double _fieldScore(_FieldMatchLevel level) {
    return switch (level) {
      _FieldMatchLevel.perfect => 7.0,
      _FieldMatchLevel.veryHigh => 6.0,
      _FieldMatchLevel.high => 5.0,
      _FieldMatchLevel.medium => 4.0,
      _FieldMatchLevel.low => 2.0,
      _FieldMatchLevel.noMatch => 0.0,
    };
  }
}
