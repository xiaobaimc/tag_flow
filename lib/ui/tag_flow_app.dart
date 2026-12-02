import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../controllers/theme_controller.dart';
import '../controllers/workbench_controller.dart';
import '../services/auto_tag_pipeline.dart';
import '../services/preferences_service.dart';
import '../services/providers/kugou_provider.dart';
import '../services/providers/netease_provider.dart';
import '../services/providers/qqmusic_provider.dart';
import '../services/tag_repository.dart';
import '../services/update_check_service.dart';
import '../services/update_checker.dart';
import 'app_fonts.dart';
import 'workbench_page.dart';

class TagFlowApp extends StatefulWidget {
  final WorkbenchController? controller;
  final ThemeController? themeController;

  const TagFlowApp({super.key, this.controller, this.themeController});

  @override
  State<TagFlowApp> createState() => _TagFlowAppState();
}

class _TagFlowAppState extends State<TagFlowApp> {
  late final WorkbenchController _controller;
  late final bool _ownsController;
  late final ThemeController _themeController;
  late final bool _ownsThemeController;
  Timer? _startupUpdateTimer;

  @override
  void initState() {
    super.initState();

    final prefs = PreferencesService();

    if (widget.controller != null) {
      _controller = widget.controller!;
      _ownsController = false;
    } else {
      final tagRepo = TagRepository();
      final pipeline = AutoTagPipeline(
        tagRepository: tagRepo,
        providers: [
          NeteaseMetadataProvider(),
          QQMusicMetadataProvider(),
          KugouMetadataProvider(),
        ],
      );
      _controller = WorkbenchController(
        tagRepository: tagRepo,
        pipeline: pipeline,
        preferencesService: prefs,
      );
      _ownsController = true;
      unawaited(_controller.restorePersistedState());
    }

    if (widget.themeController != null) {
      _themeController = widget.themeController!;
      _ownsThemeController = false;
    } else {
      _themeController = ThemeController(preferencesService: prefs);
      _ownsThemeController = true;
      unawaited(_themeController.restore());
    }

    // 启动时自动检查更新
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_runStartupUpdateCheck());
    });
  }

  Future<void> _runStartupUpdateCheck() async {
    try {
      // 等待设置读取完成，避免拿到默认值
      if (_ownsController) {
        await _controller.preferencesLoadedFuture;
      }
      if (!mounted || !_controller.autoCheckUpdates) return;

      _startupUpdateTimer?.cancel();
      _startupUpdateTimer = Timer(UpdateCheckService.startupDelay, () {
        _startupUpdateTimer = null;
        if (!mounted || !_controller.autoCheckUpdates) return;
        unawaited(
          UpdateCheckService.runSilentCheck(
            currentVersion: appVersion,
            notificationService: _controller.notifications,
            delay: Duration.zero,
          ),
        );
      });
    } catch (e) {
      debugPrint('启动时自动检查更新出现错误: $e');
    }
  }

  @override
  void dispose() {
    _startupUpdateTimer?.cancel();
    _startupUpdateTimer = null;
    if (_ownsController) {
      _controller.dispose();
    }
    if (_ownsThemeController) {
      _themeController.dispose();
    }
    super.dispose();
  }

  Window? _tryCurrentWindow() {
    if (kIsWeb || !(Platform.isWindows || Platform.isLinux)) return null;
    try {
      return WindowManager.instance.getCurrent();
    } catch (_) {
      return null;
    }
  }

  ThemeData _buildTheme(Brightness brightness, Color seedColor) {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: brightness,
    );
    final isDark = brightness == Brightness.dark;
    final outlineColor = colorScheme.outlineVariant.withValues(
      alpha: isDark ? 0.55 : 0.75,
    );

    final uiFontFamily = AppFonts.uiFontFamily();

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      fontFamily: uiFontFamily,
      visualDensity: VisualDensity.compact,
      appBarTheme: AppBarTheme(
        toolbarHeight: 48,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        backgroundColor: colorScheme.surface,
        titleTextStyle: TextStyle(
          fontFamily: uiFontFamily,
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: colorScheme.onSurface,
        ),
      ),
      dividerTheme: DividerThemeData(
        space: 1,
        thickness: 1,
        color: outlineColor,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: colorScheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: outlineColor),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: isDark
            ? colorScheme.surfaceContainerHighest.withValues(alpha: 0.35)
            : colorScheme.surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: outlineColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: outlineColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: colorScheme.primary, width: 1.5),
        ),
        labelStyle: TextStyle(
          fontSize: 13,
          color: colorScheme.onSurfaceVariant,
        ),
        hintStyle: TextStyle(
          fontSize: 12,
          color: colorScheme.onSurfaceVariant.withValues(alpha: 0.65),
        ),
      ),
      chipTheme: ChipThemeData(
        side: BorderSide(color: outlineColor),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ).makeMouseClickable();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _themeController,
      builder: (context, _) {
        final seedColor = _themeController.seedColor;
        Widget app = MaterialApp(
          title: 'Tag Flow',
          debugShowCheckedModeBanner: false,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: _buildTheme(Brightness.light, seedColor),
          darkTheme: _buildTheme(Brightness.dark, seedColor),
          themeMode: _themeController.themeMode,
          builder: (context, child) {
            if (child == null) return const SizedBox.shrink();
            final window = _tryCurrentWindow();
            if (window != null) {
              return DragToResizeArea(window: window, child: child);
            }
            return child;
          },
          home: WorkbenchPage(
            controller: _controller,
            themeController: _themeController,
          ),
        );

        // 在 Windows 平台上排除语义化
        // https://github.com/flutter/flutter/issues/182444
        // TODO: 待 Flutter 修复后移除
        if (!kIsWeb && Platform.isWindows) {
          app = ExcludeSemantics(child: app);
        }

        return app;
      },
    );
  }
}

// 代码来源: https://github.com/flutter/flutter/issues/182466#issuecomment-3932182424
// 旨在修复 Flutter 3.40+ 桌面端鼠标悬停在按钮等控件上缺少手型光标提示的问题
// TODO: 待 Flutter 修复该问题后移除
extension _DesktopMouseClickableTheme on ThemeData {
  ThemeData makeMouseClickable() {
    final WidgetStateMouseCursor clickable =
        defaultTargetPlatform != TargetPlatform.android
        ? WidgetStateMouseCursor.clickable
        : WidgetStateMouseCursor.adaptiveClickable;
    return copyWith(
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: (elevatedButtonTheme.style ?? const ButtonStyle()).copyWith(
          mouseCursor: clickable,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: (filledButtonTheme.style ?? const ButtonStyle()).copyWith(
          mouseCursor: clickable,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: (outlinedButtonTheme.style ?? const ButtonStyle()).copyWith(
          mouseCursor: clickable,
        ),
      ),
      floatingActionButtonTheme: floatingActionButtonTheme.copyWith(
        mouseCursor: clickable,
      ),
      iconButtonTheme: IconButtonThemeData(
        style: (iconButtonTheme.style ?? const ButtonStyle()).copyWith(
          mouseCursor: clickable,
        ),
      ),
      menuButtonTheme: MenuButtonThemeData(
        style: (menuButtonTheme.style ?? const ButtonStyle()).copyWith(
          mouseCursor: clickable,
        ),
      ),
      menuTheme: MenuThemeData(
        submenuIcon: menuTheme.submenuIcon,
        style: (menuTheme.style ?? const MenuStyle()).copyWith(
          mouseCursor: clickable,
        ),
      ),
      checkboxTheme: checkboxTheme.copyWith(mouseCursor: clickable),
      switchTheme: switchTheme.copyWith(mouseCursor: clickable),
      popupMenuTheme: popupMenuTheme.copyWith(mouseCursor: clickable),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: (segmentedButtonTheme.style ?? const ButtonStyle()).copyWith(
          mouseCursor: clickable,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: (textButtonTheme.style ?? const ButtonStyle()).copyWith(
          mouseCursor: clickable,
        ),
      ),
    );
  }
}
