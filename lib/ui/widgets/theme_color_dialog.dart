import 'package:material_ui/material_ui.dart';

import '../../controllers/theme_controller.dart';
import '../../services/preferences_service.dart';

/// 弹出「自定义主题颜色」对话框（参考 myune_music_media：实时预览卡片 + 彩虹色相滑块 + 快捷预设）
Future<void> showThemeColorPickerDialog(
  BuildContext context,
  ThemeController themeController,
) {
  return showDialog<void>(
    context: context,
    builder: (_) => _ThemeColorDialog(themeController: themeController),
  );
}

class _ThemeColorDialog extends StatefulWidget {
  final ThemeController themeController;

  const _ThemeColorDialog({required this.themeController});

  @override
  State<_ThemeColorDialog> createState() => _ThemeColorDialogState();
}

class _ThemeColorDialogState extends State<_ThemeColorDialog> {
  static const List<(String label, Color color)> _presets = [
    ('默认靛蓝', ThemePreferences.defaultSeedColor),
    ('翠绿', Color(0xFF2E9E6B)),
    ('晴空蓝', Color(0xFF2B8CE5)),
    ('紫罗兰', Color(0xFF7B5CE6)),
    ('玫瑰红', Color(0xFFD94B72)),
    ('琥珀橙', Color(0xFFE08A2E)),
  ];

  late final ValueNotifier<double> _hueNotifier;

  /// 记录是否选中了精确预设色（拖动滑块时清空，改用 HSV 色相还原）
  Color? _exactPresetColor;

  @override
  void initState() {
    super.initState();
    final current = widget.themeController.seedColor;
    _hueNotifier = ValueNotifier<double>(HSVColor.fromColor(current).hue);
    for (final preset in _presets) {
      if (preset.$2.toARGB32() == current.toARGB32()) {
        _exactPresetColor = preset.$2;
        break;
      }
    }
  }

  @override
  void dispose() {
    _hueNotifier.dispose();
    super.dispose();
  }

  Color _colorFromHue(double hue, {double value = 0.85}) {
    return HSVColor.fromAHSV(1.0, hue, 0.7, value).toColor();
  }

  Color _effectiveColor(double hue) {
    return _exactPresetColor ?? _colorFromHue(hue, value: 0.9);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AlertDialog(
      title: const Text('自定义主题颜色'),
      content: SizedBox(
        width: 340,
        child: ValueListenableBuilder<double>(
          valueListenable: _hueNotifier,
          builder: (context, currentHue, _) {
            final previewColor = _effectiveColor(currentHue);
            final previewScheme = ColorScheme.fromSeed(
              seedColor: previewColor,
              brightness: Theme.of(context).brightness,
            );

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 实时效果预览卡片
                Card(
                  elevation: 0,
                  color: previewScheme.surfaceContainerLow,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: previewScheme.outlineVariant.withValues(
                        alpha: 0.7,
                      ),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 4,
                                  height: 16,
                                  decoration: BoxDecoration(
                                    color: previewScheme.primary,
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '效果预览',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: previewScheme.onSurface,
                                  ),
                                ),
                              ],
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: previewScheme.primaryContainer,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '${currentHue.round()}°',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: previewScheme.onPrimaryContainer,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Text(
                          '这代表了当前颜色下文本与按钮的搭配效果',
                          style: TextStyle(
                            fontSize: 13,
                            color: previewScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              onPressed: () {},
                              style: TextButton.styleFrom(
                                foregroundColor: previewScheme.primary,
                              ),
                              child: const Text('次要按钮'),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              onPressed: () {},
                              style: FilledButton.styleFrom(
                                backgroundColor: previewScheme.primary,
                                foregroundColor: previewScheme.onPrimary,
                              ),
                              child: const Text('主要动作'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                // 快捷预设配色
                const Padding(
                  padding: EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(
                    '常用配色',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: _presets.map((preset) {
                    final (label, color) = preset;
                    final selected =
                        _exactPresetColor?.toARGB32() == color.toARGB32();
                    return Tooltip(
                      message: label,
                      child: InkWell(
                        mouseCursor: SystemMouseCursors.click,
                        borderRadius: BorderRadius.circular(18),
                        onTap: () {
                          _exactPresetColor = color;
                          final presetHue = HSVColor.fromColor(color).hue;
                          if (_hueNotifier.value == presetHue) {
                            setState(() {});
                          } else {
                            _hueNotifier.value = presetHue;
                          }
                        },
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: selected
                                  ? Theme.of(context).colorScheme.onSurface
                                  : Colors.transparent,
                              width: 2,
                            ),
                          ),
                          child: selected
                              ? const Icon(
                                  Icons.check,
                                  size: 16,
                                  color: Colors.white,
                                )
                              : null,
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 18),
                // 色相彩虹滑块
                const Padding(
                  padding: EdgeInsets.only(left: 4, bottom: 6),
                  child: Text(
                    '调整色相',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                ),
                Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      height: 12,
                      margin: const EdgeInsets.symmetric(horizontal: 18),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        gradient: LinearGradient(
                          colors: List.generate(7, (index) {
                            final hue = index * 60.0;
                            return HSVColor.fromAHSV(
                              1.0,
                              hue,
                              isDark ? 0.6 : 0.45,
                              isDark ? 0.75 : 0.85,
                            ).toColor();
                          }),
                        ),
                      ),
                    ),
                    Theme(
                      data: Theme.of(context).copyWith(
                        sliderTheme: SliderThemeData(
                          trackHeight: 12,
                          activeTrackColor: Colors.transparent,
                          inactiveTrackColor: Colors.transparent,
                          thumbColor: HSVColor.fromAHSV(
                            1.0,
                            currentHue,
                            0.8,
                            0.9,
                          ).toColor(),
                          overlayColor: HSVColor.fromAHSV(
                            0.2,
                            currentHue,
                            0.8,
                            0.9,
                          ).toColor(),
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 10,
                            elevation: 3,
                          ),
                        ),
                      ),
                      child: Slider(
                        value: currentHue,
                        min: 0.0,
                        max: 360.0,
                        onChanged: (newValue) {
                          _exactPresetColor = null;
                          _hueNotifier.value = newValue;
                        },
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            _exactPresetColor = ThemePreferences.defaultSeedColor;
            final defaultHue = HSVColor.fromColor(
              ThemePreferences.defaultSeedColor,
            ).hue;
            if (_hueNotifier.value == defaultHue) {
              setState(() {});
            } else {
              _hueNotifier.value = defaultHue;
            }
          },
          child: const Text('恢复默认'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final finalColor =
                _exactPresetColor ?? _colorFromHue(_hueNotifier.value);
            widget.themeController.setSeedColor(finalColor);
            Navigator.of(context).pop();
          },
          child: const Text('应用主题'),
        ),
      ],
    );
  }
}
