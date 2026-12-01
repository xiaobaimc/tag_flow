import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// 跨平台字体配置：
/// - Windows 沿用「微软雅黑 UI」与「Consolas」，保持原有视觉体验
/// - Linux 不硬编码特定发行版字体，正文交由 Flutter 默认 Typography + Fontconfig
///   按 `zh_CN` locale 自动解析系统字体；等宽使用 Fontconfig 通用别名 `monospace`
abstract final class AppFonts {
  static const String _windowsUiFont = 'Microsoft YaHei UI';
  static const String _windowsMonoFont = 'Consolas';
  static const String _macOsMonoFont = 'Menlo';
  static const String _linuxMonoFont = 'monospace';

  /// 正文 UI 主字体；返回 `null` 表示使用 Flutter 当前平台默认字体方案
  static String? uiFontFamily({TargetPlatform? platform}) {
    final target = platform ?? defaultTargetPlatform;
    if (kIsWeb) return null;
    return switch (target) {
      TargetPlatform.windows => _windowsUiFont,
      _ => null,
    };
  }

  /// 等宽字体家族（用于歌词编辑、文件路径、格式扩展名、快捷键徽章）
  static String monoFontFamily({TargetPlatform? platform}) {
    final target = platform ?? defaultTargetPlatform;
    if (kIsWeb) return _linuxMonoFont;
    return switch (target) {
      TargetPlatform.windows => _windowsMonoFont,
      TargetPlatform.macOS => _macOsMonoFont,
      _ => _linuxMonoFont,
    };
  }

  /// 等宽字体回退列表（保障中文等非 ASCII 字符在等宽区域显示一致）
  static List<String>? monoFontFamilyFallback({TargetPlatform? platform}) {
    final target = platform ?? defaultTargetPlatform;
    if (kIsWeb) return null;
    return switch (target) {
      TargetPlatform.windows => const [_windowsUiFont],
      TargetPlatform.macOS => const ['SF Mono', 'PingFang SC', _linuxMonoFont],
      _ => null,
    };
  }

  /// 将跨平台等宽字体应用到指定 [TextStyle]
  static TextStyle monoStyle(
    TextStyle? base, {
    TargetPlatform? platform,
    double? height,
    FontWeight? fontWeight,
    Color? color,
  }) {
    final style = base ?? const TextStyle();
    return style.copyWith(
      fontFamily: monoFontFamily(platform: platform),
      fontFamilyFallback: monoFontFamilyFallback(platform: platform),
      height: height,
      fontWeight: fontWeight,
      color: color,
    );
  }
}
