import 'dart:math';

import '../models/audio_track.dart';

/// 曲目列表精确 + 模糊子序列搜索服务（无拼音/首拼及外部依赖，参考 myune_music_media 打分策略）
class TrackSearchService {
  const TrackSearchService();

  /// 对指定候选索引列表执行搜索，按相关性得分从高到低返回匹配的原始索引
  List<int> filterAndRank(
    String keyword,
    List<AudioTrack> tracks,
    List<int> candidateIndices,
  ) {
    final query = keyword.trim().toLowerCase();
    if (query.isEmpty) return candidateIndices;

    final tokens = query
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();
    final scored = <(int index, double score)>[];

    for (final idx in candidateIndices) {
      final track = tracks[idx];
      final score = scoreTrack(query, tokens, track);
      if (score > 0) {
        scored.add((idx, score));
      }
    }

    scored.sort((a, b) {
      final cmp = b.$2.compareTo(a.$2);
      return cmp != 0 ? cmp : a.$1.compareTo(b.$1);
    });
    return scored.map((e) => e.$1).toList();
  }

  /// 计算单首曲目与搜索词的综合相关度得分（<= 0 表示不匹配）
  double scoreTrack(String query, List<String> tokens, AudioTrack track) {
    final title = (track.title ?? '').toLowerCase();
    final artist = (track.artist ?? '').toLowerCase();
    final album = (track.album ?? '').toLowerCase();
    final fileName = track.fileName.toLowerCase();

    double maxScore = -1.0;

    // 1. 完整关键词子串精确匹配
    if (title.contains(query)) {
      var s = 100.0;
      if (title == query) {
        s += 25;
      } else if (title.startsWith(query)) {
        s += 10;
      }
      maxScore = max(maxScore, s);
    }
    if (artist.contains(query)) {
      var s = 95.0;
      if (artist == query) {
        s += 15;
      } else if (artist.startsWith(query)) {
        s += 8;
      }
      maxScore = max(maxScore, s);
    }
    if (album.contains(query)) {
      var s = 88.0;
      if (album == query) s += 10;
      maxScore = max(maxScore, s);
    }
    if (fileName.contains(query)) {
      maxScore = max(maxScore, 82.0);
    }

    // 2. 多词空格拆分组合匹配（例如 "周杰伦 晴天"）
    if (tokens.length > 1 && maxScore < 95.0) {
      final combined = '$title $artist $album $fileName';
      var allMatched = true;
      double tokenScoreSum = 0;
      for (final token in tokens) {
        if (combined.contains(token)) {
          tokenScoreSum += 22.0;
        } else {
          final f = fuzzyMatch(token, combined);
          if (f > 0) {
            tokenScoreSum += min(f, 18.0);
          } else {
            allMatched = false;
            break;
          }
        }
      }
      if (allMatched) {
        maxScore = max(maxScore, 70.0 + min(tokenScoreSum, 24.0));
      }
    }

    // 3. 模糊子序列匹配（跨标题 / 艺术家 / 专辑 / 文件名）
    if (maxScore < 60.0) {
      final compactQuery = query.replaceAll(' ', '');
      final candidates = [
        fuzzyMatch(compactQuery, title) * 1.15,
        fuzzyMatch(compactQuery, artist) * 1.05,
        fuzzyMatch(compactQuery, album) * 0.95,
        fuzzyMatch(compactQuery, fileName) * 0.90,
        if (title.isNotEmpty && artist.isNotEmpty)
          fuzzyMatch(compactQuery, '$title$artist') * 0.92,
      ];
      final bestFuzzy = candidates.reduce(max);
      if (bestFuzzy > maxScore && bestFuzzy > 0) {
        maxScore = bestFuzzy;
      }
    }

    return maxScore;
  }

  /// 子序列模糊匹配打分（字符顺序命中，连续/紧凑/词边界加分，未全部命中返回 -1.0）
  double fuzzyMatch(String query, String target) {
    if (query.isEmpty) return 0.0;
    if (target.isEmpty) return -1.0;

    int qIdx = 0;
    int tIdx = 0;
    int lastMatchIdx = -1;
    double score = 0.0;

    while (qIdx < query.length && tIdx < target.length) {
      if (query[qIdx] == target[tIdx]) {
        score += 1;

        if (lastMatchIdx != -1) {
          final gap = tIdx - lastMatchIdx - 1;
          if (gap == 0) {
            score += 3; // 连续匹配加分
          } else if (gap == 1) {
            score += 5; // 紧凑匹配加分
          } else if (gap <= 3) {
            score += 2;
          }
        } else {
          if (tIdx == 0) {
            score += 10; // 起始位置加分
          } else {
            final prev = target[tIdx - 1];
            if (prev == ' ' || prev == '-' || prev == '_' || prev == '/') {
              score += 8; // 词边界加分
            }
          }
        }

        lastMatchIdx = tIdx;
        qIdx++;
      }
      tIdx++;
    }

    if (qIdx < query.length) {
      return -1.0;
    }

    if (query == target) {
      score += 20;
    } else if (target.contains(query)) {
      score += 15;
    }

    score += (query.length / target.length) * 5;
    return score;
  }
}
