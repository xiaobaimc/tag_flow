import 'dart:async';
import 'dart:io';
import 'dart:ui' show ViewFocusEvent, ViewFocusState;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../controllers/theme_controller.dart';
import '../controllers/workbench_controller.dart';
import 'file_picker_filters.dart';
import 'tag_editor_panel.dart';
import 'widgets/batch_edit_panel.dart';
import 'widgets/candidate_picker.dart';
import 'widgets/settings_drawer.dart';
import 'widgets/split_pane.dart';
import 'widgets/toast_overlay.dart';
import 'widgets/track_list_pane.dart';
import 'widgets/workbench_title_bar.dart';

// ---- 全局快捷键 Intent 定义 ----
class _SaveCurrentIntent extends Intent {
  const _SaveCurrentIntent();
}

class _SaveAllIntent extends Intent {
  const _SaveAllIntent();
}

class _FocusSearchIntent extends Intent {
  const _FocusSearchIntent();
}

class _MatchCurrentIntent extends Intent {
  const _MatchCurrentIntent();
}

class _SelectPrevTrackIntent extends Intent {
  const _SelectPrevTrackIntent();
}

class _SelectNextTrackIntent extends Intent {
  const _SelectNextTrackIntent();
}

class _SelectAllTracksIntent extends Intent {
  const _SelectAllTracksIntent();
}

class _RemoveSelectedTracksIntent extends Intent {
  const _RemoveSelectedTracksIntent();
}

class _ConditionalCallbackAction<T extends Intent> extends CallbackAction<T> {
  final bool Function() isEnabledCallback;

  _ConditionalCallbackAction({
    required this.isEnabledCallback,
    required super.onInvoke,
  });

  @override
  bool isEnabled(T intent) => isEnabledCallback();
}

/// Tag Flow 桌面端主工作台
class WorkbenchPage extends StatefulWidget {
  final WorkbenchController controller;
  final ThemeController? themeController;

  const WorkbenchPage({
    super.key,
    required this.controller,
    this.themeController,
  });

  @override
  State<WorkbenchPage> createState() => _WorkbenchPageState();
}

class _WorkbenchPageState extends State<WorkbenchPage>
    with WidgetsBindingObserver {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final FocusNode _workbenchFocusNode = FocusNode(debugLabel: 'WorkbenchRoot');
  final FocusNode _searchFocusNode = FocusNode(debugLabel: 'TrackSearchInput');
  ModalRoute<dynamic>? _route;
  ListenerId? _windowListenerId;
  bool _focusRestoreScheduled = false;

  static const Map<ShortcutActivator, Intent> _shortcuts =
      <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.keyS, control: true):
            _SaveCurrentIntent(),
        SingleActivator(LogicalKeyboardKey.keyS, control: true, shift: true):
            _SaveAllIntent(),
        SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _FocusSearchIntent(),
        SingleActivator(LogicalKeyboardKey.enter, control: true):
            _MatchCurrentIntent(),
        SingleActivator(LogicalKeyboardKey.arrowUp, alt: true):
            _SelectPrevTrackIntent(),
        SingleActivator(LogicalKeyboardKey.arrowDown, alt: true):
            _SelectNextTrackIntent(),
        SingleActivator(LogicalKeyboardKey.keyA, control: true):
            _SelectAllTracksIntent(),
        SingleActivator(LogicalKeyboardKey.delete):
            _RemoveSelectedTracksIntent(),
      };

  bool get _isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  WorkbenchController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addLateKeyEventHandler(_handleFallbackKeyEvent);
    if (_isDesktop) {
      try {
        if (WindowManager.instance.getCurrent() != null) {
          _windowListenerId = WindowManager.instance.addListener(
            _onWindowEvent,
          );
        }
      } catch (_) {
        // 测试环境或非原生桌面宿主下忽略窗口监听初始化异常
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    final id = _windowListenerId;
    if (id != null) {
      try {
        WindowManager.instance.removeListener(id);
      } catch (_) {}
    }
    FocusManager.instance.removeLateKeyEventHandler(_handleFallbackKeyEvent);
    WidgetsBinding.instance.removeObserver(this);
    _workbenchFocusNode.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _scheduleEnsureWorkbenchFocus();
    }
  }

  @override
  void didChangeViewFocus(ViewFocusEvent event) {
    if (event.state == ViewFocusState.focused) {
      _scheduleEnsureWorkbenchFocus();
    }
  }

  void _onWindowEvent(WindowEvent event) {
    if (event is WindowFocusedEvent || event is WindowRestoredEvent) {
      _scheduleEnsureWorkbenchFocus();
    }
  }

  bool get _isWorkbenchActive {
    if (!mounted) return false;
    final route = _route;
    if (route != null && !route.isCurrent) return false;
    if (_scaffoldKey.currentState?.isEndDrawerOpen == true) return false;
    return true;
  }

  /// 桌面端窗口最小化再还原或切出再切回时，Flutter 可能将 primaryFocus 停留在
  /// rootScope / ViewScope（位于本页 Shortcuts 之上），导致页内快捷键全部失效。
  /// 在本轮焦点变更微任务落定后，若工作台子树仍无焦点，则自动恢复到工作台根节点。
  void _scheduleEnsureWorkbenchFocus() {
    if (_focusRestoreScheduled) return;
    _focusRestoreScheduled = true;
    scheduleMicrotask(() {
      _focusRestoreScheduled = false;
      _ensureWorkbenchFocusIfNeeded();
    });
  }

  void _ensureWorkbenchFocusIfNeeded() {
    if (!_isWorkbenchActive) return;
    if (_workbenchFocusNode.hasFocus) return;
    if (!_workbenchFocusNode.canRequestFocus) return;
    _workbenchFocusNode.requestFocus();
  }

  bool get _isEditingText {
    final primaryFocus = FocusManager.instance.primaryFocus;
    final ctx = primaryFocus?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText ||
        ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  bool _canInvokeShortcutIntent(Intent intent) {
    if (!_isWorkbenchActive) return false;
    if (intent is _SelectAllTracksIntent ||
        intent is _RemoveSelectedTracksIntent) {
      return !_isEditingText;
    }
    return true;
  }

  Intent? _matchShortcutIntent(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    for (final entry in _shortcuts.entries) {
      if (entry.key.accepts(event, keyboard)) {
        return entry.value;
      }
    }
    return null;
  }

  void _invokeShortcutIntent(Intent intent) {
    switch (intent) {
      case _SaveCurrentIntent():
        _handleSaveCurrentShortcut();
      case _SaveAllIntent():
        if (controller.unsavedCount > 0) {
          controller.saveAllUnsavedTracks();
        }
      case _FocusSearchIntent():
        if (controller.tracks.isNotEmpty) {
          _searchFocusNode.requestFocus();
        }
      case _MatchCurrentIntent():
        _handleMatchCurrentShortcut();
      case _SelectPrevTrackIntent():
        controller.selectAdjacentTrack(-1);
      case _SelectNextTrackIntent():
        controller.selectAdjacentTrack(1);
      case _SelectAllTracksIntent():
        if (!_isEditingText && controller.tracks.isNotEmpty) {
          controller.selectAllFiltered();
        }
      case _RemoveSelectedTracksIntent():
        if (!_isEditingText && controller.selectedIndices.isNotEmpty) {
          _confirmAndRemoveTracks(Set<int>.from(controller.selectedIndices));
        }
    }
  }

  /// 兜底处理：当 primaryFocus 停留在 rootScope 或本页 Shortcuts 之外的祖先节点时，
  /// 常规 Shortcuts 不会被焦点链遍历到；此处在焦点链未消费该按键后接管并顺便恢复焦点。
  KeyEventResult _handleFallbackKeyEvent(KeyEvent event) {
    if (!_isWorkbenchActive) return KeyEventResult.ignored;
    if (_workbenchFocusNode.hasFocus) return KeyEventResult.ignored;

    final intent = _matchShortcutIntent(event);
    if (intent == null || !_canInvokeShortcutIntent(intent)) {
      return KeyEventResult.ignored;
    }

    _workbenchFocusNode.requestFocus();
    _invokeShortcutIntent(intent);
    return KeyEventResult.handled;
  }

  Future<void> _pickFolder() async {
    final selectedDir = await FilePicker.pickDirectory(dialogTitle: '选择音乐文件夹');
    if (selectedDir != null) {
      await controller.importDirectory(selectedDir.toFilePath());
    }
  }

  Future<void> _pickFiles() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: '选择音频文件',
      type: FileType.custom,
      allowedExtensions: FilePickerFilters.audioExtensions(),
    );
    final paths = files.map((f) => f.path).whereType<String>().toList();
    if (paths.isNotEmpty) {
      await controller.importFiles(paths);
    }
  }

  Future<void> _handleDropFiles(DropDoneDetails details) async {
    if (controller.isGlobalBusy || details.files.isEmpty) return;

    final paths = details.files.map((e) => e.path).toList();
    await controller.importDroppedPaths(paths);
  }

  Future<void> _confirmAndRemoveTracks(Set<int> indices) async {
    if (controller.isGlobalBusy || indices.isEmpty) return;
    final unsaved = controller.countUnsavedIn(indices);
    if (unsaved == 0) {
      controller.removeTracks(indices);
      return;
    }

    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('确认移除 ${indices.length} 首歌曲'),
        content: Text(
          '所选歌曲中有 $unsaved 首包含未保存的修改\n移除仅影响当前列表，不会删除本地文件，但未保存的修改将丢失',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('cancel'),
            child: const Text('取消'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop('discard'),
            child: const Text('直接移除'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop('save_and_remove'),
            child: const Text('先保存再移除'),
          ),
        ],
      ),
    );

    if (choice == 'discard') {
      controller.removeTracks(indices);
    } else if (choice == 'save_and_remove') {
      await controller.saveAllUnsavedTracks(targetIndices: indices);
      if (controller.countUnsavedIn(indices) == 0) {
        controller.removeTracks(indices);
      }
    }
  }

  Future<void> _confirmAndClearTracks() async {
    if (controller.isBusy || controller.tracks.isEmpty) return;
    final unsaved = controller.unsavedCount;
    if (unsaved == 0) {
      CandidatePicker.clearRemoteThumbCache();
      controller.clearTracks();
      return;
    }

    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认清空歌曲列表'),
        content: Text('当前有 $unsaved 首歌曲包含未保存的修改，清空列表将丢失这些修改'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('cancel'),
            child: const Text('取消'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop('discard'),
            child: const Text('直接清空'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop('save_and_clear'),
            child: const Text('先保存再清空'),
          ),
        ],
      ),
    );

    if (choice == 'discard') {
      CandidatePicker.clearRemoteThumbCache();
      controller.clearTracks();
    } else if (choice == 'save_and_clear') {
      await controller.saveAllUnsavedTracks();
      if (controller.unsavedCount == 0) {
        CandidatePicker.clearRemoteThumbCache();
        controller.clearTracks();
      }
    }
  }

  Future<void> _confirmAndCloseWindow() async {
    final unsaved = controller.unsavedCount;
    if (unsaved > 0) {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('确认退出 Tag Flow'),
          content: Text('当前有 $unsaved 首歌曲包含未保存的修改，直接退出将丢失这些修改'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('cancel'),
              child: const Text('取消'),
            ),
            OutlinedButton(
              onPressed: () => Navigator.of(ctx).pop('discard'),
              child: const Text('直接退出'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop('save_and_exit'),
              child: const Text('先保存再退出'),
            ),
          ],
        ),
      );
      if (choice == null || choice == 'cancel') return;
      if (choice == 'save_and_exit') {
        await controller.saveAllUnsavedTracks();
        if (controller.unsavedCount > 0) return;
      }
    }

    try {
      final window = WindowManager.instance.getCurrent();
      if (window != null && Window.isCloseSupported() && window.close()) {
        return;
      }
    } catch (_) {}
    exit(0);
  }

  void _handleSaveCurrentShortcut() {
    final idx = controller.selectedIndex;
    final track = controller.selectedTrack;
    if (idx == null || track == null || controller.isMultiSelectMode) return;
    if (track.hasUnsavedEdits && !controller.isTrackBusy(track.filePath)) {
      controller.saveTrackEdits(idx);
    }
  }

  void _handleMatchCurrentShortcut() {
    final idx = controller.selectedIndex;
    final track = controller.selectedTrack;
    if (idx == null || track == null || controller.isMultiSelectMode) return;
    if (!controller.isTrackBusy(track.filePath)) {
      controller.searchSingleTrack(idx, fillDraftOnHighConfidence: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Shortcuts(
      shortcuts: _shortcuts,
      child: Actions(
        actions: <Type, Action<Intent>>{
          _SaveCurrentIntent: _ConditionalCallbackAction<_SaveCurrentIntent>(
            isEnabledCallback: () =>
                _canInvokeShortcutIntent(const _SaveCurrentIntent()),
            onInvoke: (intent) {
              _invokeShortcutIntent(intent);
              return null;
            },
          ),
          _SaveAllIntent: _ConditionalCallbackAction<_SaveAllIntent>(
            isEnabledCallback: () =>
                _canInvokeShortcutIntent(const _SaveAllIntent()),
            onInvoke: (intent) {
              _invokeShortcutIntent(intent);
              return null;
            },
          ),
          _FocusSearchIntent: _ConditionalCallbackAction<_FocusSearchIntent>(
            isEnabledCallback: () =>
                _canInvokeShortcutIntent(const _FocusSearchIntent()),
            onInvoke: (intent) {
              _invokeShortcutIntent(intent);
              return null;
            },
          ),
          _MatchCurrentIntent: _ConditionalCallbackAction<_MatchCurrentIntent>(
            isEnabledCallback: () =>
                _canInvokeShortcutIntent(const _MatchCurrentIntent()),
            onInvoke: (intent) {
              _invokeShortcutIntent(intent);
              return null;
            },
          ),
          _SelectPrevTrackIntent:
              _ConditionalCallbackAction<_SelectPrevTrackIntent>(
                isEnabledCallback: () =>
                    _canInvokeShortcutIntent(const _SelectPrevTrackIntent()),
                onInvoke: (intent) {
                  _invokeShortcutIntent(intent);
                  return null;
                },
              ),
          _SelectNextTrackIntent:
              _ConditionalCallbackAction<_SelectNextTrackIntent>(
                isEnabledCallback: () =>
                    _canInvokeShortcutIntent(const _SelectNextTrackIntent()),
                onInvoke: (intent) {
                  _invokeShortcutIntent(intent);
                  return null;
                },
              ),
          _SelectAllTracksIntent:
              _ConditionalCallbackAction<_SelectAllTracksIntent>(
                isEnabledCallback: () =>
                    _canInvokeShortcutIntent(const _SelectAllTracksIntent()),
                onInvoke: (intent) {
                  _invokeShortcutIntent(intent);
                  return null;
                },
              ),
          _RemoveSelectedTracksIntent:
              _ConditionalCallbackAction<_RemoveSelectedTracksIntent>(
                isEnabledCallback: () => _canInvokeShortcutIntent(
                  const _RemoveSelectedTracksIntent(),
                ),
                onInvoke: (intent) {
                  _invokeShortcutIntent(intent);
                  return null;
                },
              ),
        },
        child: Focus(
          focusNode: _workbenchFocusNode,
          autofocus: true,
          child: ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              final isGlobalBusy = controller.isGlobalBusy;

              return Scaffold(
                key: _scaffoldKey,
                endDrawer: SettingsDrawer(
                  controller: controller,
                  themeController: widget.themeController,
                ),
                appBar: WorkbenchTitleBar(
                  controller: controller,
                  onPickFolder: _pickFolder,
                  onPickFiles: _pickFiles,
                  onOpenSettings: () =>
                      _scaffoldKey.currentState?.openEndDrawer(),
                  onRequestClose: _confirmAndCloseWindow,
                ),
                body: Stack(
                  children: [
                    Column(
                      children: [
                        Expanded(
                          child: controller.tracks.isEmpty
                              ? _FileDropZone(
                                  key: const ValueKey('empty_file_drop_zone'),
                                  enable: !isGlobalBusy,
                                  onDragDone: _handleDropFiles,
                                  child: _buildEmptyState(context),
                                )
                              : ResizableSplitPane(
                                  left: _FileDropZone(
                                    key: const ValueKey(
                                      'track_list_file_drop_zone',
                                    ),
                                    enable: !isGlobalBusy,
                                    onDragDone: _handleDropFiles,
                                    child: TrackListPane(
                                      controller: controller,
                                      searchFocusNode: _searchFocusNode,
                                      onPickFiles: _pickFiles,
                                      onPickFolder: _pickFolder,
                                      onRequestClear: _confirmAndClearTracks,
                                      onRequestRemoveTracks:
                                          _confirmAndRemoveTracks,
                                    ),
                                  ),
                                  right: _buildRightPane(context),
                                ),
                        ),
                        _buildStatusBar(context),
                      ],
                    ),
                    // 右下角悬浮通知层（位于底栏上方，不遮挡状态栏与进度条）
                    ToastOverlay(service: controller.notifications),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isDark = theme.brightness == Brightness.dark;
    final borderColor = scheme.outlineVariant.withValues(
      alpha: isDark ? 0.65 : 0.9,
    );
    scheme.outlineVariant.withValues(alpha: isDark ? 0.35 : 0.55);

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '开始整理歌曲标签',
                style: textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.2,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '将音频文件或文件夹拖入窗口，读取内嵌信息后即可编辑或联网补全',
                style: textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 22),
              CustomPaint(
                painter: _DashedRRectPainter(color: borderColor),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow.withValues(
                      alpha: isDark ? 0.55 : 0.65,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: scheme.surface,
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(
                                color: scheme.outlineVariant.withValues(
                                  alpha: isDark ? 0.55 : 0.8,
                                ),
                              ),
                            ),
                            child: Icon(
                              Icons.drive_folder_upload_outlined,
                              size: 20,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '拖放音频文件或文件夹到窗口任意位置',
                                  style: textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '支持递归扫描子目录，导入的列表与设置将自动保存到本地',
                                  style: textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                    height: 1.45,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: _pickFolder,
                            style: FilledButton.styleFrom(
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 11,
                              ),
                            ),
                            icon: const Icon(
                              Icons.folder_open_outlined,
                              size: 17,
                            ),
                            label: const Text('导入音乐文件夹'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _pickFiles,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: scheme.onSurface,
                              side: BorderSide(color: borderColor),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 11,
                              ),
                            ),
                            icon: const Icon(
                              Icons.audio_file_outlined,
                              size: 17,
                            ),
                            label: const Text('选择音频文件'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              ValueListenableBuilder(
                valueListenable: controller.configNotifier,
                builder: (context, config, _) {
                  return _buildEmptyMetaRow(
                    context,
                    label: '歌词偏好',
                    content: Text.rich(
                      TextSpan(
                        text:
                            '${config.lyricFormat.displayName} · ${config.lyricSaveTarget.shortLabel}',
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSurface,
                          fontWeight: FontWeight.w500,
                        ),
                        children: [
                          if (config.overwriteExisting)
                            TextSpan(
                              text: ' · 已启用覆盖已有标签',
                              style: TextStyle(color: scheme.error),
                            ),
                        ],
                      ),
                    ),
                    trailing: InkWell(
                      onTap: () => _scaffoldKey.currentState?.openEndDrawer(),
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '设置',
                              style: textTheme.bodySmall?.copyWith(
                                color: scheme.primary,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 15,
                              color: scheme.primary,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyMetaRow(
    BuildContext context, {
    required String label,
    required Widget content,
    Widget? trailing,
    CrossAxisAlignment crossAxisAlignment = CrossAxisAlignment.center,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: crossAxisAlignment,
        children: [
          SizedBox(
            width: 72,
            child: Text(
              label,
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
          ),
          Expanded(child: content),
          if (trailing != null) ...[const SizedBox(width: 12), trailing],
        ],
      ),
    );
  }

  Widget _buildRightPane(BuildContext context) {
    if (controller.isMultiSelectMode) {
      return BatchEditPanel(
        controller: controller,
        selectedIndices: controller.selectedIndices,
      );
    }

    final track = controller.selectedTrack;
    final idx = controller.selectedIndex;
    if (track == null || idx == null) {
      return Center(
        child: Text(
          '点击左侧歌曲编辑标签或挑选候选',
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      );
    }

    return TagEditorPanel(controller: controller, trackIndex: idx);
  }

  Widget _buildStatusBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return ValueListenableBuilder<StatusSnapshot>(
      valueListenable: controller.statusNotifier,
      builder: (context, status, _) {
        final progress = status.progress;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (progress != null)
              LinearProgressIndicator(value: progress.fraction, minHeight: 3)
            else if (status.isGlobalBusy)
              const LinearProgressIndicator(minHeight: 3)
            else
              const Divider(),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
              child: Row(
                children: [
                  if (status.isGlobalBusy) ...[
                    SizedBox(
                      width: 13,
                      height: 13,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: scheme.primary,
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      status.message,
                      style: textTheme.bodySmall,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (progress != null) ...[
                    const SizedBox(width: 12),
                    Text(
                      '${progress.completed}/${progress.total}',
                      style: textTheme.labelSmall?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  const SizedBox(width: 14),
                  Text(
                    '共 ${controller.tracks.length} 首 · 缺标签 ${controller.incompleteCount} · 待挑选 ${controller.needsReviewCount}'
                    '${controller.unsavedCount > 0 ? ' · 未保存 ${controller.unsavedCount}' : ''}',
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _FileDropZone extends StatefulWidget {
  final bool enable;
  final OnDragDoneCallback onDragDone;
  final Widget child;

  const _FileDropZone({
    super.key,
    required this.enable,
    required this.onDragDone,
    required this.child,
  });

  @override
  State<_FileDropZone> createState() => _FileDropZoneState();
}

class _FileDropZoneState extends State<_FileDropZone> {
  bool _isDragging = false;

  @override
  void didUpdateWidget(covariant _FileDropZone oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enable && _isDragging) {
      _isDragging = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return DropTarget(
      enable: widget.enable,
      onDragEntered: (_) {
        if (!_isDragging) setState(() => _isDragging = true);
      },
      onDragExited: (_) {
        if (_isDragging) setState(() => _isDragging = false);
      },
      onDragDone: (details) {
        if (_isDragging) setState(() => _isDragging = false);
        widget.onDragDone(details);
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (_isDragging)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  margin: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: scheme.primary, width: 2),
                  ),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 20,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.file_download_outlined,
                                size: 42,
                                color: scheme.primary,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                '松开即可导入音频文件或文件夹',
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DashedRRectPainter extends CustomPainter {
  static const double _strokeWidth = 1.0;
  static const double _radius = 12.0;
  static const double _dashLength = 6.0;
  static const double _gapLength = 4.0;

  final Color color;

  const _DashedRRectPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(_strokeWidth / 2),
      const Radius.circular(_radius),
    );
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..color = color
      ..strokeWidth = _strokeWidth
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    for (final metric in path.computeMetrics()) {
      double distance = 0;
      while (distance < metric.length) {
        final next = (distance + _dashLength).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance += _dashLength + _gapLength;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter oldDelegate) {
    return oldDelegate.color != color;
  }
}
