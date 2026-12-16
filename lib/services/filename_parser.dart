import 'package:path/path.dart' as p;

import '../models/audio_track.dart';
import '../models/metadata_candidate.dart';

/// 可视化文件名积木块支持的字段类型
enum FilenameTemplateField {
  artist('artist', '艺术家'),
  title('title', '标题'),
  album('album', '专辑'),
  trackNumber('track', '音轨号'),
  ignore('ignore', '忽略/任意内容');

  final String key;
  final String label;

  const FilenameTemplateField(this.key, this.label);

  String get token => '%$key%';

  /// 除「忽略/任意内容」外，同一字段在单条模板中仅允许出现一次
  bool get allowMultiple => this == FilenameTemplateField.ignore;

  static FilenameTemplateField? fromTokenKey(String rawKey) {
    final lower = rawKey.trim().toLowerCase();
    return switch (lower) {
      'artist' || '艺术家' || '歌手' => FilenameTemplateField.artist,
      'title' || '标题' || '歌名' => FilenameTemplateField.title,
      'album' || '专辑' => FilenameTemplateField.album,
      'track' || 'tracknumber' || '音轨号' => FilenameTemplateField.trackNumber,
      'ignore' || '忽略' || '忽略/任意内容' || '任意' => FilenameTemplateField.ignore,
      _ => null,
    };
  }
}

/// 文件名模板的组成片段：普通分隔文本或彩色字段积木块
sealed class TemplateSegment {
  const TemplateSegment();
}

class TextTemplateSegment extends TemplateSegment {
  final String text;
  const TextTemplateSegment(this.text);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TextTemplateSegment && other.text == text;

  @override
  int get hashCode => text.hashCode;
}

class FieldTemplateSegment extends TemplateSegment {
  final FilenameTemplateField field;
  const FieldTemplateSegment(this.field);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FieldTemplateSegment && other.field == field;

  @override
  int get hashCode => field.hashCode;
}

/// 预置的常用文件名格式模板
class FilenameTemplatePreset {
  final String name;
  final String pattern;
  final String sample;

  const FilenameTemplatePreset({
    required this.name,
    required this.pattern,
    required this.sample,
  });
}

/// 单条文件名模板的解析结果
class FilenameTemplateMatch {
  final String template;
  final String? title;
  final List<String> artists;
  final String? album;
  final int? trackNumber;

  const FilenameTemplateMatch({
    required this.template,
    this.title,
    this.artists = const [],
    this.album,
    this.trackNumber,
  });

  String get artistText => artists.join(';');
}

/// 文件名积木模板的序列化、校验、编译与匹配器
class FilenameTemplateParser {
  FilenameTemplateParser._();

  static const List<FilenameTemplatePreset> presets = [
    FilenameTemplatePreset(
      name: '[艺术家]标题',
      pattern: '[%artist%]%title%',
      sample: '[艺术家1&艺术家2]歌曲标题',
    ),
    FilenameTemplatePreset(
      name: '【艺术家】标题',
      pattern: '【%artist%】%title%',
      sample: '【周杰伦&费玉清】千里之外',
    ),
    FilenameTemplatePreset(
      name: '艺术家 - 标题',
      pattern: '%artist% - %title%',
      sample: '周杰伦 - 晴天',
    ),
    FilenameTemplatePreset(
      name: '标题 - 艺术家',
      pattern: '%title% - %artist%',
      sample: '晴天 - 周杰伦',
    ),
    FilenameTemplatePreset(
      name: '音轨号. 艺术家 - 标题',
      pattern: '%track%. %artist% - %title%',
      sample: '01. 周杰伦 - 晴天',
    ),
    FilenameTemplatePreset(
      name: '艺术家 - 标题 (专辑)',
      pattern: '%artist% - %title% (%album%)',
      sample: '周杰伦 - 晴天 (叶惠美)',
    ),
  ];

  static const String regexPrefix = 'regex:';

  static final RegExp _tokenPattern = RegExp(r'%([^%]+)%');
  static final RegExp _namedGroupDeclPattern = RegExp(
    r'\(\?<([a-zA-Z_][a-zA-Z0-9_]*)>',
  );
  static final RegExp _multiWhitespace = RegExp(r'\s+');
  static const Set<String> _closingDelimiters = {
    ']',
    '】',
    ')',
    '）',
    '}',
    '》',
    '>',
    '」',
    '』',
  };

  /// 将持久化模板串解析为可视化积木片段列表
  static List<TemplateSegment> parseSegments(String pattern) {
    if (pattern.isEmpty) return const [];
    final segments = <TemplateSegment>[];
    var cursor = 0;

    for (final match in _tokenPattern.allMatches(pattern)) {
      final field = FilenameTemplateField.fromTokenKey(match.group(1) ?? '');
      if (field == null) continue;
      if (match.start > cursor) {
        _appendText(segments, pattern.substring(cursor, match.start));
      }
      segments.add(FieldTemplateSegment(field));
      cursor = match.end;
    }

    if (cursor < pattern.length) {
      _appendText(segments, pattern.substring(cursor));
    }
    return segments;
  }

  /// 将可视化积木片段列表序列化为标准模板串（合并相邻文本片段）
  static String serializeSegments(List<TemplateSegment> segments) {
    final buf = StringBuffer();
    for (final seg in segments) {
      switch (seg) {
        case TextTemplateSegment(:final text):
          buf.write(text);
        case FieldTemplateSegment(:final field):
          buf.write(field.token);
      }
    }
    return buf.toString();
  }

  /// 校验模板积木是否合法，合法返回 null，否则返回可读错误提示
  static String? validateSegments(List<TemplateSegment> segments) {
    final normalized = _normalizeSegments(segments);
    if (normalized.isEmpty) {
      return '请点击下方积木块并输入分隔符，组合出文件名格式';
    }

    final seenFields = <FilenameTemplateField>{};
    var hasTitleOrArtist = false;

    for (var i = 0; i < normalized.length; i++) {
      final current = normalized[i];
      if (current is FieldTemplateSegment) {
        final field = current.field;
        if (field == FilenameTemplateField.title ||
            field == FilenameTemplateField.artist) {
          hasTitleOrArtist = true;
        }
        if (!field.allowMultiple && !seenFields.add(field)) {
          return '"${field.label}" 积木块在同一条规则中只能使用一次';
        }
        if (i > 0 && normalized[i - 1] is FieldTemplateSegment) {
          return '相邻两个字段积木之间需要至少一个分隔符 (如 -、] 或空格)';
        }
      }
    }

    if (!hasTitleOrArtist) {
      return '请至少包含 "标题" 或 "艺术家" 积木块';
    }
    return null;
  }

  /// 判断持久化规则是否为进阶自定义正则表达式
  static bool isRegexPattern(String pattern) => pattern.startsWith(regexPrefix);

  /// 从持久化规则中提取原始正则源码
  static String extractRegexSource(String pattern) =>
      isRegexPattern(pattern) ? pattern.substring(regexPrefix.length) : pattern;

  /// 将原始正则源码编码为带前缀的持久化规则串
  static String encodeRegexPattern(String rawRegex) =>
      '$regexPrefix${rawRegex.trim()}';

  /// 将可视化积木模板转换为等价的正则表达式源码，便于进阶用户在此基础上二次修改
  static String? compileToRegexSource(String visualPattern) {
    if (isRegexPattern(visualPattern)) {
      return extractRegexSource(visualPattern);
    }
    final segments = _normalizeSegments(parseSegments(visualPattern));
    if (validateSegments(segments) != null) return null;
    return _buildRegexSource(segments);
  }

  /// 校验用户手动编写的正则表达式（语法合法 + 至少包含 artist 或 title 命名捕获组）
  static String? validateRegexSource(String rawRegex) {
    final trimmed = rawRegex.trim();
    if (trimmed.isEmpty) {
      return '请输入正则表达式，并至少包含 (?<artist>...) 或 (?<title>...) 命名捕获组';
    }
    try {
      RegExp(trimmed);
    } on FormatException catch (e) {
      return '正则表达式语法错误：${e.message}';
    } catch (e) {
      return '正则表达式无效：$e';
    }

    final declaredGroups = _namedGroupDeclPattern
        .allMatches(trimmed)
        .map((m) => m.group(1)!)
        .toSet();
    final hasCoreGroup =
        declaredGroups.contains(FilenameTemplateField.title.key) ||
        declaredGroups.contains(FilenameTemplateField.artist.key);
    if (!hasCoreGroup) {
      return '请至少包含一个命名捕获组 (?<title>...) 或 (?<artist>...)';
    }
    return null;
  }

  /// 校验模板字符串是否合法（兼容可视化积木模板与 regex: 进阶规则）
  static String? validatePattern(String pattern) {
    if (isRegexPattern(pattern)) {
      return validateRegexSource(extractRegexSource(pattern));
    }
    return validateSegments(parseSegments(pattern));
  }

  /// 生成用于展示的可读摘要（如 `[⟨艺术家⟩]⟨标题⟩` 或 `正则: ...`）
  static String formatReadable(String pattern) {
    if (isRegexPattern(pattern)) {
      return '正则: ${extractRegexSource(pattern)}';
    }
    final segments = parseSegments(pattern);
    if (segments.isEmpty) return pattern;
    final buf = StringBuffer();
    for (final seg in segments) {
      switch (seg) {
        case TextTemplateSegment(:final text):
          buf.write(text);
        case FieldTemplateSegment(:final field):
          buf.write('⟨${field.label}⟩');
      }
    }
    return buf.toString();
  }

  /// 尝试使用指定模板解析裸文件名（不含扩展名）
  static FilenameTemplateMatch? tryMatchStem(
    String pattern,
    String rawStem, {
    bool splitArtistByAmpersand = true,
  }) {
    final trimmedStem = rawStem.trim();
    if (trimmedStem.isEmpty) return null;

    if (isRegexPattern(pattern)) {
      final source = extractRegexSource(pattern).trim();
      if (validateRegexSource(source) != null) return null;
      final RegExp regex;
      try {
        regex = RegExp(source);
      } catch (_) {
        return null;
      }
      final match = regex.firstMatch(trimmedStem);
      if (match == null) return null;
      return _extractMatchResult(
        template: encodeRegexPattern(source),
        match: match,
        splitArtistByAmpersand: splitArtistByAmpersand,
      );
    }

    final segments = _normalizeSegments(parseSegments(pattern));
    if (validateSegments(segments) != null) return null;

    final regex = _compileRegex(segments);
    if (regex == null) return null;

    final usesTrackField = segments.any(
      (s) =>
          s is FieldTemplateSegment &&
          s.field == FilenameTemplateField.trackNumber,
    );

    RegExpMatch? match = regex.firstMatch(trimmedStem);
    if (match == null && !usesTrackField) {
      final stripped = trimmedStem
          .replaceFirst(FilenameParser._leadingTrackNumber, '')
          .trim();
      if (stripped.isNotEmpty && stripped != trimmedStem) {
        match = regex.firstMatch(stripped);
      }
    }
    if (match == null) return null;

    return _extractMatchResult(
      template: serializeSegments(segments),
      match: match,
      splitArtistByAmpersand: splitArtistByAmpersand,
    );
  }

  static FilenameTemplateMatch? _extractMatchResult({
    required String template,
    required RegExpMatch match,
    required bool splitArtistByAmpersand,
  }) {
    String? readGroup(String name) {
      if (!match.groupNames.contains(name)) return null;
      final value = match.namedGroup(name)?.trim();
      return (value == null || value.isEmpty) ? null : value;
    }

    final title = readGroup(FilenameTemplateField.title.key);
    final rawArtist = readGroup(FilenameTemplateField.artist.key);
    final album = readGroup(FilenameTemplateField.album.key);
    final rawTrack = readGroup(FilenameTemplateField.trackNumber.key);
    final artists = rawArtist == null
        ? const <String>[]
        : FilenameParser.splitArtists(
            rawArtist,
            splitAmpersand: splitArtistByAmpersand,
          );

    if (title == null && artists.isEmpty) {
      return null;
    }

    return FilenameTemplateMatch(
      template: template,
      title: title,
      artists: artists,
      album: album,
      trackNumber: rawTrack == null ? null : int.tryParse(rawTrack),
    );
  }

  static List<TemplateSegment> _normalizeSegments(
    List<TemplateSegment> segments,
  ) {
    final result = <TemplateSegment>[];
    for (final seg in segments) {
      switch (seg) {
        case TextTemplateSegment(:final text):
          if (text.isEmpty) continue;
          _appendText(result, text);
        case FieldTemplateSegment():
          result.add(seg);
      }
    }
    return result;
  }

  static void _appendText(List<TemplateSegment> segments, String text) {
    if (text.isEmpty) return;
    if (segments.isNotEmpty && segments.last is TextTemplateSegment) {
      final prev = segments.removeLast() as TextTemplateSegment;
      segments.add(TextTemplateSegment(prev.text + text));
    } else {
      segments.add(TextTemplateSegment(text));
    }
  }

  static RegExp? _compileRegex(List<TemplateSegment> segments) {
    try {
      return RegExp(_buildRegexSource(segments));
    } catch (_) {
      return null;
    }
  }

  static String _buildRegexSource(List<TemplateSegment> segments) {
    final buf = StringBuffer(r'^\s*');
    for (var i = 0; i < segments.length; i++) {
      final seg = segments[i];
      switch (seg) {
        case TextTemplateSegment(:final text):
          buf.write(_escapeLiteral(text));
        case FieldTemplateSegment(:final field):
          final isLast = i == segments.length - 1;
          final nextSeg = isLast ? null : segments[i + 1];
          final nextFirstChar =
              nextSeg is TextTemplateSegment && nextSeg.text.isNotEmpty
              ? nextSeg.text[0]
              : null;

          switch (field) {
            case FilenameTemplateField.trackNumber:
              buf.write(r'(?<track>\d{1,3})');
            case FilenameTemplateField.ignore:
              if (isLast) {
                buf.write(r'(?:.+)');
              } else if (nextFirstChar != null &&
                  _closingDelimiters.contains(nextFirstChar)) {
                buf.write(
                  '(?:[^${RegExp.escape(nextFirstChar)}]+?)',
                );
              } else {
                buf.write(r'(?:.+?)');
              }
            case FilenameTemplateField.artist:
            case FilenameTemplateField.title:
            case FilenameTemplateField.album:
              final groupName = field.key;
              if (isLast) {
                buf.write('(?<$groupName>.+)');
              } else if (nextFirstChar != null &&
                  _closingDelimiters.contains(nextFirstChar)) {
                buf.write(
                  '(?<$groupName>[^${RegExp.escape(nextFirstChar)}]+?)',
                );
              } else {
                buf.write('(?<$groupName>.+?)');
              }
          }
      }
    }
    buf.write(r'\s*$');
    return buf.toString();
  }

  static String _escapeLiteral(String literal) {
    // 保留精确标点符号，同时把连续空白折叠为 \s+，让 " - " 等分隔更宽容
    final parts = literal.split(_multiWhitespace);
    if (parts.length == 1) {
      return RegExp.escape(literal);
    }
    return parts.map(RegExp.escape).join(r'\s+');
  }
}

/// 根据曲目当前（含未落盘编辑的）标签构建搜索查询：
/// - 标题与艺术家**缺一不可**：仅当二者均非空时才使用标签搜索
/// - 任一缺失时，优先按用户自定义文件名模板解析，未命中再回退到内置文件名规则
class FilenameParser {
  FilenameParser._();

  // 去除前导音轨编号（如 "01. ", "02 - ", "03_"）
  static final RegExp _leadingTrackNumber = RegExp(
    r'^\s*\d{1,3}\s*[-._\s]+\s*',
  );

  // 常见多歌手分隔符（不含 &）
  static final RegExp _artistSeparator = RegExp(r'\s*[,，、;；/]\s*');

  // 常见多歌手分隔符（含 & / ＆）
  static final RegExp _artistSeparatorWithAmpersand = RegExp(
    r'\s*[,，、;；/&＆]\s*',
  );

  // 清理搜索关键词中干扰平台检索的分隔符号
  static final RegExp _searchNoiseSeparator = RegExp(r'\s*[-—–、,，;；/]+\s*');

  static MetadataSearchQuery buildQuery(
    AudioTrack track, {
    List<String> customTemplates = const [],
    bool splitArtistByAmpersand = true,
  }) {
    final tagTitle = _cleanPlaceholder(track.title);
    final tagArtist = _cleanPlaceholder(track.artist);
    final tagAlbum = _cleanPlaceholder(track.album);

    // 标题与艺术家缺一不可：二者都存在时直接按标签/用户填写值搜索
    if (tagTitle.isNotEmpty && tagArtist.isNotEmpty) {
      final artists = splitArtists(
        tagArtist,
        splitAmpersand: splitArtistByAmpersand,
      );
      final searchArtist = artists.join(' ');
      return MetadataSearchQuery(
        rawKeyword: '$tagTitle $searchArtist'.trim(),
        title: tagTitle,
        artists: artists,
        album: tagAlbum.isEmpty ? null : track.album!.trim(),
        durationMs: track.durationMs,
        origin: SearchQueryOrigin.embeddedTags,
        splitArtistByAmpersand: splitArtistByAmpersand,
      );
    }

    final rawStem = p.basenameWithoutExtension(track.filePath).trim();

    // 任一缺失 -> 优先尝试用户自定义文件名模板
    for (final template in customTemplates) {
      final matched = FilenameTemplateParser.tryMatchStem(
        template,
        rawStem,
        splitArtistByAmpersand: splitArtistByAmpersand,
      );
      if (matched == null) continue;

      final resolvedTitle = tagTitle.isNotEmpty ? tagTitle : matched.title;
      final resolvedArtists = tagArtist.isNotEmpty
          ? splitArtists(tagArtist, splitAmpersand: splitArtistByAmpersand)
          : matched.artists;
      final resolvedAlbum = tagAlbum.isNotEmpty
          ? track.album!.trim()
          : matched.album;

      final keywordParts = <String>[
        if (resolvedTitle != null && resolvedTitle.isNotEmpty) resolvedTitle,
        if (resolvedArtists.isNotEmpty) resolvedArtists.join(' '),
      ];
      final rawKeyword = keywordParts.isNotEmpty
          ? keywordParts.join(' ').trim()
          : _normalizeSearchKeyword(_cleanStem(rawStem));

      return MetadataSearchQuery(
        rawKeyword: rawKeyword,
        title: resolvedTitle,
        artists: resolvedArtists,
        album: resolvedAlbum,
        durationMs: track.durationMs,
        origin: SearchQueryOrigin.filenameTemplate,
        matchedTemplate: matched.template,
        splitArtistByAmpersand: splitArtistByAmpersand,
      );
    }

    // 未命中自定义模板 -> 回退至内置文件名规则
    final stem = _cleanStem(rawStem);
    final split = _trySplitByDash(stem);
    final cleanKeyword = _normalizeSearchKeyword(stem);

    return MetadataSearchQuery(
      rawKeyword: cleanKeyword,
      title: split != null ? split.$2 : stem,
      artists: split != null
          ? splitArtists(split.$1, splitAmpersand: splitArtistByAmpersand)
          : const [],
      album: tagAlbum.isEmpty ? null : track.album!.trim(),
      durationMs: track.durationMs,
      origin: SearchQueryOrigin.filenameFallback,
      filenameSplitParts: split,
      splitArtistByAmpersand: splitArtistByAmpersand,
    );
  }

  static List<String> splitArtists(String raw, {bool splitAmpersand = false}) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const [];
    final pattern = splitAmpersand
        ? _artistSeparatorWithAmpersand
        : _artistSeparator;
    return trimmed
        .split(pattern)
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  static String _normalizeSearchKeyword(String stem) {
    final normalized = stem.replaceAll(_searchNoiseSeparator, ' ').trim();
    return normalized.isEmpty ? stem.trim() : normalized;
  }

  static String _cleanPlaceholder(String? raw) {
    if (raw == null) return '';
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    const placeholders = {
      '未知歌手',
      '未知歌手 (解析失败)',
      '未知艺术家',
      '未知专辑',
      '未知歌曲',
      'unknown',
      'unknown artist',
      'unknown album',
      'untitled',
    };
    if (placeholders.contains(trimmed.toLowerCase())) return '';
    return trimmed;
  }

  static String _cleanStem(String stem) {
    var cleaned = stem.replaceAll('_', ' ').trim();
    cleaned = cleaned.replaceFirst(_leadingTrackNumber, '').trim();
    return cleaned.isEmpty ? stem.trim() : cleaned;
  }

  /// 尝试识别 "A - B" 分隔（兼容 "歌手 - 歌名" 与 "歌名 - 歌手"）
  static (String, String)? _trySplitByDash(String stem) {
    for (final sep in const [' - ', ' — ', ' – ']) {
      final parts = stem.split(sep);
      if (parts.length == 2) {
        final left = parts[0].trim();
        final right = parts[1].trim();
        if (left.isNotEmpty && right.isNotEmpty) {
          return (left, right);
        }
      }
    }
    return null;
  }
}
