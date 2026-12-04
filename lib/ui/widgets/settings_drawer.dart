import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../controllers/theme_controller.dart';
import '../../controllers/workbench_controller.dart';
import '../../lyrics/lyric_serializer.dart';
import '../../services/auto_tag_pipeline.dart';
import '../../services/tag_repository.dart';
import '../../services/update_check_service.dart';
import '../../services/update_checker.dart';
import '../app_fonts.dart';
import 'theme_color_dialog.dart';
import 'update_dialog.dart';

/// 右侧设置抽屉：收纳外观个性化与全局歌词、覆盖写入策略配置
class SettingsDrawer extends StatelessWidget {
  final WorkbenchController controller;
  final ThemeController? themeController;

  const SettingsDrawer({
    super.key,
    required this.controller,
    this.themeController,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Drawer(
      width: 340,
      child: ValueListenableBuilder(
        valueListenable: controller.configNotifier,
        builder: (context, config, _) {
          return ValueListenableBuilder(
            valueListenable: controller.statusNotifier,
            builder: (context, status, _) {
              final disabled = status.isGlobalBusy;
              return SafeArea(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
                      child: Row(
                        children: [
                          Icon(Icons.tune_outlined, color: scheme.primary),
                          const SizedBox(width: 10),
                          Text('匹配与写入设置', style: textTheme.titleMedium),
                          const Spacer(),
                          IconButton(
                            tooltip: '关闭设置',
                            onPressed: () => Navigator.of(context).maybePop(),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                    ),
                    const Divider(),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.all(20),
                        children: [
                          if (themeController != null) ...[
                            _buildAppearanceSection(context, themeController!),
                            const SizedBox(height: 16),
                            const Divider(),
                            const SizedBox(height: 16),
                          ],
                          Text(
                            '歌词格式',
                            style: textTheme.titleSmall?.copyWith(
                              color: scheme.primary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          DropdownButtonFormField<EmbeddedLyricFormat>(
                            initialValue: config.lyricFormat,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                            ),
                            onChanged: disabled
                                ? null
                                : (value) {
                                    if (value != null) {
                                      controller.updateLyricFormat(value);
                                    }
                                  },
                            items: EmbeddedLyricFormat.values
                                .map(
                                  (fmt) => DropdownMenuItem(
                                    value: fmt,
                                    child: Text(
                                      fmt.displayName,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _formatDescription(config.lyricFormat),
                            style: textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 18),
                          Text(
                            '歌词写入位置',
                            style: textTheme.titleSmall?.copyWith(
                              color: scheme.primary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          DropdownButtonFormField<LyricSaveTarget>(
                            initialValue: config.lyricSaveTarget,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                            ),
                            onChanged: disabled
                                ? null
                                : (value) {
                                    if (value != null) {
                                      controller.updateLyricSaveTarget(value);
                                    }
                                  },
                            items: LyricSaveTarget.values
                                .map(
                                  (target) => DropdownMenuItem(
                                    value: target,
                                    child: Text(
                                      target.displayName,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _saveTargetDescription(config.lyricSaveTarget),
                            style: textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 20),
                          Text(
                            '歌词附加选项',
                            style: textTheme.titleSmall?.copyWith(
                              color: scheme.primary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('合并翻译歌词'),
                            subtitle: const Text('外语歌曲自动附带中文翻译行'),
                            value: config.includeTranslation,
                            onChanged: disabled
                                ? null
                                : controller.updateIncludeTranslation,
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('合并罗马音'),
                            subtitle: const Text('日/韩语歌曲附带罗马音标注'),
                            value: config.includeRomaji,
                            onChanged: disabled
                                ? null
                                : controller.updateIncludeRomaji,
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('过滤歌词元信息'),
                            subtitle: const Text('自动剔除词曲、编曲、版权声明等头尾行'),
                            value: config.filterLyricMetadata,
                            onChanged: disabled
                                ? null
                                : controller.updateFilterLyricMetadata,
                          ),
                          const SizedBox(height: 16),
                          const Divider(),
                          const SizedBox(height: 16),
                          _buildCoverCompressionSection(
                            context,
                            config: config,
                            disabled: disabled,
                          ),
                          const SizedBox(height: 16),
                          const Divider(),
                          const SizedBox(height: 16),
                          Text(
                            '显示与内存',
                            style: textTheme.titleSmall?.copyWith(
                              color: scheme.primary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('列表显示封面缩略图'),
                            subtitle: const Text(
                              '左侧列表默认使用低内存缩略图；关闭后仅在选中曲目时加载封面',
                            ),
                            value: config.showListCoverThumbnails,
                            onChanged: disabled
                                ? null
                                : controller.updateShowListCoverThumbnails,
                          ),
                          const SizedBox(height: 16),
                          const Divider(),
                          const SizedBox(height: 16),
                          Text(
                            '批量写入策略',
                            style: textTheme.titleSmall?.copyWith(
                              color: scheme.primary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('覆盖已有标签'),
                            subtitle: const Text('关闭时仅补全缺失字段，保留原有内容'),
                            value: config.overwriteExisting,
                            onChanged: disabled
                                ? null
                                : controller.updateOverwriteExisting,
                          ),
                          if (config.overwriteExisting) ...[
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: scheme.errorContainer.withValues(
                                  alpha: 0.45,
                                ),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: scheme.error.withValues(alpha: 0.5),
                                ),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(
                                    Icons.warning_amber_rounded,
                                    size: 18,
                                    color: scheme.error,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      '当前已开启「覆盖已有标签」，执行一键自动补全时会替换音频中已存在的标题、艺术家、专辑、封面与歌词。',
                                      style: textTheme.bodySmall?.copyWith(
                                        color: scheme.onErrorContainer,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          const SizedBox(height: 24),
                          const Divider(),
                          const SizedBox(height: 14),
                          Text(
                            '快捷键一览',
                            style: textTheme.titleSmall?.copyWith(
                              color: scheme.primary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          _shortcutRow(context, 'Ctrl + S', '保存当前曲目'),
                          _shortcutRow(context, 'Ctrl + Shift + S', '保存全部修改'),
                          _shortcutRow(context, 'Ctrl + F', '聚焦曲目搜索框'),
                          _shortcutRow(context, 'Ctrl + Enter', '单曲匹配并预览'),
                          _shortcutRow(context, 'Alt + ↑ / ↓', '切换上 / 下一首'),
                          _shortcutRow(context, 'Ctrl + A', '全选当前筛选列表'),
                          _shortcutRow(context, 'Delete', '从列表移除所选曲目'),
                          _shortcutRow(
                            context,
                            'Ctrl / Shift + 点击',
                            '列表多选批量编辑',
                          ),
                          const SizedBox(height: 16),
                          const Divider(),
                          const SizedBox(height: 8),
                          Theme(
                            data: Theme.of(context)
                                .copyWith(dividerColor: Colors.transparent),
                            child: ExpansionTile(
                              tilePadding: EdgeInsets.zero,
                              title: Text(
                                '支持的音频格式',
                                style: textTheme.titleSmall?.copyWith(
                                  color: scheme.primary,
                                ),
                              ),
                              subtitle: Text(
                                '共 ${TagRepository.formatSpecs.length} 种格式，部分不支持写入',
                                style: textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              children: [
                                const SizedBox(height: 4),
                                for (final spec in TagRepository.formatSpecs)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        SizedBox(
                                          width: 112,
                                          child: Text(
                                            spec.extensions.join(' '),
                                            style: AppFonts.monoStyle(
                                              textTheme.labelSmall,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                '写入：${spec.primaryWritableTag}',
                                                style: textTheme.bodySmall,
                                              ),
                                              if (spec.readOnlyTags.isNotEmpty)
                                                Text(
                                                  '只读附属：${spec.readOnlyTags.join(' / ')}（仅读取不写入）',
                                                  style: textTheme.labelSmall
                                                      ?.copyWith(
                                                        color: scheme.tertiary,
                                                      ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Divider(),
                          const SizedBox(height: 16),
                          _UpdateSettingsSection(controller: controller),
                          const SizedBox(height: 12),
                          const Divider(),
                          const SizedBox(height: 8),
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              Icons.description_outlined,
                              color: scheme.primary,
                            ),
                            title: Text(
                              '开源许可证',
                              style: textTheme.titleSmall?.copyWith(
                                color: scheme.primary,
                              ),
                            ),
                            subtitle: Text(
                              'Apache License 2.0 · 查看第三方开源许可',
                              style: textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            trailing: const Icon(
                              Icons.chevron_right_rounded,
                              size: 20,
                            ),
                            onTap: () => showLicensePage(
                              context: context,
                              applicationName: 'Tag Flow',
                              applicationVersion: appVersion,
                              applicationIcon: Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Image.asset(
                                  'assets/icons/app_icon.png',
                                  width: 48,
                                  height: 48,
                                  filterQuality: FilterQuality.medium,
                                ),
                              ),
                              applicationLegalese: 'Apache License 2.0',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildAppearanceSection(
    BuildContext context,
    ThemeController themeCtrl,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return ListenableBuilder(
      listenable: themeCtrl,
      builder: (context, _) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '外观与个性化',
              style: textTheme.titleSmall?.copyWith(color: scheme.primary),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('主题模式', style: textTheme.bodyMedium),
                SegmentedButton<ThemeMode>(
                  style: ButtonStyle(
                    padding: WidgetStateProperty.all(
                      const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    visualDensity: VisualDensity.compact,
                    minimumSize: WidgetStateProperty.all(const Size(0, 32)),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  segments: const [
                    ButtonSegment(value: ThemeMode.light, label: Text('浅色')),
                    ButtonSegment(value: ThemeMode.dark, label: Text('深色')),
                    ButtonSegment(value: ThemeMode.system, label: Text('自动')),
                  ],
                  selected: {themeCtrl.themeMode},
                  onSelectionChanged: (newSelection) {
                    if (newSelection.isNotEmpty) {
                      themeCtrl.setThemeMode(newSelection.first);
                    }
                  },
                  showSelectedIcon: false,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('主题配色', style: textTheme.bodyMedium),
                    const SizedBox(width: 8),
                    Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        color: themeCtrl.seedColor,
                        shape: BoxShape.circle,
                        border: Border.all(color: scheme.outlineVariant),
                      ),
                    ),
                  ],
                ),
                FilledButton.tonalIcon(
                  onPressed: () =>
                      showThemeColorPickerDialog(context, themeCtrl),
                  icon: const Icon(Icons.palette_outlined, size: 17),
                  label: const Text('选择颜色'),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  static const List<int> _dimensionPresets = [0, 500, 800, 1000, 1200];
  static const List<int> _sizeKbPresets = [0, 200, 500, 1024];
  static const int _customSentinel = -1;

  Widget _buildCoverCompressionSection(
    BuildContext context, {
    required AutoTagConfig config,
    required bool disabled,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final currentDim = config.coverMaxDimension ?? 0;
    final isCustomDim = !_dimensionPresets.contains(currentDim);
    final dimDropdownValue = isCustomDim ? _customSentinel : currentDim;

    final currentSizeKb = config.coverMaxSizeKb ?? 0;
    final isCustomSize = !_sizeKbPresets.contains(currentSizeKb);
    final sizeDropdownValue = isCustomSize ? _customSentinel : currentSizeKb;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '专辑封面压缩',
          style: textTheme.titleSmall?.copyWith(color: scheme.primary),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: Text('最大分辨率', style: textTheme.bodyMedium),
            ),
            if (isCustomDim)
              TextButton(
                onPressed: disabled
                    ? null
                    : () => _promptCustomCoverNumber(
                        context,
                        title: '自定义封面最大分辨率',
                        label: '最大边长（像素，128~4096）',
                        unit: 'px',
                        min: 128,
                        max: 4096,
                        initialValue: currentDim,
                        onConfirm: controller.updateCoverMaxDimension,
                      ),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                child: const Text('修改'),
              ),
          ],
        ),
        const SizedBox(height: 6),
        DropdownButtonFormField<int>(
          key: ValueKey('cover_dim_$currentDim'),
          initialValue: dimDropdownValue,
          isExpanded: true,
          decoration: const InputDecoration(
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
          onChanged: disabled
              ? null
              : (value) async {
                  if (value == null) return;
                  if (value == _customSentinel) {
                    await _promptCustomCoverNumber(
                      context,
                      title: '自定义封面最大分辨率',
                      label: '最大边长（像素，128~4096）',
                      unit: 'px',
                      min: 128,
                      max: 4096,
                      initialValue: currentDim > 0 ? currentDim : 800,
                      onConfirm: controller.updateCoverMaxDimension,
                    );
                  } else {
                    controller.updateCoverMaxDimension(
                      value == 0 ? null : value,
                    );
                  }
                },
          items: [
            const DropdownMenuItem(value: 0, child: Text('不限制（保持原图分辨率）')),
            const DropdownMenuItem(value: 500, child: Text('500 × 500 px')),
            const DropdownMenuItem(
              value: 800,
              child: Text('800 × 800 px（推荐）'),
            ),
            const DropdownMenuItem(value: 1000, child: Text('1000 × 1000 px')),
            const DropdownMenuItem(value: 1200, child: Text('1200 × 1200 px')),
            DropdownMenuItem(
              value: _customSentinel,
              child: Text(
                isCustomDim
                    ? '自定义（$currentDim × $currentDim px）'
                    : '自定义分辨率...',
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Text('最大文件大小', style: textTheme.bodyMedium),
            ),
            if (isCustomSize)
              TextButton(
                onPressed: disabled
                    ? null
                    : () => _promptCustomCoverNumber(
                        context,
                        title: '自定义封面最大体积',
                        label: '最大文件体积（KB，32~20480）',
                        unit: 'KB',
                        min: 32,
                        max: 20480,
                        initialValue: currentSizeKb,
                        onConfirm: controller.updateCoverMaxSizeKb,
                      ),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                child: const Text('修改'),
              ),
          ],
        ),
        const SizedBox(height: 6),
        DropdownButtonFormField<int>(
          key: ValueKey('cover_size_$currentSizeKb'),
          initialValue: sizeDropdownValue,
          isExpanded: true,
          decoration: const InputDecoration(
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
          onChanged: disabled
              ? null
              : (value) async {
                  if (value == null) return;
                  if (value == _customSentinel) {
                    await _promptCustomCoverNumber(
                      context,
                      title: '自定义封面最大体积',
                      label: '最大文件体积（KB，32~20480）',
                      unit: 'KB',
                      min: 32,
                      max: 20480,
                      initialValue: currentSizeKb > 0 ? currentSizeKb : 500,
                      onConfirm: controller.updateCoverMaxSizeKb,
                    );
                  } else {
                    controller.updateCoverMaxSizeKb(value == 0 ? null : value);
                  }
                },
          items: [
            const DropdownMenuItem(value: 0, child: Text('不限制体积')),
            const DropdownMenuItem(value: 200, child: Text('200 KB')),
            const DropdownMenuItem(value: 500, child: Text('500 KB（推荐）')),
            const DropdownMenuItem(value: 1024, child: Text('1 MB (1024 KB)')),
            DropdownMenuItem(
              value: _customSentinel,
              child: Text(
                isCustomSize ? '自定义（$currentSizeKb KB）' : '自定义大小...',
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          '超出限制时自动等比缩小并按需转为 JPEG 压缩，作用于联网获取、本地选图、拖入及一键压缩',
          style: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }

  Future<void> _promptCustomCoverNumber(
    BuildContext context, {
    required String title,
    required String label,
    required String unit,
    required int min,
    required int max,
    required int initialValue,
    required void Function(int? value) onConfirm,
  }) async {
    final textCtrl = TextEditingController(text: initialValue.toString());
    final confirmed = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: textCtrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(labelText: label, suffixText: unit),
          onSubmitted: (_) {
            final parsed = int.tryParse(textCtrl.text.trim());
            if (parsed != null && parsed >= min && parsed <= max) {
              Navigator.of(ctx).pop(parsed);
            }
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final parsed = int.tryParse(textCtrl.text.trim());
              if (parsed != null && parsed >= min && parsed <= max) {
                Navigator.of(ctx).pop(parsed);
              }
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
    textCtrl.dispose();
    if (confirmed != null) {
      onConfirm(confirmed);
    }
  }

  static String _formatDescription(EmbeddedLyricFormat format) {
    return switch (format) {
      EmbeddedLyricFormat.standardLrc => '通用行级时间轴格式，兼容绝大多数本地与车载播放器',
      EmbeddedLyricFormat.enhancedLrc => '行内嵌逐字时间戳，支持卡拉 OK 式逐字高亮播放器',
      EmbeddedLyricFormat.awlrc => '兼具标准 LRC 正文与尾部编码后的逐字时间轴格式，部分播放器不支持',
    };
  }

  static String _saveTargetDescription(LyricSaveTarget target) {
    return switch (target) {
      LyricSaveTarget.embeddedOnly => '歌词直接写入音频内置标签，不生成外部文件',
      LyricSaveTarget.lrcFileOnly => '歌词写入同目录同名 .lrc 文件，保留音频文件内原有内嵌歌词',
      LyricSaveTarget.both => '同时写入音频内置标签并生成同目录同名 .lrc 文件',
    };
  }

  static Widget _shortcutRow(BuildContext context, String keys, String desc) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: 0.7),
              ),
            ),
            child: Text(keys, style: AppFonts.monoStyle(textTheme.labelSmall)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              desc,
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _UpdateSettingsSection extends StatefulWidget {
  final WorkbenchController controller;

  const _UpdateSettingsSection({required this.controller});

  @override
  State<_UpdateSettingsSection> createState() => _UpdateSettingsSectionState();
}

class _UpdateSettingsSectionState extends State<_UpdateSettingsSection> {
  bool _isCheckingUpdate = false;
  String _updateStatus = '';
  bool _isUpdateError = false;

  Future<void> _checkForUpdates() async {
    if (_isCheckingUpdate) return;

    setState(() {
      _isCheckingUpdate = true;
      _updateStatus = '正在检查更新...';
      _isUpdateError = false;
    });

    try {
      widget.controller.notifyInfo('正在检查更新...');
      final result = await UpdateChecker.checkForUpdates(appVersion);
      if (!mounted) return;

      switch (result.type) {
        case UpdateCheckResultType.successUpdateAvailable:
          final updateInfo = result.updateInfo!;
          final displayVer = UpdateCheckService.displayVersion(
            updateInfo.latestVersion,
          );
          widget.controller.notifyInfo('发现新版本 $displayVer');
          setState(() {
            _isCheckingUpdate = false;
            _updateStatus = '发现新版本 $displayVer';
            _isUpdateError = false;
          });
          await showUpdateDialog(
            context,
            updateInfo,
            notifications: widget.controller.notifications,
          );
        case UpdateCheckResultType.successNoUpdate:
          widget.controller.notifyInfo('当前已是最新版本');
          setState(() {
            _isCheckingUpdate = false;
            _updateStatus = '当前已是最新版本';
            _isUpdateError = false;
          });
        case UpdateCheckResultType.error:
          final err = result.errorMessage ?? '未知错误';
          widget.controller.notifyError('检查更新失败: $err');
          setState(() {
            _isCheckingUpdate = false;
            _updateStatus = '检查更新失败: $err';
            _isUpdateError = true;
          });
      }
    } catch (e) {
      if (!mounted) return;
      widget.controller.notifyError('检查更新失败: $e');
      setState(() {
        _isCheckingUpdate = false;
        _updateStatus = '检查更新失败: $e';
        _isUpdateError = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '版本与更新',
          style: textTheme.titleSmall?.copyWith(color: scheme.primary),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '当前版本: ${UpdateCheckService.displayVersion(appVersion)}',
              style: textTheme.bodyMedium,
            ),
            FilledButton.tonalIcon(
              onPressed: _isCheckingUpdate ? null : _checkForUpdates,
              icon: _isCheckingUpdate
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.update_rounded, size: 17),
              label: Text(_isCheckingUpdate ? '检查中...' : '检查更新'),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
              ),
            ),
          ],
        ),
        if (_updateStatus.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            _updateStatus,
            style: textTheme.bodySmall?.copyWith(
              color: _isUpdateError ? scheme.error : scheme.primary,
            ),
          ),
        ],
        const SizedBox(height: 6),
        ValueListenableBuilder<bool>(
          valueListenable: widget.controller.autoCheckUpdatesNotifier,
          builder: (context, autoCheck, _) {
            return SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('自动检查更新'),
              subtitle: const Text('启用后将在启动应用时静默检查更新'),
              value: autoCheck,
              onChanged: widget.controller.updateAutoCheckUpdates,
            );
          },
        ),
      ],
    );
  }
}
