import 'dart:convert';

import 'lyric_info_filter.dart';
import 'parser/parsed_models.dart';

/// 内嵌歌词写入格式选项
enum EmbeddedLyricFormat {
  /// 标准行级 LRC（默认，通用播放器兼容性最好）
  standardLrc('标准行级 LRC'),

  /// 增强型逐字 LRC（[mm:ss.xxx]<mm:ss.xxx>词<mm:ss.xxx>）
  enhancedLrc('增强型逐字 LRC'),

  /// awlrc 格式（尾部附带 [awlrc:...] 逐字/翻译/罗马音扩展，正文仍保留标准行级 LRC）
  awlrc('awlrc 格式');

  final String displayName;
  const EmbeddedLyricFormat(this.displayName);
}

/// 歌词写入目标位置
enum LyricSaveTarget {
  /// 默认：仅写入歌曲内置标签
  embeddedOnly('仅写入内置标签', '写入内置标签'),

  /// 仅写入同目录同名 .lrc 文件（保留音频原有内嵌歌词不动）
  lrcFileOnly('仅写入同名 .lrc 文件', '写入 .lrc'),

  /// 同时写入歌曲内置标签与同目录同名 .lrc 文件
  both('同时写入内置标签与 .lrc 文件', '内置 + .lrc');

  final String displayName;
  final String shortLabel;
  const LyricSaveTarget(this.displayName, this.shortLabel);

  bool get writeEmbedded =>
      this == LyricSaveTarget.embeddedOnly || this == LyricSaveTarget.both;

  bool get writeLrcFile =>
      this == LyricSaveTarget.lrcFileOnly || this == LyricSaveTarget.both;
}

/// 将解析后的三平台歌词（ParsedLyrics）序列化为目标内嵌歌词文本
class LyricSerializer {
  LyricSerializer._();

  static const int _translationToleranceMs = 20;
  static const int _romajiToleranceMs = 100;

  static String serialize(
    ParsedLyrics parsed, {
    EmbeddedLyricFormat format = EmbeddedLyricFormat.standardLrc,
    bool includeTranslation = true,
    bool includeRomaji = true,
    bool filterMetadataLines = false,
    LyricTrackInfo? trackInfo,
  }) {
    if (parsed.lines.isEmpty) return '';

    final effective = filterMetadataLines
        ? LyricInfoFilter.filter(parsed, trackInfo: trackInfo)
        : parsed;
    if (effective.lines.isEmpty) return '';

    final aligned = _alignLines(
      effective,
      includeTranslation: includeTranslation,
      includeRomaji: includeRomaji,
    );
    if (aligned.isEmpty) return '';

    return switch (format) {
      EmbeddedLyricFormat.standardLrc => _toStandardLrc(aligned),
      EmbeddedLyricFormat.enhancedLrc => _toEnhancedLrc(aligned),
      EmbeddedLyricFormat.awlrc => _toAwlrc(
        aligned,
        effective.hasWordTimestamps,
      ),
    };
  }

  /// 标准行级 LRC（原文 + 同时间戳翻译/罗马音）
  static String _toStandardLrc(List<_AlignedLyricLine> lines) {
    final buffer = StringBuffer();
    for (final line in lines) {
      final stamp = _formatLrcTime(line.startMs);
      buffer.writeln('[$stamp]${line.originalText}');
      if (line.translationText != null) {
        buffer.writeln('[$stamp]${line.translationText}');
      }
      if (line.romajiText != null) {
        buffer.writeln('[$stamp]${line.romajiText}');
      }
    }
    return buffer.toString().trimRight();
  }

  /// 增强型逐字 LRC（兼容 myune_music_media 的 _parseKaraokeTokens）
  static String _toEnhancedLrc(List<_AlignedLyricLine> lines) {
    final buffer = StringBuffer();
    for (final line in lines) {
      final stamp = _formatLrcTime(line.startMs);
      if (line.words.length > 1) {
        buffer.write('[$stamp]');
        var lastEndMs = line.startMs;
        for (var i = 0; i < line.words.length; i++) {
          final word = line.words[i];
          if (word.text.isEmpty) continue;
          final wordStart = word.startMs < line.startMs
              ? line.startMs
              : word.startMs;
          final wordEnd = word.endMs < wordStart ? wordStart : word.endMs;
          if (wordStart > lastEndMs) {
            buffer.write('<${_formatLrcTime(lastEndMs)}>');
          }
          buffer.write('<${_formatLrcTime(wordStart)}>${word.text}');
          lastEndMs = wordEnd;
        }
        buffer.writeln('<${_formatLrcTime(lastEndMs)}>');
      } else {
        buffer.writeln('[$stamp]${line.originalText}');
      }

      if (line.translationText != null) {
        buffer.writeln('[$stamp]${line.translationText}');
      }
      if (line.romajiText != null) {
        buffer.writeln('[$stamp]${line.romajiText}');
      }
    }
    return buffer.toString().trimRight();
  }

  /// awlrc 格式：兼容 myune_music_media 的 _checkAndParseAwlrcFirst / _parseAwlrcTag
  /// 当存在逐字时间轴时，在尾部写入 [awlrc:awlrc:<b64>,tlrc:<b64>,rlrc:<b64>]，
  /// 正文保留标准行级 LRC，确保不支持 awlrc 的播放器也能正常显示行级歌词。
  static String _toAwlrc(
    List<_AlignedLyricLine> lines,
    bool hasWordTimestamps,
  ) {
    final standardBody = _toStandardLrc(lines);
    if (!hasWordTimestamps) {
      return standardBody;
    }

    final lxBuffer = StringBuffer();
    final transBuffer = StringBuffer();
    final romaBuffer = StringBuffer();

    for (final line in lines) {
      final stamp = _formatLrcTime(line.startMs);
      if (line.words.length > 1) {
        lxBuffer.write('[$stamp]');
        for (final word in line.words) {
          if (word.text.isEmpty) continue;
          final relStart = (word.startMs - line.startMs) < 0
              ? 0
              : (word.startMs - line.startMs);
          final duration = (word.endMs - word.startMs) < 0
              ? 0
              : (word.endMs - word.startMs);
          lxBuffer.write('<$relStart,$duration>${word.text}');
        }
        lxBuffer.writeln();
      } else {
        lxBuffer.writeln('[$stamp]${line.originalText}');
      }

      if (line.translationText != null) {
        transBuffer.writeln('[$stamp]${line.translationText}');
      }
      if (line.romajiText != null) {
        romaBuffer.writeln('[$stamp]${line.romajiText}');
      }
    }

    final parts = <String>[
      'awlrc:${base64Encode(utf8.encode(lxBuffer.toString().trimRight()))}',
    ];

    final transText = transBuffer.toString().trimRight();
    if (transText.isNotEmpty) {
      parts.add('tlrc:${base64Encode(utf8.encode(transText))}');
    }

    final romaText = romaBuffer.toString().trimRight();
    if (romaText.isNotEmpty) {
      parts.add('rlrc:${base64Encode(utf8.encode(romaText))}');
    }

    return '$standardBody\n[awlrc:${parts.join(',')}]';
  }

  static List<_AlignedLyricLine> _alignLines(
    ParsedLyrics parsed, {
    required bool includeTranslation,
    required bool includeRomaji,
  }) {
    final validTranslations = <ParsedLine>[];
    if (includeTranslation) {
      for (final tl in parsed.translationLines) {
        if (_isValidText(tl.text)) {
          validTranslations.add(tl);
        }
      }
    }
    final usedTrans = <int>{};

    final validRomaji = <ParsedLine>[];
    if (includeRomaji) {
      for (final rl in parsed.romajiLines) {
        if (_isValidText(rl.text)) {
          validRomaji.add(rl);
        }
      }
    }
    final usedRomaji = <int>{};

    final result = <_AlignedLyricLine>[];

    for (var i = 0; i < parsed.lines.length; i++) {
      final line = parsed.lines[i];
      final origText = line.text.trim();
      if (!_isValidText(origText)) continue;

      String? transText;
      if (includeTranslation && validTranslations.isNotEmpty) {
        if (parsed.translationLines.length == parsed.lines.length &&
            i < parsed.translationLines.length) {
          final cand = parsed.translationLines[i];
          if ((cand.startMs - line.startMs).abs() <= _translationToleranceMs &&
              _isValidText(cand.text)) {
            transText = cand.text.trim();
          }
        }

        if (transText == null) {
          var bestIdx = -1;
          var minDiff = _translationToleranceMs + 1;
          for (var j = 0; j < validTranslations.length; j++) {
            if (usedTrans.contains(j)) continue;
            final diff = (validTranslations[j].startMs - line.startMs).abs();
            if (diff < minDiff) {
              minDiff = diff;
              bestIdx = j;
            }
          }
          if (bestIdx >= 0) {
            usedTrans.add(bestIdx);
            transText = validTranslations[bestIdx].text.trim();
          }
        }
      }

      String? romaText;
      if (includeRomaji && validRomaji.isNotEmpty) {
        var bestIdx = -1;
        var minDiff = _romajiToleranceMs + 1;
        for (var j = 0; j < validRomaji.length; j++) {
          if (usedRomaji.contains(j)) continue;
          final diff = (validRomaji[j].startMs - line.startMs).abs();
          if (diff < minDiff) {
            minDiff = diff;
            bestIdx = j;
          }
        }
        if (bestIdx >= 0) {
          usedRomaji.add(bestIdx);
          romaText = validRomaji[bestIdx].text.trim();
        }
      }

      result.add(
        _AlignedLyricLine(
          startMs: line.startMs < 0 ? 0 : line.startMs,
          originalText: origText,
          words: line.words,
          translationText: transText,
          romajiText: romaText,
        ),
      );
    }

    return result;
  }

  static bool _isValidText(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    final compact = trimmed.replaceAll(RegExp(r'\s+'), '');
    return compact != '//';
  }

  static String _formatLrcTime(int totalMs) {
    final clamped = totalMs < 0 ? 0 : totalMs;
    final minutes = clamped ~/ 60000;
    final seconds = (clamped % 60000) ~/ 1000;
    final ms = clamped % 1000;
    return '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}.'
        '${ms.toString().padLeft(3, '0')}';
  }
}

class _AlignedLyricLine {
  final int startMs;
  final String originalText;
  final List<ParsedWord> words;
  final String? translationText;
  final String? romajiText;

  const _AlignedLyricLine({
    required this.startMs,
    required this.originalText,
    required this.words,
    this.translationText,
    this.romajiText,
  });
}
