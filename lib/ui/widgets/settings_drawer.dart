import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../controllers/theme_controller.dart';
import '../../controllers/workbench_controller.dart';
import '../../lyrics/lyric_serializer.dart';
import '../../services/auto_tag_pipeline.dart';
import '../../services/filename_parser.dart';
import '../../services/tag_repository.dart';
import '../../services/update_check_service.dart';
import '../../services/update_checker.dart';
import '../app_fonts.dart';
import 'filename_pattern_dialog.dart';
import 'info_icon.dart';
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
                          Text('设置', style: textTheme.titleMedium),
                          const Spacer(),
                          IconButton(
                            tooltip: '关闭',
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
                          Row(
                            children: [
                              Text(
                                '歌词格式',
                                style: textTheme.titleSmall?.copyWith(
                                  color: scheme.primary,
                                ),
                              ),
                              const SizedBox(width: 4),
                              const InfoIcon(
                                '标准行级 LRC：通用行级时间轴，兼容绝大多数播放器\n'
                                '增强型逐字 LRC：行内嵌逐字时间戳，支持逐字高亮播放器\n'
                                'awlrc 格式：保留标准 LRC 正文并附带逐字扩展，部分播放器不支持',
                              ),
                            ],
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
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              Text(
                                '歌词写入位置',
                                style: textTheme.titleSmall?.copyWith(
                                  color: scheme.primary,
                                ),
                              ),
                              const SizedBox(width: 4),
                              const InfoIcon(
                                '仅写入内嵌标签：直接写入音频标签，不生成外部文件\n'
                                '仅写入同名 .lrc 文件：写入同目录同名 .lrc，保留原有内嵌歌词\n'
                                '同时写入内嵌标签与 .lrc 文件：两处同步写入',
                              ),
                            ],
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
                          const SizedBox(height: 16),
                          Text(
                            '歌词选项',
                            style: textTheme.titleSmall?.copyWith(
                              color: scheme.primary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Row(
                              children: [
                                Flexible(child: Text('合并翻译歌词')),
                                SizedBox(width: 4),
                                InfoIcon('启用后将在外语歌词中附带中文翻译'),
                              ],
                            ),
                            value: config.includeTranslation,
                            onChanged: disabled
                                ? null
                                : controller.updateIncludeTranslation,
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Row(
                              children: [
                                Flexible(child: Text('合并罗马音')),
                                SizedBox(width: 4),
                                InfoIcon('启用后将在日、韩语歌词中附带罗马音注音'),
                              ],
                            ),
                            value: config.includeRomaji,
                            onChanged: disabled
                                ? null
                                : controller.updateIncludeRomaji,
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Row(
                              children: [
                                Flexible(child: Text('过滤歌词元信息')),
                                SizedBox(width: 4),
                                InfoIcon('自动剔除歌词首尾的词曲制作信息、版权声明及纯音乐提示'),
                              ],
                            ),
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
                          const SizedBox(height: 4),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Row(
                              children: [
                                Flexible(child: Text('列表显示封面缩略图')),
                                SizedBox(width: 4),
                                InfoIcon('左侧列表默认使用低内存缩略图\n关闭后仅在选中歌曲时加载封面'),
                              ],
                            ),
                            value: config.showListCoverThumbnails,
                            onChanged: disabled
                                ? null
                                : controller.updateShowListCoverThumbnails,
                          ),
                          const SizedBox(height: 16),
                          const Divider(),
                          const SizedBox(height: 16),
                          _buildFilenameRulesSection(
                            context,
                            config: config,
                            disabled: disabled,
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
                          const SizedBox(height: 4),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Row(
                              children: [
                                Flexible(child: Text('覆盖已有标签')),
                                SizedBox(width: 4),
                                InfoIcon(
                                  '关闭时仅补全缺失字段，保留原有内容\n'
                                  '启用后执行自动补全会替换已有的标题、艺术家、专辑、封面与歌词\n'
                                  '请谨慎启用该选项',
                                ),
                              ],
                            ),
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
                                      '已启用 "覆盖已有标签"，执行自动补全时会替换已有的标题、艺术家、专辑、封面与歌词',
                                      style: textTheme.bodySmall?.copyWith(
                                        color: scheme.onErrorContainer,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          const SizedBox(height: 20),
                          const Divider(),
                          const SizedBox(height: 14),
                          Text(
                            '快捷键',
                            style: textTheme.titleSmall?.copyWith(
                              color: scheme.primary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          _shortcutRow(context, 'Ctrl + S', '保存当前歌曲'),
                          _shortcutRow(context, 'Ctrl + Shift + S', '保存全部修改'),
                          _shortcutRow(context, 'Ctrl + F', '聚焦歌曲搜索框'),
                          _shortcutRow(context, 'Ctrl + Enter', '单曲匹配并预览'),
                          _shortcutRow(context, 'Alt + ↑ / ↓', '切换上一首 / 下一首'),
                          _shortcutRow(context, 'Ctrl + A', '全选当前列表'),
                          _shortcutRow(context, 'Delete', '从列表移除所选歌曲'),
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
                                '共 ${TagRepository.formatSpecs.length} 种格式，部分附属标签仅支持读取',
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
                                                '写入: ${spec.primaryWritableTag}',
                                                style: textTheme.bodySmall,
                                              ),
                                              if (spec.readOnlyTags.isNotEmpty)
                                                Text(
                                                  '只读附属: ${spec.readOnlyTags.join(' / ')}',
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

  Widget _buildFilenameRulesSection(
    BuildContext context, {
    required AutoTagConfig config,
    required bool disabled,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final templates = config.filenameTemplates;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '文件名解析格式',
              style: textTheme.titleSmall?.copyWith(color: scheme.primary),
            ),
            const SizedBox(width: 4),
            const InfoIcon(
              '当标题或艺术家标签缺失时，按自定义规则或正则表达式解析文件名\n'
              '未命中时自动回退内置 "艺术家 - 标题" 规则'
              '该功能适用于拥有统一命名音乐库的情况下',
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (templates.isNotEmpty) ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final tpl in templates)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 280),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: FilenameTemplateParser.isRegexPattern(tpl)
                          ? scheme.secondaryContainer.withValues(alpha: 0.65)
                          : scheme.primaryContainer.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      FilenameTemplateParser.formatReadable(tpl),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: FilenameTemplateParser.isRegexPattern(tpl)
                          ? AppFonts.monoStyle(
                              textTheme.labelSmall?.copyWith(
                                color: scheme.onSecondaryContainer,
                                fontWeight: FontWeight.w600,
                              ),
                            )
                          : textTheme.labelSmall?.copyWith(
                              color: scheme.onPrimaryContainer,
                              fontWeight: FontWeight.w600,
                            ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: disabled
                ? null
                : () => showFilenamePatternDialog(
                    context,
                    controller: controller,
                  ),
            icon: const Icon(Icons.extension_outlined, size: 17),
            label: Text(
              templates.isEmpty ? '配置自定义格式' : '管理自定义格式 (${templates.length})',
            ),
          ),
        ),
      ],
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
        Row(
          children: [
            Text(
              '专辑封面压缩',
              style: textTheme.titleSmall?.copyWith(color: scheme.primary),
            ),
            const SizedBox(width: 4),
            const InfoIcon('超出限制时自动等比缩小并按需转为 JPEG 压缩\n作用于网络获取、本地选图、拖入及压缩封面'),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: Text('最大分辨率', style: textTheme.bodyMedium)),
            if (isCustomDim)
              TextButton(
                onPressed: disabled
                    ? null
                    : () => _promptCustomCoverNumber(
                        context,
                        title: '自定义封面最大分辨率',
                        label: '最大边长 (128-4096)',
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
                      label: '最大边长 (128-4096)',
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
            const DropdownMenuItem(value: 0, child: Text('不限制 (保持原图)')),
            const DropdownMenuItem(value: 500, child: Text('500 × 500 px')),
            const DropdownMenuItem(
              value: 800,
              child: Text('800 × 800 px (推荐)'),
            ),
            const DropdownMenuItem(value: 1000, child: Text('1000 × 1000 px')),
            const DropdownMenuItem(value: 1200, child: Text('1200 × 1200 px')),
            DropdownMenuItem(
              value: _customSentinel,
              child: Text(
                isCustomDim
                    ? '自定义 ($currentDim × $currentDim px)'
                    : '自定义分辨率...',
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: Text('最大文件大小', style: textTheme.bodyMedium)),
            if (isCustomSize)
              TextButton(
                onPressed: disabled
                    ? null
                    : () => _promptCustomCoverNumber(
                        context,
                        title: '自定义封面最大文件大小',
                        label: '最大文件大小 (32-20480)',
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
                      title: '自定义封面最大文件大小',
                      label: '最大文件大小 (32-20480)',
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
            const DropdownMenuItem(value: 0, child: Text('不限制')),
            const DropdownMenuItem(value: 200, child: Text('200 KB')),
            const DropdownMenuItem(value: 500, child: Text('500 KB (推荐)')),
            const DropdownMenuItem(value: 1024, child: Text('1 MB (1024 KB)')),
            DropdownMenuItem(
              value: _customSentinel,
              child: Text(
                isCustomSize ? '自定义 ($currentSizeKb KB)' : '自定义大小...',
              ),
            ),
          ],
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
              title: const Row(
                children: [
                  Flexible(child: Text('自动检查更新')),
                  SizedBox(width: 4),
                  InfoIcon('启用后将在启动应用时静默检查更新'),
                ],
              ),
              value: autoCheck,
              onChanged: widget.controller.updateAutoCheckUpdates,
            );
          },
        ),
      ],
    );
  }
}
