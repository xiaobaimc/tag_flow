import 'dart:io';

import 'package:flutter/foundation.dart';

import '../services/tag_repository.dart';

/// 跨平台文件选择框扩展名过滤辅助：
/// Linux 下 `file_picker_linux` 通过 XDG Desktop Portal 传入 glob（如 `*.flac`），
/// 而 Linux 文件系统与 Portal glob 匹配默认区分大小写，因此需同时包含大小写形式。
abstract final class FilePickerFilters {
  static const List<String> baseCoverImageExtensions = [
    'jpg',
    'jpeg',
    'png',
    'bmp',
    'gif',
  ];

  static bool get _isCaseSensitivePlatform => !kIsWeb && Platform.isLinux;

  /// 根据目标平台展开扩展名列表：
  /// - 自动移除前导 `.` 与首尾空白并去重
  /// - 在区分大小写的平台（Linux）同时保留全小写与全大写形式
  static List<String> forPlatform(
    Iterable<String> extensions, {
    bool? caseSensitive,
  }) {
    final expandCase = caseSensitive ?? _isCaseSensitivePlatform;
    final result = <String>{};

    for (final raw in extensions) {
      final normalized = raw.trim().replaceFirst(RegExp(r'^\.+'), '');
      if (normalized.isEmpty) continue;

      final lower = normalized.toLowerCase();
      result.add(lower);

      if (expandCase) {
        final upper = normalized.toUpperCase();
        if (upper != lower) {
          result.add(upper);
        }
      }
    }

    return result.toList(growable: false);
  }

  /// 受支持音频文件的选择框扩展名列表
  static List<String> audioExtensions({bool? caseSensitive}) {
    return forPlatform(
      TagRepository.supportedExtensions,
      caseSensitive: caseSensitive,
    );
  }

  /// 封面图片文件的选择框扩展名列表
  static List<String> coverImageExtensions({bool? caseSensitive}) {
    return forPlatform(baseCoverImageExtensions, caseSensitive: caseSensitive);
  }
}
