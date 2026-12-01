import 'parser/parsed_models.dart';

/// 曲目基础信息，用于辅助判断歌词首行的「歌名 - 歌手」元信息行并避免误杀歌手对唱标记
class LyricTrackInfo {
  final String? title;
  final List<String> artists;

  const LyricTrackInfo({this.title, this.artists = const []});

  String? get artistText => artists.isEmpty ? null : artists.join(';');
}

/// 歌词头尾演职员/元信息/版权声明过滤器（移植自 myune_music_media/lib/lyrics/lyric_info_filter.dart）
class LyricInfoFilter {
  LyricInfoFilter._();

  static const int _maxLabelLength = 32;
  static const int _maxInstrumentalNoticeLength = 40;

  static final RegExp _chineseRegExp = RegExp(r'[\u4e00-\u9fff]');
  static final RegExp _punctuationAndSpaceRegExp = RegExp(
    r'''[\s，,。\.!！\?？:：;；~～\-—_·、\(\)（）【】\[\]《》<>“”"'`]+''',
  );

  /// 过滤 ParsedLyrics 中的开头/结尾元信息行与中段强版权声明
  static ParsedLyrics filter(
    ParsedLyrics parsed, {
    LyricTrackInfo? trackInfo,
  }) {
    final filteredLines = _filterLineList(parsed.lines, trackInfo: trackInfo);
    if (filteredLines.isEmpty) {
      return ParsedLyrics(tags: parsed.tags, lines: const []);
    }

    final filteredTrans = _filterLineList(
      parsed.translationLines,
      trackInfo: trackInfo,
    );
    final filteredRomaji = _filterLineList(
      parsed.romajiLines,
      trackInfo: trackInfo,
    );

    return ParsedLyrics(
      tags: parsed.tags,
      lines: filteredLines,
      translationLines: filteredTrans,
      romajiLines: filteredRomaji,
    );
  }

  static List<ParsedLine> _filterLineList(
    List<ParsedLine> lines, {
    LyricTrackInfo? trackInfo,
  }) {
    if (lines.isEmpty) return const [];

    final n = lines.length;
    final removed = <int>{};

    // 1. 头部元信息区扫描
    bool seenHeadingInfo = false;
    int consecutiveNonInfo = 0;
    for (var i = 0; i < n; i++) {
      final t = lines[i].text.trim();
      if (t.isEmpty) continue;

      final isFirst = i == 0;
      bool shouldRemove = false;

      if (isFirst &&
          trackInfo != null &&
          _looksLikeTitleAndArtistLine(t, trackInfo)) {
        shouldRemove = true;
      } else if (isInfoLine(t, trackInfo: trackInfo)) {
        shouldRemove = true;
      } else if (isFirst &&
          _looksLikeGenericTitleLine(t, trackInfo) &&
          _hasUpcomingInfo(lines, i, trackInfo)) {
        shouldRemove = true;
      } else if (seenHeadingInfo &&
          _looksLikeUnlistedMetadataLine(t, trackInfo) &&
          _hasUpcomingInfo(lines, i, trackInfo)) {
        shouldRemove = true;
      }

      if (shouldRemove) {
        removed.add(i);
        seenHeadingInfo = true;
        consecutiveNonInfo = 0;
      } else {
        consecutiveNonInfo++;
        final maxGap = seenHeadingInfo ? 3 : 2;
        if (consecutiveNonInfo >= maxGap) break;
      }
    }

    // 2. 尾部元信息区倒序扫描
    bool seenEndingInfo = false;
    consecutiveNonInfo = 0;
    for (var i = n - 1; i >= 0; i--) {
      if (removed.contains(i)) continue;
      final t = lines[i].text.trim();
      if (t.isEmpty) continue;

      bool shouldRemove = false;
      if (isInfoLine(t, trackInfo: trackInfo)) {
        shouldRemove = true;
      } else if (seenEndingInfo &&
          _looksLikeUnlistedMetadataLine(t, trackInfo) &&
          _hasPreviousInfo(lines, i, trackInfo)) {
        shouldRemove = true;
      }

      if (shouldRemove) {
        removed.add(i);
        seenEndingInfo = true;
        consecutiveNonInfo = 0;
      } else {
        consecutiveNonInfo++;
        if (consecutiveNonInfo >= 2) break;
      }
    }

    // 3. 过滤中段强特征版权声明
    final remaining = <ParsedLine>[];
    for (var i = 0; i < n; i++) {
      if (removed.contains(i)) continue;
      final text = lines[i].text.trim();
      if (isStrongCopyrightLine(text)) continue;
      remaining.add(lines[i]);
    }

    while (remaining.isNotEmpty && remaining.first.text.trim().isEmpty) {
      remaining.removeAt(0);
    }
    while (remaining.isNotEmpty && remaining.last.text.trim().isEmpty) {
      remaining.removeLast();
    }

    if (remaining.isEmpty) return const [];

    // 4. 过滤纯音乐提示
    final nonEmpty = remaining.where((l) => l.text.trim().isNotEmpty).toList();
    if (nonEmpty.isEmpty) return const [];
    if (nonEmpty.every((l) => isInstrumentalNotice(l.text))) {
      return const [];
    }
    if (nonEmpty.length <= 2) {
      return remaining.where((l) => !isInstrumentalNotice(l.text)).toList();
    }

    return remaining;
  }

  static bool isInfoLine(String? text, {LyricTrackInfo? trackInfo}) {
    if (text == null || text.trim().isEmpty) return false;
    final str = text.replaceAll('：', ': ').trim();

    if (_looksLikeArtistSpeakerLabel(text, trackInfo)) return false;
    if (isStrongCopyrightLine(str)) return true;

    final colonIdx = str.indexOf(':');
    if (colonIdx <= 0) return false;

    final labelPart = str.substring(0, colonIdx).trim();
    if (labelPart.isEmpty || labelPart.length > _maxLabelLength) return false;

    if (_isStringCreditBy('$labelPart:')) return true;
    return _containsAnyKeyword(labelPart, _titleLineInfoDict);
  }

  static bool isStrongCopyrightLine(String? text) {
    if (text == null || text.trim().isEmpty) return false;
    final str = text.replaceAll('：', ': ').trim();
    return _isStringTencentClaiming(str) || _isStringCopyrightClaiming(str);
  }

  static bool isInstrumentalNotice(String? text) {
    if (text == null) return false;
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;

    final compact = trimmed.replaceAll(_punctuationAndSpaceRegExp, '');
    if (compact.isEmpty || compact.length > _maxInstrumentalNoticeLength) {
      return false;
    }

    final lower = compact.toLowerCase();
    if (_exactInstrumentalNotices.contains(lower)) return true;

    int score = 0;
    if (lower.contains('纯音乐') || lower.contains('純音樂')) score += 2;
    final hasNoLyrics =
        lower.contains('没有填词') ||
        lower.contains('沒有填詞') ||
        lower.contains('无填词') ||
        lower.contains('無填詞') ||
        lower.contains('无歌词') ||
        lower.contains('無歌詞') ||
        lower.contains('暂无歌词') ||
        lower.contains('暫無歌詞') ||
        lower.contains('没有歌词') ||
        lower.contains('沒有歌詞') ||
        lower.contains('无人声') ||
        lower.contains('無人聲');
    if (hasNoLyrics) score += 2;
    if (lower.contains('dj舞曲') ||
        lower.contains('伴奏曲') ||
        lower.contains('器乐曲') ||
        lower.contains('器樂曲') ||
        lower.contains('instrumental')) {
      score += 2;
    }
    if (lower.contains('请欣赏') ||
        lower.contains('請欣賞') ||
        lower.contains('请您欣赏') ||
        lower.contains('請您欣賞') ||
        lower.contains('敬请欣赏') ||
        lower.contains('敬請欣賞')) {
      score += 2;
    } else if (lower.contains('欣赏') || lower.contains('欣賞')) {
      score += 1;
    }
    if (lower.contains('此歌曲') ||
        lower.contains('该歌曲') ||
        lower.contains('本歌曲') ||
        lower.contains('这首歌') ||
        lower.contains('此曲')) {
      score += 1;
    }
    if (lower.contains('为') || lower.contains('為')) score += 1;
    if (!hasNoLyrics && (lower.contains('填词') || lower.contains('填詞'))) {
      score += 1;
    }

    return score >= 4;
  }

  static bool _hasUpcomingInfo(
    List<ParsedLine> lines,
    int index,
    LyricTrackInfo? trackInfo,
  ) {
    int seen = 0;
    for (var i = index + 1; i < lines.length && seen < 2; i++) {
      final t = lines[i].text.trim();
      if (t.isEmpty) continue;
      seen++;
      if (isInfoLine(t, trackInfo: trackInfo)) return true;
    }
    return false;
  }

  static bool _hasPreviousInfo(
    List<ParsedLine> lines,
    int index,
    LyricTrackInfo? trackInfo,
  ) {
    int seen = 0;
    for (var i = index - 1; i >= 0 && seen < 2; i--) {
      final t = lines[i].text.trim();
      if (t.isEmpty) continue;
      seen++;
      if (isInfoLine(t, trackInfo: trackInfo)) return true;
    }
    return false;
  }

  static bool _looksLikeUnlistedMetadataLine(
    String raw,
    LyricTrackInfo? trackInfo,
  ) {
    if (raw.trim().isEmpty) return false;
    if (_looksLikeArtistSpeakerLabel(raw, trackInfo)) return false;

    final normalized = raw.replaceAll('：', ': ').trim();
    final colonIdx = normalized.indexOf(':');
    if (colonIdx <= 0) return false;

    final labelPart = normalized.substring(0, colonIdx).trim();
    return labelPart.isNotEmpty && labelPart.length <= 16;
  }

  static bool _looksLikeGenericTitleLine(
    String raw,
    LyricTrackInfo? trackInfo,
  ) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.length > 60) return false;
    if (trimmed.contains(' - ') || trimmed.contains('—')) return true;

    if (trackInfo != null) {
      final lower = trimmed.toLowerCase();
      final title = trackInfo.title?.trim().toLowerCase() ?? '';
      if (title.length >= 2 && lower.contains(title)) return true;
      for (final artist in trackInfo.artists) {
        final a = artist.trim().toLowerCase();
        if (a.length >= 2 && lower.contains(a)) return true;
      }
    }
    return false;
  }

  static bool _looksLikeArtistSpeakerLabel(
    String raw,
    LyricTrackInfo? trackInfo,
  ) {
    if (trackInfo == null) return false;
    final t = raw.trim().replaceAll('：', ':');
    if (!t.endsWith(':')) return false;
    final tLower = t.toLowerCase();

    for (final artist in trackInfo.artists) {
      final trimmed = artist.trim();
      if (trimmed.isNotEmpty && '${trimmed.toLowerCase()}:' == tLower) {
        return true;
      }
    }
    return false;
  }

  static bool _looksLikeTitleAndArtistLine(
    String line,
    LyricTrackInfo trackInfo,
  ) {
    if (line.trim().isEmpty) return false;
    final rawTitle = trackInfo.title ?? '';
    final rawArtist = trackInfo.artistText ?? '';

    final lineNorm = line.toLowerCase().replaceAll('’', "'");
    final titleNorm = rawTitle.toLowerCase().replaceAll('’', "'");

    final titleHit = _containsTitle(lineNorm, titleNorm);
    final artistHit = _containsArtists(lineNorm, trackInfo);

    if (titleHit && artistHit) return true;

    if (rawTitle.isNotEmpty &&
        rawArtist.isNotEmpty &&
        _chineseRegExp.hasMatch(rawTitle)) {
      if (line.contains(rawTitle) &&
          trackInfo.artists.any((a) => a.isNotEmpty && line.contains(a))) {
        return true;
      }
    }
    return false;
  }

  static bool _containsTitle(String lineLower, String titleLower) {
    if (titleLower.trim().isEmpty) return false;
    if (lineLower.contains(titleLower)) return true;
    final idx = lineLower.indexOf('(');
    if (idx > 0 && lineLower.substring(0, idx).contains(titleLower)) {
      return true;
    }
    final tIdx = titleLower.indexOf('(');
    if (tIdx > 0) {
      final before = titleLower.substring(0, tIdx).trim();
      if (before.isNotEmpty && lineLower.contains(before)) return true;
    }
    return false;
  }

  static bool _containsArtists(String lineLower, LyricTrackInfo trackInfo) {
    if (trackInfo.artists.isEmpty) return false;
    int hit = 0;
    for (final a in trackInfo.artists) {
      final norm = a.trim().toLowerCase().replaceAll('’', "'");
      if (norm.isNotEmpty && lineLower.contains(norm)) hit++;
    }
    return hit > 1 || (hit == 1 && trackInfo.artists.length == 1);
  }

  static bool _isStringTencentClaiming(String str) {
    return (str.contains('腾讯') || str.contains('騰訊') || str.contains('TME')) &&
        str.contains('享有') &&
        (str.contains('翻译') || str.contains('翻譯')) &&
        (str.contains('权') || str.contains('權'));
  }

  static bool _isStringCreditBy(String labelWithColon) {
    final lower = labelWithColon.toLowerCase();
    for (final part in const ['st:', 'or:', 'lyrics:', ' by:']) {
      if (lower.contains(part)) return true;
    }
    if (lower.contains('er:') &&
        !lower.contains('tedder:') &&
        !lower.contains('bieber:')) {
      return true;
    }
    return false;
  }

  static bool _isStringCopyrightClaiming(String str) {
    int score = 0;
    if (str.contains('未经') || str.contains('未經')) score++;
    if (str.contains('许可') || str.contains('許可')) score++;
    if (str.contains('授权') || str.contains('授權')) score++;
    if (str.contains('不得')) score++;
    if (str.contains('请勿') || str.contains('請勿')) score++;
    if (str.contains('使用')) score++;
    if (str.contains('版权') || str.contains('版權')) score++;
    return score >= 4;
  }

  static bool _containsAnyKeyword(String str, List<String> dict) {
    final lower = str.toLowerCase();
    for (final k in dict) {
      if (lower.contains(k)) return true;
    }
    return false;
  }

  static const Set<String> _exactInstrumentalNotices = {
    '纯音乐请欣赏',
    '純音樂請欣賞',
    '纯音乐请您欣赏',
    '純音樂請您欣賞',
    '纯音乐敬请欣赏',
    '此歌曲为没有填词的纯音乐请您欣赏',
    '此歌曲為沒有填詞的純音樂請您欣賞',
    '此歌曲为没有填词的纯音乐请欣赏',
    '此歌曲为dj舞曲请您欣赏',
    '此歌曲为没有填词的dj舞曲请您欣赏',
    '纯音乐无歌词',
    '该歌曲为纯音乐',
    'instrumental',
  };

  static const List<String> _titleLineInfoDict = [
    '音',
    '声',
    '聲',
    '词',
    '詞',
    '曲',
    '鼓',
    '笛',
    '编曲',
    '編曲',
    '吉他',
    '吉它',
    '贝斯',
    '貝斯',
    '缩混',
    '胡琴',
    '扬琴',
    '提琴',
    '录音',
    '錄音',
    '弦乐',
    '弦樂',
    '键盘',
    '鍵盤',
    '钢琴',
    '鋼琴',
    '童声',
    '助理',
    '古筝',
    '琵琶',
    '笛子',
    '二胡',
    '唢呐',
    '出品',
    '和声',
    '和音',
    '编写',
    '編寫',
    '混音',
    '封面',
    '营销',
    '发行',
    '發行',
    '制作',
    '製作',
    '监制',
    '監製',
    '策划',
    '企划',
    '推广',
    '母带',
    '母帶',
    '文案',
    '编辑',
    '统筹',
    '总监',
    '鸣谢',
    '感谢',
    '设计',
    '视觉',
    '小号',
    '长号',
    '管乐',
    '管弦',
    '工程',
    '簧管',
    '巴松',
    '原唱',
    '配唱',
    '伴唱',
    '轨道',
    '演唱',
    '尺八',
    '乐队',
    '调校',
    '伴奏',
    '主唱',
    '曲绘',
    '呼麦',
    '校对',
    '商务',
    '合作',
    '合唱',
    '指挥',
    '经纪',
    '戏腔',
    '团队',
    '协作',
    '顾问',
    '翻译',
    '翻譯',
    '摄影',
    '协力',
    '艺人',
    '行销',
    '媒介',
    '运营',
    '宣传',
    '管理',
    '单位',
    '支持',
    '平台',
    '录混',
    '宣发',
    '念白',
    '厂牌',
    '分轨',
    '贴混',
    '古琴',
    '调教',
    '题字',
    '海报',
    '图绘',
    '影像',
    '导演',
    '造型',
    '妆发',
    '执行',
    '拍摄',
    '服装',
    '制片',
    '灯光',
    '道具',
    '剪辑',
    '调色',
    '合成',
    '承制',
    '公司',
    '单簧管',
    '萨克斯',
    '打击乐',
    '合成器',
    '马头琴',
    '热瓦普',
    '葫芦丝',
    '冬不拉',
    '工作室',
    '科布兹',
    '专辑介绍',
    '巴拉莱卡',
    'oa',
    'op',
    'ot',
    'pv',
    'sp',
    'a&r',
    'pgm',
    'isrc',
    'bass',
    'drum',
    'pads',
    'brass',
    'cello',
    'choir',
    'horns',
    'mixed',
    'mixer',
    'piano',
    'synth',
    'viola',
    'vocal',
    'winds',
    'kobza',
    'assist',
    'violin',
    'mixing',
    'string',
    'guitar',
    'master',
    'chorus',
    'record',
    'violins',
    'arrange',
    'conduct',
    'editing',
    'hormony',
    'harmony',
    'ocarina',
    'produce',
    'strings',
    'whistle',
    'stylist',
    'engineer',
    'keyboard',
    'director',
    'harmonica',
    'mastering',
    'recording',
    'balalaika',
    'percussion',
    'programing',
    'production',
    'programming',
    'additional programming',
    'irish whistle',
  ];
}
