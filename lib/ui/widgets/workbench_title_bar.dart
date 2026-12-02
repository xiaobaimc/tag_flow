import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../../controllers/workbench_controller.dart';

/// 与现有 AppBar 融合的一体化自绘标题栏：
/// 左侧应用图标与标题（可拖动）、中间弹性拖动区（支持双击最大化）、右侧工作台快捷操作 + Windows 11 风格窗口控制三键
class WorkbenchTitleBar extends StatefulWidget implements PreferredSizeWidget {
  static const double barHeight = 48.0;

  final WorkbenchController controller;
  final VoidCallback onPickFolder;
  final VoidCallback onPickFiles;
  final VoidCallback onOpenSettings;
  final VoidCallback onRequestClose;

  const WorkbenchTitleBar({
    super.key,
    required this.controller,
    required this.onPickFolder,
    required this.onPickFiles,
    required this.onOpenSettings,
    required this.onRequestClose,
  });

  @override
  Size get preferredSize => const Size.fromHeight(barHeight + 1);

  @override
  State<WorkbenchTitleBar> createState() => _WorkbenchTitleBarState();
}

class _WorkbenchTitleBarState extends State<WorkbenchTitleBar> {
  ListenerId? _listenerId;
  bool _isMaximized = false;

  bool get _isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  Window? _currentWindow() {
    if (!_isDesktop) return null;
    try {
      return WindowManager.instance.getCurrent();
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    final window = _currentWindow();
    if (window != null) {
      try {
        _isMaximized = window.isMaximized;
        _listenerId = WindowManager.instance.addListener(_onWindowEvent);
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    final id = _listenerId;
    if (id != null) {
      try {
        WindowManager.instance.removeListener(id);
      } catch (_) {}
    }
    super.dispose();
  }

  void _onWindowEvent(WindowEvent event) {
    if (event is WindowMaximizedEvent || event is WindowRestoredEvent) {
      final maximized = _currentWindow()?.isMaximized ?? false;
      if (maximized != _isMaximized && mounted) {
        setState(() => _isMaximized = maximized);
      }
    }
  }

  void _toggleMaximize() {
    final window = _currentWindow();
    if (window == null) return;
    try {
      if (window.isMaximized) {
        window.unmaximize();
      } else {
        window.maximize();
      }
    } catch (_) {}
  }

  void _minimize() {
    final window = _currentWindow();
    if (window == null) return;
    try {
      if (window.isMinimized) {
        window.restore();
      } else {
        window.minimize();
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final brightness = theme.brightness;
    final controller = widget.controller;
    final isGlobalBusy = controller.isGlobalBusy;
    final unsavedCount = controller.unsavedCount;

    return Material(
      color: scheme.surface,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: WorkbenchTitleBar.barHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 左侧品牌标题区（支持拖动与双击最大化）
                DragToMoveArea(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 14, right: 12),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Image.asset(
                          'assets/icons/app_icon.png',
                          width: 26,
                          height: 26,
                          filterQuality: FilterQuality.medium,
                          errorBuilder: (_, _, _) => Icon(
                            Icons.library_music_rounded,
                            size: 22,
                            color: scheme.primary,
                          ),
                        ),
                        const SizedBox(width: 9),
                        Text(
                          'Tag Flow',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurface,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // 中间弹性空白区（完整支持拖动窗口与双击最大化/还原）
                // 避免在 Debug 模式 --track-widget-creation 下对外部包 DragToMoveArea 触发 const 构造体编译器异常
                // ignore: prefer_const_constructors
                Expanded(
                  // ignore: prefer_const_constructors
                  child: DragToMoveArea(child: const SizedBox.expand()),
                ),

                // 工作台核心操作按钮区
                Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton.icon(
                        onPressed: isGlobalBusy ? null : widget.onPickFolder,
                        icon: const Icon(Icons.folder_open_outlined, size: 17),
                        label: const Text('导入文件夹'),
                      ),
                      TextButton.icon(
                        onPressed: isGlobalBusy ? null : widget.onPickFiles,
                        icon: const Icon(Icons.audio_file_outlined, size: 17),
                        label: const Text('导入文件'),
                      ),
                      if (unsavedCount > 0) ...[
                        const SizedBox(width: 4),
                        Tooltip(
                          message: '保存所有未保存修改 (Ctrl+Shift+S)',
                          child: FilledButton.tonalIcon(
                            onPressed: isGlobalBusy
                                ? null
                                : () => controller.saveAllUnsavedTracks(),
                            icon: const Icon(Icons.save_alt_rounded, size: 16),
                            label: Text('保存全部 ($unsavedCount)'),
                          ),
                        ),
                      ],
                      const SizedBox(width: 6),
                      if (controller.isAutoTagging)
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: scheme.error,
                            foregroundColor: scheme.onError,
                          ),
                          onPressed: controller.cancelRequested
                              ? null
                              : controller.cancelAutoComplete,
                          icon: const Icon(
                            Icons.stop_circle_outlined,
                            size: 17,
                          ),
                          label: Text(
                            controller.cancelRequested ? '正在停止...' : '停止补全',
                          ),
                        )
                      else
                        FilledButton.icon(
                          onPressed:
                              (controller.isBusy || controller.tracks.isEmpty)
                              ? null
                              : controller.runAutoCompleteAll,
                          icon: const Icon(
                            Icons.auto_fix_high_outlined,
                            size: 17,
                          ),
                          label: const Text('一键自动补全'),
                        ),
                      const SizedBox(width: 4),
                      ValueListenableBuilder(
                        valueListenable: controller.configNotifier,
                        builder: (context, config, _) {
                          return Tooltip(
                            message: config.overwriteExisting
                                ? '设置（注意：已开启「覆盖已有标签」）'
                                : '匹配与写入设置',
                            child: IconButton(
                              onPressed: widget.onOpenSettings,
                              icon: Badge(
                                isLabelVisible: config.overwriteExisting,
                                backgroundColor: scheme.error,
                                label: const Text('覆'),
                                child: const Icon(
                                  Icons.settings_outlined,
                                  size: 20,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),

                // 分隔线与系统窗口控制按钮（Windows / Linux）
                if (_isDesktop && !Platform.isMacOS) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 14,
                    ),
                    child: VerticalDivider(
                      width: 1,
                      thickness: 1,
                      color: scheme.outlineVariant.withValues(alpha: 0.7),
                    ),
                  ),
                  SizedBox(
                    height: WorkbenchTitleBar.barHeight,
                    child: WindowCaptionButton.minimize(
                      brightness: brightness,
                      onPressed: _minimize,
                    ),
                  ),
                  MaximizeButtonArea(
                    child: SizedBox(
                      height: WorkbenchTitleBar.barHeight,
                      child: _isMaximized
                          ? WindowCaptionButton.unmaximize(
                              brightness: brightness,
                              onPressed: _toggleMaximize,
                            )
                          : WindowCaptionButton.maximize(
                              brightness: brightness,
                              onPressed: _toggleMaximize,
                            ),
                    ),
                  ),
                  SizedBox(
                    height: WorkbenchTitleBar.barHeight,
                    child: WindowCaptionButton.close(
                      brightness: brightness,
                      onPressed: widget.onRequestClose,
                    ),
                  ),
                ] else
                  const SizedBox(width: 8),
              ],
            ),
          ),
          const Divider(),
        ],
      ),
    );
  }
}
