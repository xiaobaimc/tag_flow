import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lyrics/lyric_serializer.dart';
import 'auto_tag_pipeline.dart';

/// 个性化主题持久化配置
class ThemePreferences {
  static const Color defaultSeedColor = Color(0xFF4F6BED);

  final ThemeMode themeMode;
  final Color seedColor;

  const ThemePreferences({
    this.themeMode = ThemeMode.system,
    this.seedColor = defaultSeedColor,
  });

  ThemePreferences copyWith({ThemeMode? themeMode, Color? seedColor}) {
    return ThemePreferences(
      themeMode: themeMode ?? this.themeMode,
      seedColor: seedColor ?? this.seedColor,
    );
  }
}

/// 本地持久化存储服务：使用 shared_preferences 保存匹配与写入设置、主题个性化配置及工作台曲目列表
class PreferencesService {
  static const _keyLyricFormat = 'tag_flow.lyric_format';
  static const _keyLyricSaveTarget = 'tag_flow.lyric_save_target';
  static const _keyIncludeTranslation = 'tag_flow.include_translation';
  static const _keyIncludeRomaji = 'tag_flow.include_romaji';
  static const _keyFilterLyricMetadata = 'tag_flow.filter_lyric_metadata';
  static const _keyOverwriteExisting = 'tag_flow.overwrite_existing';
  static const _keyCoverMaxDimension = 'tag_flow.cover_max_dimension';
  static const _keyCoverMaxSizeKb = 'tag_flow.cover_max_size_kb';
  static const _keyShowListCoverThumbnails =
      'tag_flow.show_list_cover_thumbnails';
  static const _keyFilenameTemplates = 'tag_flow.filename_templates';
  static const _keySplitArtistByAmpersand =
      'tag_flow.split_artist_by_ampersand';
  static const _keyTrackPaths = 'tag_flow.track_paths';
  static const _keyThemeMode = 'tag_flow.theme_mode';
  static const _keyThemeSeedColor = 'tag_flow.theme_seed_color';
  static const _keyAutoCheckUpdates = 'tag_flow.auto_check_updates';

  Future<SharedPreferences> _prefs() => SharedPreferences.getInstance();

  /// 读取持久化的匹配与写入设置（若无记录则返回默认配置）
  Future<AutoTagConfig> loadConfig() async {
    final prefs = await _prefs();
    final formatName = prefs.getString(_keyLyricFormat);
    final lyricFormat = EmbeddedLyricFormat.values.firstWhere(
      (f) => f.name == formatName,
      orElse: () => EmbeddedLyricFormat.standardLrc,
    );
    final targetName = prefs.getString(_keyLyricSaveTarget);
    final lyricSaveTarget = LyricSaveTarget.values.firstWhere(
      (t) => t.name == targetName,
      orElse: () => LyricSaveTarget.embeddedOnly,
    );

    final rawDim = prefs.getInt(_keyCoverMaxDimension);
    final int? coverMaxDimension = rawDim == null
        ? 800
        : (rawDim <= 0 ? null : rawDim);
    final rawSizeKb = prefs.getInt(_keyCoverMaxSizeKb);
    final int? coverMaxSizeKb = rawSizeKb == null
        ? 500
        : (rawSizeKb <= 0 ? null : rawSizeKb);

    return AutoTagConfig(
      lyricFormat: lyricFormat,
      lyricSaveTarget: lyricSaveTarget,
      includeTranslation: prefs.getBool(_keyIncludeTranslation) ?? true,
      includeRomaji: prefs.getBool(_keyIncludeRomaji) ?? true,
      filterLyricMetadata: prefs.getBool(_keyFilterLyricMetadata) ?? true,
      overwriteExisting: prefs.getBool(_keyOverwriteExisting) ?? false,
      coverMaxDimension: coverMaxDimension,
      coverMaxSizeKb: coverMaxSizeKb,
      showListCoverThumbnails:
          prefs.getBool(_keyShowListCoverThumbnails) ?? true,
      filenameTemplates: List<String>.unmodifiable(
        (prefs.getStringList(_keyFilenameTemplates) ?? const <String>[])
            .where((t) => t.trim().isNotEmpty),
      ),
      splitArtistByAmpersand:
          prefs.getBool(_keySplitArtistByAmpersand) ?? true,
    );
  }

  /// 保存匹配与写入设置
  Future<void> saveConfig(AutoTagConfig config) async {
    final prefs = await _prefs();
    await Future.wait([
      prefs.setString(_keyLyricFormat, config.lyricFormat.name),
      prefs.setString(_keyLyricSaveTarget, config.lyricSaveTarget.name),
      prefs.setBool(_keyIncludeTranslation, config.includeTranslation),
      prefs.setBool(_keyIncludeRomaji, config.includeRomaji),
      prefs.setBool(_keyFilterLyricMetadata, config.filterLyricMetadata),
      prefs.setBool(_keyOverwriteExisting, config.overwriteExisting),
      prefs.setInt(_keyCoverMaxDimension, config.coverMaxDimension ?? 0),
      prefs.setInt(_keyCoverMaxSizeKb, config.coverMaxSizeKb ?? 0),
      prefs.setBool(
        _keyShowListCoverThumbnails,
        config.showListCoverThumbnails,
      ),
      prefs.setStringList(_keyFilenameTemplates, config.filenameTemplates),
      prefs.setBool(
        _keySplitArtistByAmpersand,
        config.splitArtistByAmpersand,
      ),
    ]);
  }

  /// 读取上次保存的曲目文件路径列表
  Future<List<String>> loadTrackPaths() async {
    final prefs = await _prefs();
    return List<String>.from(prefs.getStringList(_keyTrackPaths) ?? const []);
  }

  /// 持久化当前工作台曲目文件路径列表
  Future<void> saveTrackPaths(List<String> paths) async {
    final prefs = await _prefs();
    await prefs.setStringList(_keyTrackPaths, paths);
  }

  /// 读取持久化的主题模式与种子配色
  Future<ThemePreferences> loadThemePreferences() async {
    final prefs = await _prefs();
    final modeName = prefs.getString(_keyThemeMode);
    final themeMode = ThemeMode.values.firstWhere(
      (m) => m.name == modeName,
      orElse: () => ThemeMode.system,
    );
    final colorValue = prefs.getInt(_keyThemeSeedColor);
    final seedColor = colorValue != null
        ? Color(colorValue)
        : ThemePreferences.defaultSeedColor;
    return ThemePreferences(themeMode: themeMode, seedColor: seedColor);
  }

  /// 保存主题模式与种子配色
  Future<void> saveThemePreferences(ThemePreferences themePrefs) async {
    final prefs = await _prefs();
    await Future.wait([
      prefs.setString(_keyThemeMode, themePrefs.themeMode.name),
      prefs.setInt(_keyThemeSeedColor, themePrefs.seedColor.toARGB32()),
    ]);
  }

  /// 读取启动时自动检查更新开关（默认开启）
  Future<bool> loadAutoCheckUpdates() async {
    final prefs = await _prefs();
    return prefs.getBool(_keyAutoCheckUpdates) ?? true;
  }

  /// 保存启动时自动检查更新开关
  Future<void> saveAutoCheckUpdates(bool enabled) async {
    final prefs = await _prefs();
    await prefs.setBool(_keyAutoCheckUpdates, enabled);
  }
}
