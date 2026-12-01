import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../services/preferences_service.dart';

/// 应用个性化主题状态管理器：管理深浅色/自动模式、种子配色与持久化
class ThemeController extends ChangeNotifier {
  final PreferencesService? preferencesService;

  ThemeController({
    this.preferencesService,
    ThemeMode initialThemeMode = ThemeMode.system,
    Color initialSeedColor = ThemePreferences.defaultSeedColor,
  }) : _themeMode = initialThemeMode,
       _seedColor = initialSeedColor;

  ThemeMode _themeMode;
  Color _seedColor;
  Future<void> _saveChain = Future<void>.value();

  ThemeMode get themeMode => _themeMode;
  Color get seedColor => _seedColor;

  /// 启动时从本地存储恢复主题模式与配色
  Future<void> restore() async {
    final prefs = preferencesService;
    if (prefs == null) return;
    try {
      final loaded = await prefs.loadThemePreferences();
      _themeMode = loaded.themeMode;
      _seedColor = loaded.seedColor;
      notifyListeners();
    } catch (_) {
      // 忽略读取异常，保持默认主题
    }
  }

  /// 切换主题模式（浅色 / 深色 / 自动）并持久化
  void setThemeMode(ThemeMode mode) {
    if (_themeMode == mode) return;
    _themeMode = mode;
    notifyListeners();
    unawaited(_persist());
  }

  /// 更改主题种子配色并持久化
  void setSeedColor(Color color) {
    if (_seedColor.toARGB32() == color.toARGB32()) return;
    _seedColor = color;
    notifyListeners();
    unawaited(_persist());
  }

  /// 恢复默认主题配色
  void resetSeedColor() {
    setSeedColor(ThemePreferences.defaultSeedColor);
  }

  Future<void> _persist() {
    final prefs = preferencesService;
    if (prefs == null) return Future<void>.value();
    _saveChain = _saveChain.then((_) async {
      try {
        await prefs.saveThemePreferences(
          ThemePreferences(themeMode: _themeMode, seedColor: _seedColor),
        );
      } catch (_) {}
    });
    return _saveChain;
  }
}
