import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tag_flow/ui/app_fonts.dart';
import 'package:tag_flow/ui/file_picker_filters.dart';

void main() {
  group('AppFonts', () {
    test('Windows 使用微软雅黑 UI 与 Consolas（带雅黑中文回退）', () {
      expect(
        AppFonts.uiFontFamily(platform: TargetPlatform.windows),
        'Microsoft YaHei UI',
      );
      expect(
        AppFonts.monoFontFamily(platform: TargetPlatform.windows),
        'Consolas',
      );
      expect(
        AppFonts.monoFontFamilyFallback(platform: TargetPlatform.windows),
        const ['Microsoft YaHei UI'],
      );
    });

    test('Linux 正文交由 Flutter 默认字体，等宽使用 monospace', () {
      expect(AppFonts.uiFontFamily(platform: TargetPlatform.linux), isNull);
      expect(
        AppFonts.monoFontFamily(platform: TargetPlatform.linux),
        'monospace',
      );
      expect(
        AppFonts.monoFontFamilyFallback(platform: TargetPlatform.linux),
        isNull,
      );
    });

    test('monoStyle 保留原有字号并合并字体与覆盖属性', () {
      const base = TextStyle(fontSize: 12);
      final styled = AppFonts.monoStyle(
        base,
        platform: TargetPlatform.linux,
        height: 1.45,
        fontWeight: FontWeight.w600,
      );
      expect(styled.fontSize, 12);
      expect(styled.fontFamily, 'monospace');
      expect(styled.height, 1.45);
      expect(styled.fontWeight, FontWeight.w600);
    });
  });

  group('FilePickerFilters', () {
    test('区分大小写平台（Linux）同时展开小写与大写扩展名并去重', () {
      final exts = FilePickerFilters.forPlatform(const [
        '.flac',
        'MP3',
        '.mp+',
        'flac',
      ], caseSensitive: true);

      expect(exts, ['flac', 'FLAC', 'mp3', 'MP3', 'mp+', 'MP+']);
    });

    test('不区分大小写平台（Windows）仅保留规范化后的小写扩展名', () {
      final exts = FilePickerFilters.forPlatform(const [
        '.FLAC',
        'mp3',
        '.mp+',
      ], caseSensitive: false);

      expect(exts, ['flac', 'mp3', 'mp+']);
    });

    test('音频与封面快捷方法在 Linux 下覆盖常见大小写', () {
      final audio = FilePickerFilters.audioExtensions(caseSensitive: true);
      expect(audio, containsAll(['flac', 'FLAC', 'mp3', 'MP3', 'mp+', 'MP+']));

      final covers = FilePickerFilters.coverImageExtensions(
        caseSensitive: true,
      );
      expect(covers, [
        'jpg',
        'JPG',
        'jpeg',
        'JPEG',
        'png',
        'PNG',
        'bmp',
        'BMP',
        'gif',
        'GIF',
      ]);
    });
  });
}
